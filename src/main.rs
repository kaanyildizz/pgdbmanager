// no console window, in debug builds too: only the app window opens
#![windows_subsystem = "windows"]
//! No network port is opened. The window talks to this code inside the process.
//! No SQL text ever comes from the page: only table ids, column names (checked) and bound values.
mod baglan;
mod gizli;
mod imp;
mod impact;
mod sor;
mod tools;
mod window;
mod yetki;
mod yuk;

use axum::{
    extract::{DefaultBodyLimit, State},
    http::{header, HeaderMap, StatusCode},
    response::{IntoResponse, Response},
    routing::{get, post},
    Json, Router,
};
use gizli::Gizli;
use impact::{rels, Impact, Pick};
use serde::Deserialize;
use serde_json::{json, Value};
use std::{
    collections::HashMap,
    ops::{Deref, DerefMut},
    sync::{Arc, LazyLock, Mutex},
    time::{Duration, Instant},
};
use tokio_postgres::{Client, IsolationLevel, Transaction};

pub struct E(String);
pub type R<T> = Result<T, E>;
impl From<String> for E {
    fn from(s: String) -> Self {
        E(s)
    }
}
impl From<tokio_postgres::Error> for E {
    fn from(e: tokio_postgres::Error) -> Self {
        if let Some(m) = baglan::neden(&e) {
            return E(m);
        }
        if let Some(d) = e.as_db_error() {
            return E([Some(d.message()), d.detail(), d.hint()].into_iter().flatten().collect::<Vec<_>>().join(" — "));
        }
        let src = std::error::Error::source(&e).map(|s| format!(": {s}")).unwrap_or_default();
        E(format!("{e}{src}"))
    }
}
impl From<&str> for E {
    fn from(s: &str) -> Self {
        E(s.into())
    }
}
impl IntoResponse for E {
    fn into_response(self) -> Response {
        (StatusCode::BAD_REQUEST, Json(json!({"error": self.0}))).into_response()
    }
}

/// Quote SQL name.
pub fn qi(s: &str) -> String {
    format!("\"{}\"", s.replace('"', "\"\""))
}
/// Quote SQL text.
pub fn lit(s: &str) -> String {
    format!("{}'{}'", if s.contains('\\') { " E" } else { "" }, s.replace('\\', "\\\\").replace('\'', "''"))
}

#[derive(Clone, Deserialize)]
struct Conn {
    host: String,
    port: u16,
    user: String,
    password: Gizli,
    db: String,
    ssl: String,
    /// a changed certificate the user has seen and accepted
    #[serde(default)]
    kabul: String,
    /// take whatever certificate comes: only for the test after an upgrade, never at the page's word
    #[serde(skip)]
    herhangi: bool,
    /// an admin's login: not without TLS
    #[serde(skip)]
    tls_sart: bool,
}
/// The login of the review screens, which can only read, and the one of Veri aktarımı.
struct Oturum {
    oku: Conn,
    yaz: Option<Conn>,
}

/// Why the program's folder could not be closed to other accounts, if it could not.
static KLASOR: std::sync::OnceLock<Option<String>> = std::sync::OnceLock::new();

/// Token -> login. Lives in memory only, never on disk.
type App = Arc<Mutex<HashMap<String, Oturum>>>;

pub fn token() -> R<String> {
    let mut b = [0u8; 16];
    getrandom::fill(&mut b).map_err(|e| e.to_string())?;
    Ok(b.iter().map(|x| format!("{x:02x}")).collect())
}

/// Idle connections of one login and database, with the time each was put back.
type Idle = Vec<(Instant, Client)>;
/// Open connections kept per login and database, at most a few and for a few minutes:
/// a click does not pay for a new login (TCP, TLS, password check) each time.
static POOL: LazyLock<Mutex<HashMap<String, Idle>>> = LazyLock::new(Default::default);
const POOL_MAX: usize = 8;
/// Queries running at once. A click that was overtaken still runs to its end on the server, so
/// without a limit a row of quick clicks on a slow table would open a session for each.
static GATE: LazyLock<Arc<tokio::sync::Semaphore>> = LazyLock::new(|| Arc::new(tokio::sync::Semaphore::new(POOL_MAX)));
const POOL_IDLE: Duration = Duration::from_secs(300);

/// A connection from the pool. Goes back when dropped, if it is still open.
/// A transaction left open is rolled back by tokio-postgres before the next use.
pub struct Pooled {
    /// server, port, user, database, ssl: also the key of the cached table lists
    pub key: String,
    c: Option<Client>,
    _turn: Option<tokio::sync::OwnedSemaphorePermit>,
}
impl Deref for Pooled {
    type Target = Client;
    fn deref(&self) -> &Client {
        self.c.as_ref().expect("client")
    }
}
impl DerefMut for Pooled {
    fn deref_mut(&mut self) -> &mut Client {
        self.c.as_mut().expect("client")
    }
}
impl Pooled {
    /// Keep the connection for good: it does not go back to the pool.
    pub fn take(mut self) -> Client {
        self.c.take().expect("client")
    }
}
impl Drop for Pooled {
    fn drop(&mut self) {
        if let Some(c) = self.c.take().filter(|c| !c.is_closed()) {
            let mut p = POOL.lock().unwrap();
            let v = p.entry(self.key.clone()).or_default();
            if v.len() < POOL_MAX {
                v.push((Instant::now(), c));
            }
        }
    }
}
fn key(c: &Conn) -> String {
    [c.host.as_str(), &c.port.to_string(), &c.user, &c.db, &c.ssl].join("\u{1}")
}
/// Close kept connections and drop cached lists. A new login must check the password again.
fn forget() {
    POOL.lock().unwrap().clear();
    impact::forget();
    imp::forget();
}

/// A kept connection if there is one, else a new one.
async fn open(c: &Conn) -> R<Pooled> {
    let key = key(c);
    let turn = GATE.clone().acquire_owned().await.map_err(|e| e.to_string())?;
    let kept = {
        let mut p = POOL.lock().unwrap();
        // close what sat unused too long, for every database: the server counts them as sessions
        p.retain(|_, v| {
            v.retain(|(t, cl)| !cl.is_closed() && t.elapsed() < POOL_IDLE);
            !v.is_empty()
        });
        p.get_mut(&key).and_then(|v| v.pop())
    };
    let mut p = match kept {
        Some((_, cl)) => Pooled { key, c: Some(cl), _turn: None },
        None => dial(c, key).await?,
    };
    p._turn = Some(turn);
    Ok(p)
}

/// Always a new connection: login and database switch must check the password on the server.
async fn dial(c: &Conn, key: String) -> R<Pooled> {
    Ok(Pooled { key, c: Some(baglan::baglan(c).await?), _turn: None })
}

/// Every query runs in here: one snapshot, READ ONLY, kind to a busy server.
async fn ro(c: &mut Client) -> R<Transaction<'_>> {
    let tx = c.build_transaction().isolation_level(IsolationLevel::RepeatableRead).read_only(true).start().await?;
    // search_path: no function or operator planted by another user can be picked up.
    // row_security off: hidden rows give an error, not a wrong "all clear".
    // lock_timeout: never queue long behind a lock, so we never hold up others.
    tx.batch_execute(
        "SET LOCAL search_path = pg_catalog, pg_temp; SET LOCAL row_security = off;
         SET LOCAL statement_timeout = '30s'; SET LOCAL lock_timeout = '2s'; SET LOCAL idle_in_transaction_session_timeout = '60s';
         SET LOCAL max_parallel_workers_per_gather = 0; SET LOCAL datestyle = 'ISO, YMD'; SET LOCAL intervalstyle = 'postgres';
         SET LOCAL bytea_output = 'hex'; SET LOCAL extra_float_digits = 1; SET LOCAL standard_conforming_strings = on",
    )
    .await?;
    Ok(tx)
}

fn who(app: &App, h: &HeaderMap) -> R<(String, Conn)> {
    let t = h.get("x-token").and_then(|v| v.to_str().ok()).unwrap_or("");
    let c = app.lock().unwrap().get(t).map(|o| o.oku.clone());
    c.map(|c| (t.to_string(), c)).ok_or_else(|| E("Oturum yok. Tekrar bağlan.".into()))
}
/// The login that may write: only for Veri aktarımı.
fn yazan(app: &App, h: &HeaderMap) -> R<(String, Conn)> {
    let (t, _) = who(app, h)?;
    let c = app.lock().unwrap().get(&t).and_then(|o| o.yaz.clone());
    c.map(|c| (t, c)).ok_or_else(|| E("Aktarım kullanıcısı gerekli.".into()))
}

async fn json_sql(c: &Conn, sql: &str) -> R<Response> {
    let mut cl = open(c).await?;
    let s: String = ro(&mut cl).await?.query_one(sql, &[]).await?.get(0);
    Ok(([(header::CONTENT_TYPE, "application/json")], s).into_response())
}

/// Logs in and looks at what this login may do. A refused one leaves no session behind.
async fn denetle(c: &Conn) -> R<()> {
    let cl = dial(c, key(c)).await?.take();
    yetki::yalniz_okur(&cl, &c.user).await?;
    drop(Pooled { key: key(c), c: Some(cl), _turn: None });
    Ok(())
}
async fn connect(State(app): State<App>, Json(c): Json<Conn>) -> R<Json<Value>> {
    forget();
    denetle(&c).await?;
    let t = token()?;
    let mut m = app.lock().unwrap();
    m.clear(); // one window, one login
    m.insert(t.clone(), Oturum { oku: c, yaz: None });
    Ok(Json(json!({"token": t})))
}

#[derive(Deserialize)]
struct Db {
    db: String,
}
async fn switch(State(app): State<App>, h: HeaderMap, Json(q): Json<Db>) -> R<Json<Value>> {
    let (t, mut c) = who(&app, &h)?;
    c.db = q.db;
    forget();
    denetle(&c).await?;
    if let Some(o) = app.lock().unwrap().get_mut(&t) {
        o.yaz = o.yaz.take().map(|y| Conn { db: c.db.clone(), ..y });
        o.oku = c;
    }
    Ok(Json(json!({})))
}
async fn logout(State(app): State<App>, h: HeaderMap, Json(o): Json<Value>) -> R<Json<Value>> {
    let (t, _) = who(&app, &h)?;
    app.lock().unwrap().remove(&t);
    forget();
    if o["is"] != true {
        yuk::unut(); // a running upgrade is still followed from the login page
    }
    Ok(Json(json!({})))
}
async fn schema(State(app): State<App>, h: HeaderMap, Json(_): Json<Value>) -> R<Response> {
    let c = who(&app, &h)?.1;
    let out = json_sql(&c, include_str!("schema.sql")).await?;
    // Read the table and FK lists now, on another connection: the first record list or
    // delete check after a login must not wait for them (about a second on thousands of tables).
    tokio::spawn(async move {
        if let Ok(mut cl) = open(&c).await {
            let key = cl.key.clone();
            if let Ok(tx) = ro(&mut cl).await {
                let _ = impact::warm(&tx, &key).await;
            }
        }
    });
    Ok(out)
}

/// What the page keeps between runs: last login without the password, diagram layouts, metadata links. These
/// are the names of an institution's tables, so the file is encrypted for this Windows user. The window itself
/// is in private mode and keeps nothing, so without this file every start would begin from zero.
const MEM_MAX: usize = 4 << 20;
fn mem_file() -> std::path::PathBuf {
    window::data_dir().join("ayar.bin")
}
/// What the first page shows about the program itself.
async fn bilgi() -> Json<Value> {
    Json(json!({"surum": env!("CARGO_PKG_VERSION"), "uyari": KLASOR.get().cloned().flatten()}))
}
async fn mem_get() -> Response {
    let acik = window::data_dir().join("ayar.json"); // as older versions kept it: readable by anyone who gets the file
    if let Ok(s) = std::fs::read_to_string(&acik) {
        if mem_file().exists() || gizli::dosya_yaz(&mem_file(), &s).is_ok() {
            let _ = std::fs::remove_file(&acik);
        }
    }
    let s = gizli::dosya_oku(&mem_file()).filter(|s| serde_json::from_str::<Value>(s).is_ok_and(|v| v.is_object()));
    ([(header::CONTENT_TYPE, "application/json")], s.unwrap_or_else(|| "{}".into())).into_response()
}
async fn mem_put(Json(v): Json<Value>) -> R<Json<Value>> {
    let s = v.to_string();
    if !v.is_object() || s.len() > MEM_MAX {
        return Err("Ayarlar saklanamadı".into());
    }
    gizli::dosya_yaz(&mem_file(), &s).map_err(|e| E(format!("Ayarlar saklanamadı: {e}")))?;
    Ok(Json(json!({})))
}
async fn health(State(app): State<App>, h: HeaderMap, Json(_): Json<Value>) -> R<Response> {
    json_sql(&who(&app, &h)?.1, include_str!("health.sql")).await
}

async fn stats(State(app): State<App>, h: HeaderMap, Json(_): Json<Value>) -> R<Response> {
    json_sql(&who(&app, &h)?.1, include_str!("stats.sql")).await
}

/// Excel file of the rows list: most rows it takes, and most letters of a cell (the limit of an Excel cell).
const EXPORT_ROWS: usize = 50_000;
const EXPORT_CELL: usize = 32_767;
/// ... and most text in all: the page holds the list, the sheet and the file at once.
const EXPORT_BYTES: usize = 32 << 20;
/// Said for a value set whose values do not fit the column; the page then asks value by value.
const MISFIT: &str = "Değer kolon tipine uymuyor";
async fn rows(State(app): State<App>, h: HeaderMap, Json(p): Json<Pick>) -> R<Json<Value>> {
    let mut cl = open(&who(&app, &h)?.1).await?;
    let key = cl.key.clone();
    let tx = ro(&mut cl).await?;
    let rels = rels(&tx, &key).await?;
    let r = rels.get(&p.table).ok_or("Tablo bulunamadı")?;
    let (cond, args) = r.filter(&p)?;
    // Asked order first, then the key, so pages never overlap. A table with no key and no asked
    // order is read in stored order as before: sorting it all would make the first page slow.
    let mut ord = vec![];
    if let Some(s) = &p.sort {
        // the order an index gives, forward or backward: empty cells last going up, first going down
        ord.push(format!("{} {}", r.order(&s.col)?, if s.desc { "DESC NULLS FIRST" } else { "ASC NULLS LAST" }));
        if r.pk.is_empty() {
            ord.push("c.tableoid, c.ctid".into());
        }
    }
    ord.extend(r.pk.iter().map(|k| format!("c.{}", qi(k))));
    let ord = if ord.is_empty() {
        // no shared scans, so the next page starts where this one stopped
        tx.batch_execute("SET LOCAL synchronize_seqscans = off").await?;
        String::new()
    } else {
        format!("ORDER BY {}", ord.join(", "))
    };
    // a page of short cells for the screen, or the whole list with whole cells for the Excel file
    let (max, cut, off) = if p.full { (EXPORT_ROWS, EXPORT_CELL, 0) } else { (100, 120, u64::from(p.page.min(100_000)) * 100) };
    let q = format!("SELECT {}, {} FROM {} c WHERE {cond} {ord} LIMIT {} OFFSET {off}", r.key_cells(), r.cells_cut(cut), r.name, max + 1);
    // A value set that does not fit the column's type (text against a number) is the asker's to split: say so in fixed words.
    let among = p.among.is_some();
    let fit = move |e: tokio_postgres::Error| if among && e.code().is_some_and(|c| c.code().starts_with("22")) { E::from(MISFIT) } else { E::from(e) };
    // Read in parts, so a list of long texts stops at EXPORT_BYTES and is never held whole.
    let portal = tx.bind(&q, &impact::refs(&args)).await.map_err(fit)?;
    let (mut out, mut bytes, mut more) = (Vec::<Value>::new(), 0, false);
    'read: loop {
        let part = tx.query_portal(&portal, 2000).await.map_err(fit)?;
        if part.is_empty() {
            break;
        }
        for x in &part {
            if out.len() == max || bytes > EXPORT_BYTES {
                more = true;
                break 'read;
            }
            let v: Vec<Option<String>> = x.get(1);
            bytes += v.iter().flatten().map(String::len).sum::<usize>();
            out.push(json!({"key": x.get::<_, Vec<String>>(0), "v": v}));
        }
    }
    Ok(Json(json!({"cols": r.cols, "pk": r.pk, "rows": out, "more": more, "page": p.page})))
}
async fn impact_h(State(app): State<App>, h: HeaderMap, Json(p): Json<Pick>) -> R<Json<Value>> {
    let mut cl = open(&who(&app, &h)?.1).await?;
    let key = cl.key.clone();
    let tx = ro(&mut cl).await?;
    Ok(Json(Impact::run(&tx, &p, &key).await?.report(&tx).await?))
}
async fn parents(State(app): State<App>, h: HeaderMap, Json(p): Json<Pick>) -> R<Json<Value>> {
    let mut cl = open(&who(&app, &h)?.1).await?;
    let key = cl.key.clone();
    let tx = ro(&mut cl).await?;
    Ok(Json(Impact::parents(&tx, &p, &key).await?))
}
async fn script(State(app): State<App>, h: HeaderMap, Json(p): Json<Pick>) -> R<Json<Value>> {
    let mut cl = open(&who(&app, &h)?.1).await?;
    let key = cl.key.clone();
    let tx = ro(&mut cl).await?;
    Ok(Json(Impact::run(&tx, &p, &key).await?.scripts(&tx).await?))
}

#[derive(Deserialize)]
struct Doc {
    html: String,
}
/// HTML to PDF, all in memory.
async fn pdf(State(app): State<App>, h: HeaderMap, Json(d): Json<Doc>) -> R<Response> {
    who(&app, &h)?;
    let r = tokio::time::timeout(Duration::from_secs(90), window::pdf(d.html)).await.map_err(|_| "PDF süresi doldu")?;
    Ok(([(header::CONTENT_TYPE, "application/pdf")], r?).into_response())
}

/// Only our own script (nonce) may run. Nothing may load from or be sent to the net.
async fn index() -> R<Response> {
    let n = token()?;
    let csp = format!(
        "default-src 'none'; script-src 'nonce-{n}'; style-src 'unsafe-inline'; img-src data:; connect-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'"
    );
    let js = [include_str!("app.js"), include_str!("import.js"), include_str!("yetki.js"), include_str!("aktar.js"), include_str!("yukselt.js")].join("\n");
    let script = format!("<script nonce=\"{n}\">{js}</script>");
    let html = include_str!("index.html").replacen("<!-- APP_SCRIPT -->", &script, 1);
    let head =
        [(header::CONTENT_TYPE, "text/html; charset=utf-8".to_string()), (header::CACHE_CONTROL, "no-store".into()), (header::CONTENT_SECURITY_POLICY, csp)];
    Ok((head, html).into_response())
}

fn router() -> Router {
    Router::new()
        .route("/", get(index))
        .route("/api/bilgi", get(bilgi))
        .route("/api/mem", get(mem_get).post(mem_put))
        .route("/api/connect", post(connect))
        .route("/api/switch", post(switch))
        .route("/api/logout", post(logout))
        .route("/api/schema", post(schema))
        .route("/api/health", post(health))
        .route("/api/stats", post(stats))
        .route("/api/rows", post(rows))
        .route("/api/impact", post(impact_h))
        .route("/api/files", post(tools::files))
        .route("/api/parents", post(parents))
        .route("/api/script", post(script))
        .route("/api/orphans", post(tools::orphans))
        .route("/api/pdf", post(pdf))
        .route("/api/reports", post(tools::reports))
        .route("/api/geo", post(tools::geo))
        .route("/api/objs", post(tools::objs))
        .route("/api/yetki/kur", post(yetki::kur))
        .route("/api/yetki/gir", post(yetki::gir))
        .route("/api/yetki/ver", post(yetki::ver))
        .route("/api/imp/info", post(imp::info))
        .route("/api/imp/srs", post(imp::srs))
        .route("/api/imp/begin", post(imp::begin))
        .route("/api/imp/rows", post(imp::rows))
        .route("/api/imp/check", post(imp::check))
        .route("/api/imp/run", post(imp::run))
        .route("/api/imp/cancel", post(imp::cancel))
        .route("/api/yuk/kurulum", post(yuk::kurulum))
        .route("/api/yuk/guven", post(yuk::guven))
        .route("/api/yuk/parola", post(yuk::parola))
        .route("/api/yuk/kur", post(yuk::kur))
        .route("/api/yuk/komut", post(yuk::komut))
        .route("/api/yuk/dene", post(yuk::dene))
        .layer(DefaultBodyLimit::max(128 << 20))
        .with_state(App::default())
}

/// No console, so show errors in a box.
fn fail(text: &str) {
    eprintln!("{text}");
    #[cfg(windows)]
    {
        #[link(name = "user32")]
        extern "system" {
            fn MessageBoxW(h: *mut std::ffi::c_void, text: *const u16, title: *const u16, kind: u32) -> i32;
        }
        let w = |s: &str| s.encode_utf16().chain([0]).collect::<Vec<u16>>();
        let (t, c) = (w(text), w("pgdbmanager"));
        // new thread: a closed event loop leaves WM_QUIT here, and that shuts the box at once
        let box_ = std::thread::spawn(move || {
            // SAFETY: both strings end with 0 and live until the call returns
            unsafe { MessageBoxW(std::ptr::null_mut(), t.as_ptr(), c.as_ptr(), 0x10) }
        });
        let _ = box_.join();
    }
    std::process::exit(1);
}

fn main() {
    let kapali = gizli::kendini_kapat();
    if yuk::soruldu() {
        return; // the helper has no window: it says nothing, ssh reports what went wrong
    }
    if let Err(e) = kapali {
        fail(&format!("Program kendini diğer programlara kapatamadı: {e}"));
    }
    let d = window::data_dir();
    if let Err(e) = std::fs::create_dir_all(&d) {
        fail(&format!("Ayar klasörü oluşturulamadı: {}\n\n{e}", d.display()));
    }
    // The settings in there are encrypted anyway, only the list of known servers is not. A policy that forbids changing the rights must not keep the user out
    let _ = KLASOR.set(gizli::klasor(&d).err().map(|e| {
        format!(
            "{} klasörü öteki Windows hesaplarına kapatılamadı ({e}). Ayarlar ve metadata şifreli olduğu için okunamaz; yalnız SSH ile bağlanılan sunucuların adresleri (known_hosts) okunabilir. BT birimine haber ver.",
            d.display()
        )
    }));
    // These could point an admin process at a foreign browser or open a debug port.
    if !cfg!(debug_assertions) {
        let bad: Vec<_> = std::env::vars_os().map(|v| v.0).filter(|k| k.to_string_lossy().to_uppercase().starts_with("WEBVIEW2_")).collect();
        for k in bad {
            std::env::remove_var(k);
        }
    }
    let rt = tokio::runtime::Runtime::new().expect("tokio");
    if let Err(e) = window::run(router(), rt.handle().clone()) {
        fail(&format!("Pencere açılamadı. Microsoft Edge WebView2 Runtime kurulu mu?\n\n{e}"));
    }
}
