//! Data import: the one place where this tool writes to the database.
//!
//! The page reads the file and sends its rows as text. They are copied into a TEMP table on a
//! connection of its own (never one from the pool), checked there, and reach the target with one
//! INSERT ... SELECT inside one transaction: all rows arrive or none.
//! No SQL text comes from the page. Names are quoted, types come from a fixed list or from the
//! catalog, values travel through COPY or as parameters.
use crate::{dial, key, lit, open, qi, ro, who, yazan, App, E, R};
use axum::{extract::State, http::HeaderMap, Json};
use serde::Deserialize;
use serde_json::{json, Value};
use std::{
    collections::{BTreeMap, HashSet},
    pin::pin,
    sync::{Arc, LazyLock, Mutex},
    time::{Duration, Instant},
};
use tokio::sync::Mutex as AMutex;
use tokio_postgres::{
    binary_copy::BinaryCopyInWriter,
    types::{ToSql, Type},
    Client, GenericClient, Transaction,
};

const MAX_COLS: usize = 1000;
/// A staged file nobody touched this long is dropped with its connection.
const IDLE: Duration = Duration::from_secs(20 * 60);
/// Types a new table may get: name on the page -> SQL type.
const TYPES: [(&str, &str); 11] = [
    ("text", "text"),
    ("integer", "integer"),
    ("bigint", "bigint"),
    ("numeric", "numeric"),
    ("double precision", "double precision"),
    ("boolean", "boolean"),
    ("date", "date"),
    ("timestamp", "timestamp without time zone"),
    ("timestamptz", "timestamp with time zone"),
    ("uuid", "uuid"),
    ("jsonb", "jsonb"),
];
/// Trimmed off both ends of a cell: space, tab, line ends, no-break space.
const WS: &str = "E' \\t\\r\\n\\u00a0'";
const NUM: &str = "'^[+-]?([0-9]+\\.?[0-9]*|\\.[0-9]+)([eE][+-]?[0-9]+)?$'";

/// What is fixed for one staged file.
#[derive(Clone)]
struct Ctx {
    ncols: usize,
    /// search_path of the role: the write runs with it, so triggers of the target find their things
    path: String,
    /// server_version_num
    pg: i32,
    /// schema of PostGIS, quoted
    gis: Option<String>,
    /// pg_temp.pgm_geom exists: bad WKT gives NULL, not an error
    safe_geom: bool,
}
struct Job {
    id: String,
    tok: String,
    cl: Client,
    rows: i64,
    used: Instant,
    ctx: Ctx,
}
/// One import at a time: one window, one file.
static JOB: LazyLock<Mutex<Option<Arc<AMutex<Job>>>>> = LazyLock::new(Default::default);

/// Drop the staged file and close its connection.
pub fn forget() {
    *JOB.lock().unwrap() = None;
}
async fn job(id: &str, tok: &str) -> R<tokio::sync::OwnedMutexGuard<Job>> {
    let j = JOB.lock().unwrap().clone().ok_or("Aktarım oturumu kapanmış. Dosyayı yeniden seç.")?;
    let mut g = j.lock_owned().await;
    if g.id != id || g.tok != tok {
        return Err("Aktarım oturumu kapanmış. Dosyayı yeniden seç.".into());
    }
    g.used = Instant::now();
    Ok(g)
}

/// Schema of an installed extension, quoted.
async fn ext<C: GenericClient>(c: &C, name: &str) -> R<Option<String>> {
    let q = "SELECT quote_ident(n.nspname) FROM pg_extension e JOIN pg_namespace n ON n.oid = e.extnamespace WHERE e.extname = $1::text";
    Ok(c.query_opt(q, &[&name]).await?.map(|r| r.get(0)))
}

struct TCol {
    name: String,
    /// type as shown, with its length: character varying(20)
    ty: String,
    /// type to cast text to. No length for strings: a cast would cut long text silently, the insert itself refuses it.
    cast: String,
    notnull: bool,
    hasdef: bool,
    /// 'a' always, 'd' by default, '' none
    identity: String,
    generated: bool,
    /// place in the primary key, 0 if not in it
    pk: i32,
    /// pg_type.typcategory
    cat: String,
    /// sequence behind the default or identity, 0 if none
    seq: u32,
}
impl TCol {
    fn int(&self) -> bool {
        matches!(self.cast.as_str(), "smallint" | "integer" | "bigint")
    }
}
struct GCol {
    name: String,
    /// POINT, MULTIPOLYGON, GEOMETRY ...
    gtype: String,
    srid: i32,
    dims: i32,
    geog: bool,
}
struct TFk {
    name: String,
    parent: String,
    cc: Vec<String>,
    pc: Vec<String>,
    pcast: Vec<String>,
}
struct Target {
    nsp: String,
    rel: String,
    cols: Vec<TCol>,
    geoms: Vec<GCol>,
    fks: Vec<TFk>,
    can_insert: bool,
    can_select: bool,
    /// a partitioned table
    parted: bool,
}
impl Target {
    fn name(&self) -> String {
        format!("{}.{}", qi(&self.nsp), qi(&self.rel))
    }
    fn col(&self, n: &str) -> Option<&TCol> {
        self.cols.iter().find(|c| c.name == n)
    }
    fn pk(&self) -> Vec<&TCol> {
        let mut v: Vec<&TCol> = self.cols.iter().filter(|c| c.pk > 0).collect();
        v.sort_by_key(|c| c.pk);
        v
    }
}

/// Columns, key, sequences, geometry columns and FKs of a table that may take rows.
/// Run with search_path = pg_catalog, so format_type writes the schema of every other type.
async fn target<C: GenericClient>(c: &C, oid: u32, gis: &Option<String>) -> R<Target> {
    let head = c
        .query_opt(
            "SELECT n.nspname::text, c.relname::text, has_table_privilege(c.oid, 'INSERT'), has_table_privilege(c.oid, 'SELECT'), c.relkind = 'p'
             FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
             WHERE c.oid = $1 AND c.relkind IN ('r', 'p') AND n.nspname !~ '^pg_' AND n.nspname <> 'information_schema'",
            &[&oid],
        )
        .await?
        .ok_or("Tablo bulunamadı")?;
    let (nsp, rel): (String, String) = (head.get(0), head.get(1));
    let cols = c
        .query(
            "SELECT a.attname::text, format_type(a.atttypid, a.atttypmod),
               format_type(a.atttypid, CASE WHEN y.typcategory IN ('S', 'V') THEN NULL ELSE a.atttypmod END),
               a.attnotnull, a.atthasdef, coalesce(to_jsonb(a)->>'attidentity', ''), coalesce(to_jsonb(a)->>'attgenerated', '') <> '',
               coalesce((SELECT k.o::int4 FROM pg_index i CROSS JOIN LATERAL unnest(i.indkey::int2[]) WITH ORDINALITY k(n, o)
                         WHERE i.indrelid = a.attrelid AND i.indisprimary AND k.n = a.attnum), 0),
               y.typcategory::text,
               coalesce((SELECT q.seq FROM (
                   SELECT d.objid AS seq FROM pg_depend d JOIN pg_class sc ON sc.oid = d.objid AND sc.relkind = 'S'
                   WHERE d.classid = 'pg_class'::regclass AND d.refclassid = 'pg_class'::regclass
                     AND d.refobjid = a.attrelid AND d.refobjsubid = a.attnum AND d.deptype IN ('a', 'i')
                   UNION ALL
                   SELECT d.refobjid FROM pg_attrdef ad
                   JOIN pg_depend d ON d.classid = 'pg_attrdef'::regclass AND d.objid = ad.oid AND d.refclassid = 'pg_class'::regclass
                   JOIN pg_class sc ON sc.oid = d.refobjid AND sc.relkind = 'S'
                   WHERE ad.adrelid = a.attrelid AND ad.adnum = a.attnum) q LIMIT 1), 0::oid)
             FROM pg_attribute a JOIN pg_type y ON y.oid = a.atttypid
             WHERE a.attrelid = $1 AND a.attnum > 0 AND NOT a.attisdropped ORDER BY a.attnum",
            &[&oid],
        )
        .await?
        .iter()
        .map(|r| TCol {
            name: r.get(0),
            ty: r.get(1),
            cast: r.get(2),
            notnull: r.get(3),
            hasdef: r.get(4),
            identity: r.get(5),
            generated: r.get(6),
            pk: r.get(7),
            cat: r.get(8),
            seq: r.get(9),
        })
        .collect();
    let mut geoms = vec![];
    if let Some(p) = gis {
        // PostGIS lists only the tables this user may read already; for the others the column's own type says it
        let q = if head.get(3) {
            format!(
                "SELECT f_geometry_column::text, upper(type::text), srid, coord_dimension, false FROM {p}.geometry_columns WHERE f_table_schema = $1::text AND f_table_name = $2::text
                 UNION ALL SELECT f_geography_column::text, upper(type::text), coalesce(srid, 0), coalesce(coord_dimension, 2), true FROM {p}.geography_columns WHERE f_table_schema = $1::text AND f_table_name = $2::text"
            )
        } else {
            format!(
                "SELECT a.attname::text, upper({p}.postgis_typmod_type(a.atttypmod)), coalesce({p}.postgis_typmod_srid(a.atttypmod), 0), coalesce({p}.postgis_typmod_dims(a.atttypmod), 2), y.typname = 'geography'
                 FROM pg_attribute a JOIN pg_type y ON y.oid = a.atttypid WHERE a.attrelid = format('%I.%I', $1::text, $2::text)::regclass AND a.attnum > 0 AND NOT a.attisdropped
                   AND y.oid IN ('{p}.geometry'::regtype, '{p}.geography'::regtype) ORDER BY a.attnum"
            )
        };
        for r in c.query(&q, &[&nsp, &rel]).await? {
            geoms.push(GCol { name: r.get(0), gtype: r.get(1), srid: r.get(2), dims: r.get(3), geog: r.get(4) });
        }
    }
    let fks = c
        .query(
            "SELECT k.conname::text, format('%I.%I', n.nspname, p.relname),
               ARRAY(SELECT a.attname::text FROM unnest(k.conkey) WITH ORDINALITY u(n, o) JOIN pg_attribute a ON a.attrelid = k.conrelid AND a.attnum = u.n ORDER BY o),
               ARRAY(SELECT a.attname::text FROM unnest(k.confkey) WITH ORDINALITY u(n, o) JOIN pg_attribute a ON a.attrelid = k.confrelid AND a.attnum = u.n ORDER BY o),
               ARRAY(SELECT format_type(a.atttypid, NULL) FROM unnest(k.confkey) WITH ORDINALITY u(n, o) JOIN pg_attribute a ON a.attrelid = k.confrelid AND a.attnum = u.n ORDER BY o)
             FROM pg_constraint k JOIN pg_class p ON p.oid = k.confrelid JOIN pg_namespace n ON n.oid = p.relnamespace
             WHERE k.contype = 'f' AND k.conrelid = $1 AND has_schema_privilege(n.oid, 'USAGE')
               AND NOT EXISTS (SELECT FROM unnest(k.confkey) u(n) WHERE NOT has_column_privilege(p.oid, u.n, 'SELECT')) ORDER BY k.conname",
            &[&oid],
        )
        .await?
        .iter()
        .map(|r| TFk { name: r.get(0), parent: r.get(1), cc: r.get(2), pc: r.get(3), pcast: r.get(4) })
        .collect();
    Ok(Target { nsp, rel, cols, geoms, fks, can_insert: head.get(2), can_select: head.get(3), parted: head.get(4) })
}

/// What this file needs on a table to write to it, as GRANT commands for the import user. Run by an admin.
/// Its parents are only looked at, and only their key columns: the check names rows that have no parent.
pub async fn haklar(tx: &Transaction<'_>, oid: u32, update: bool, truncate: bool) -> R<Vec<String>> {
    let kim = crate::yetki::YAZAN;
    let t = target(tx, oid, &None).await?;
    let r = tx.query_one("SELECT relrowsecurity, current_setting('server_version_num')::int4 FROM pg_class WHERE oid = $1", &[&oid]).await?;
    if r.get(0) && !onarildi(r.get(1)) {
        return Err(
            "Bu tabloda satır güvenliği (RLS) var ve sunucunun sürümünde ON CONFLICT bunu aşabiliyor (CVE-2026-120154). Önce PostgreSQL güncellenmeli.".into(),
        );
    }
    let mut v = vec![
        format!("GRANT USAGE ON SCHEMA {} TO {kim}", qi(&t.nsp)),
        format!("GRANT SELECT, INSERT{}{} ON TABLE {} TO {kim}", if update { ", UPDATE" } else { "" }, if truncate { ", TRUNCATE" } else { "" }, t.name()),
    ];
    // before PostgreSQL 13 these two ask for the right on every partition as well
    if (update || truncate) && r.get::<_, i32>(1) < 130_000 {
        let q = "WITH RECURSIVE a AS (SELECT inhrelid AS o FROM pg_inherits WHERE inhparent = $1 UNION SELECT inhrelid FROM pg_inherits JOIN a ON inhparent = o)
                 SELECT format('%I.%I', nspname, relname) FROM a JOIN pg_class c ON c.oid = o JOIN pg_namespace n ON n.oid = relnamespace WHERE relkind IN ('r', 'p') ORDER BY 1";
        let ne = [(update, "UPDATE"), (truncate, "TRUNCATE")].iter().filter(|x| x.0).map(|x| x.1).collect::<Vec<_>>().join(", ");
        v.extend(tx.query(q, &[&oid]).await?.iter().map(|b| format!("GRANT {ne} ON TABLE {} TO {kim}", b.get::<_, String>(0))));
    }
    for c in t.cols.iter().filter(|c| c.seq != 0) {
        if let Some((name, ..)) = seq_state(tx, c.seq).await? {
            v.push(format!("GRANT USAGE, SELECT, UPDATE ON SEQUENCE {name} TO {kim}"));
            // UPDATE: setval
        }
    }
    let q = "SELECT DISTINCT format('GRANT USAGE ON SCHEMA %I TO ', n.nspname), format('GRANT SELECT (%s) ON TABLE %I.%I TO ',
               (SELECT string_agg(quote_ident(attname), ', ' ORDER BY attnum) FROM pg_attribute WHERE attrelid = p.oid AND attnum = ANY (k.confkey)), n.nspname, p.relname)
             FROM pg_constraint k JOIN pg_class p ON p.oid = k.confrelid JOIN pg_namespace n ON n.oid = p.relnamespace WHERE k.contype = 'f' AND k.conrelid = $1 AND k.confrelid <> $1";
    for r in tx.query(q, &[&oid]).await? {
        v.extend([r.get::<_, String>(0) + kim, r.get::<_, String>(1) + kim]);
    }
    Ok(v)
}
/// Servers of November 2026 and later: the release that closed CVE-2026-120154.
fn onarildi(pg: i32) -> bool {
    let (major, minor) = (pg / 10_000, pg % 10_000);
    major >= 19 || [(18, 7), (17, 12), (16, 16), (15, 20), (14, 25)].iter().any(|(a, b)| major == *a && minor >= *b)
}

/// Sequence as it stands: name, step, start, last value handed out (None if never used or not readable).
async fn seq_state<C: GenericClient>(c: &C, oid: u32) -> R<Option<(String, i64, i64, Option<i64>)>> {
    let q = "SELECT format('%I.%I', n.nspname, c.relname), s.seqincrement, s.seqstart,
               CASE WHEN has_sequence_privilege(c.oid, 'SELECT,USAGE') THEN pg_sequence_last_value(c.oid) END
             FROM pg_sequence s JOIN pg_class c ON c.oid = s.seqrelid JOIN pg_namespace n ON n.oid = c.relnamespace WHERE s.seqrelid = $1";
    Ok(c.query_opt(q, &[&oid]).await?.map(|r| (r.get(0), r.get(1), r.get(2), r.get(3))))
}

#[derive(Deserialize)]
pub struct Info {
    #[serde(default)]
    table: u32,
}
/// What the page needs before a file is sent: where a new table may go, and what an existing table expects.
pub async fn info(State(app): State<App>, h: HeaderMap, Json(q): Json<Info>) -> R<Json<Value>> {
    let c = yazan(&app, &h)?.1;
    let mut cl = open(&c).await?;
    let tx = ro(&mut cl).await?;
    let gis = ext(&tx, "postgis").await?;
    let schemas: Vec<Value> = tx
        .query(
            "SELECT nspname::text, has_schema_privilege(oid, 'CREATE') FROM pg_namespace
             WHERE nspname !~ '^pg_' AND nspname <> 'information_schema' ORDER BY nspname <> 'public', nspname",
            &[],
        )
        .await?
        .iter()
        .map(|r| json!({"name": r.get::<_, String>(0), "create": r.get::<_, bool>(1)}))
        .collect();
    // what was given to this user so far, its own tables aside
    let yaz: Vec<String> = tx
        .query(
            "SELECT format('%I.%I', n.nspname, c.relname) FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
             WHERE c.relkind IN ('r', 'p') AND n.nspname !~ '^pg_' AND n.nspname <> 'information_schema' AND c.relowner <> current_user::regrole
               AND has_table_privilege(c.oid, 'INSERT') AND NOT has_table_privilege('public', c.oid, 'INSERT') ORDER BY 1",
            &[],
        )
        .await?
        .iter()
        .map(|r| r.get(0))
        .collect();
    let mut out = json!({"gis": gis.is_some(), "schemas": schemas, "user": c.user, "yaz": yaz,
        "pg": tx.query_one("SELECT current_setting('server_version_num')::int4", &[]).await?.get::<_, i32>(0)});
    if q.table != 0 {
        let t = target(&tx, q.table, &gis).await?;
        let mut cols = vec![];
        for c in &t.cols {
            let mut v = json!({"n": c.name, "t": c.ty, "nn": c.notnull, "def": c.hasdef, "identity": c.identity, "gen": c.generated, "pk": c.pk, "cat": c.cat, "int": c.int()});
            if c.seq != 0 {
                if let Some((name, inc, start, last)) = seq_state(&tx, c.seq).await? {
                    let max: Option<i64> = if c.int() && t.can_select {
                        tx.batch_execute("SAVEPOINT m").await?;
                        match tx.query_one(&format!("SELECT max({})::int8 FROM {}", qi(&c.name), t.name()), &[]).await {
                            Ok(r) => r.get(0),
                            Err(_) => {
                                tx.batch_execute("ROLLBACK TO m").await?;
                                None
                            }
                        }
                    } else {
                        None
                    };
                    let behind = inc > 0 && max.is_some_and(|m| m > last.unwrap_or(start - inc));
                    let ok: bool = tx.query_one("SELECT has_sequence_privilege($1::oid, 'UPDATE')", &[&c.seq]).await?.get(0);
                    v["seq"] = json!({"name": name, "last": last, "max": max, "behind": behind, "ok": ok});
                }
            }
            cols.push(v);
        }
        let mut geoms = vec![];
        for g in &t.geoms {
            let mut v = json!({"n": g.name, "type": g.gtype, "srid": g.srid, "dims": g.dims, "geog": g.geog});
            if let (Some(p), false) = (&gis, g.geog) {
                v["box"] = extent(&tx, p, &t, g).await;
            }
            geoms.push(v);
        }
        let r = tx.query_one("SELECT has_table_privilege($1::oid, 'UPDATE'), has_table_privilege($1::oid, 'TRUNCATE')", &[&q.table]).await?;
        out["target"] = json!({"oid": q.table, "name": t.name(), "cols": cols, "geoms": geoms, "insert": t.can_insert, "select": t.can_select,
            "update": r.get::<_, bool>(0), "truncate": r.get::<_, bool>(1)});
    }
    Ok(Json(out))
}

/// SRID to write into a column that declares none, and the sentence that says so. The rows already there
/// decide if they agree, so the table does not end up with two systems; else the file's own (`from`) is kept.
/// 0 is an answer, too: write the coordinates as they are.
async fn free_srid(c: &Transaction<'_>, p: &str, t: &Target, g: &GCol, from: i32, truncate: bool) -> R<(i32, String)> {
    // tables made by AddGeometryColumn long ago carry a rule for it, and the rule may want none
    let rule = "SELECT EXISTS (SELECT FROM pg_constraint k JOIN pg_attribute a ON a.attrelid = k.conrelid AND a.attnum = ANY (k.conkey)
                WHERE k.contype = 'c' AND k.conrelid = format('%I.%I', $1::text, $2::text)::regclass AND a.attname = $3::text
                  AND pg_get_constraintdef(k.oid) ~* 'srid\\([^()]*\\) = 0\\M')";
    let rule: bool = c.query_one(rule, &[&t.nsp, &t.rel, &g.name]).await?.get(0);
    // a partition on another server may refuse this user: that must not stop an import that never goes there
    c.batch_execute("SAVEPOINT z").await?;
    let q = format!("SELECT min({p}.ST_SRID(t.{0}::{p}.geometry)), max({p}.ST_SRID(t.{0}::{p}.geometry)) FROM {1} t", qi(&g.name), t.name());
    let seen: Option<(Option<i32>, Option<i32>)> = match c.query_one(&q, &[]).await {
        Ok(r) => Some((r.get(0), r.get(1))),
        Err(_) => {
            c.batch_execute("ROLLBACK TO z").await?;
            None
        }
    };
    // plain geography is WGS 84 by definition
    let own = if g.geog { 4326 } else { from };
    let (to, why) = match seen {
        _ if rule => (0, "Tablonun kuralı sistem bilgisi olmayan kayıt istiyor"),
        Some((Some(a), Some(b))) if a == b && a > 0 => (a, "Tablodaki kayıtlar bu sistemi kullanıyor"),
        Some((Some(0), Some(0))) if !truncate => (0, "Tablodaki kayıtlarda da sistem yazmıyor"),
        other => {
            if own == 0 {
                return Err(format!(
                    "{:?} kolonunun koordinat sistemi tanımlı değil, dosyanınki de bir EPSG koduyla tanınmadı. Dosyanın sistemini EPSG koduyla seç.",
                    g.name
                )
                .into());
            }
            let why = match other {
                Some((Some(0), Some(0))) => "Tablodaki kayıtlarda sistem yazmıyor, ama hepsi silinecek",
                Some((Some(_), _)) => "Tablodaki kayıtlar birden çok sistem kullanıyor",
                Some(_) => "Tabloda şekil yok",
                None => "Tablodaki kayıtlar okunamadı",
            };
            (own, why)
        }
    };
    let how = match to {
        0 => "koordinatlar dosyadaki gibi, sistem bilgisi olmadan (SRID 0) yazılacak".to_string(),
        _ if to == from || g.geog => format!("şekiller EPSG:{to} olarak yazılacak"),
        _ => format!("şekiller EPSG:{to} sistemine dönüştürülüp yazılacak"),
    };
    Ok((to, format!("{:?} kolonunun koordinat sistemi tanımlı değil. {why}: {how}.", g.name)))
}

/// Where the rows already in a geometry column lie, as [west, south, east, north] in degrees. From the
/// planner statistics, no row is read. Null if there are none or the column has no known coordinate system.
async fn extent(tx: &Transaction<'_>, p: &str, t: &Target, g: &GCol) -> Value {
    if g.srid <= 0 || tx.batch_execute("SAVEPOINT e").await.is_err() {
        return Value::Null;
    }
    let q = format!(
        "SELECT {p}.ST_XMin(b), {p}.ST_YMin(b), {p}.ST_XMax(b), {p}.ST_YMax(b)
         FROM (SELECT {p}.ST_Transform({p}.ST_SetSRID({p}.ST_EstimatedExtent($1::text, $2::text, $3::text)::{p}.geometry, {}), 4326) AS b) x WHERE b IS NOT NULL",
        g.srid
    );
    match tx.query_opt(&q, &[&t.nsp, &t.rel, &g.name]).await {
        Ok(Some(r)) => json!([r.get::<_, f64>(0), r.get::<_, f64>(1), r.get::<_, f64>(2), r.get::<_, f64>(3)]),
        Ok(None) => Value::Null,
        Err(_) => {
            let _ = tx.batch_execute("ROLLBACK TO e").await;
            Value::Null
        }
    }
}

#[derive(Deserialize)]
pub struct Begin {
    cols: usize,
}
/// Open the connection of this import and make the staging table: n = row number in the file,
/// g = geometry the page read (hex EWKB), c1.. = the cells as text.
pub async fn begin(State(app): State<App>, h: HeaderMap, Json(b): Json<Begin>) -> R<Json<Value>> {
    let (tok, c) = yazan(&app, &h)?;
    if b.cols > MAX_COLS {
        return Err(format!("Dosyada {} kolon var; en çok {MAX_COLS} kolon aktarılır.", b.cols).into());
    }
    forget();
    let cl = dial(&c, key(&c)).await?.take();
    let r = cl.query_one("SELECT current_setting('search_path'), current_setting('server_version_num')::int4", &[]).await?;
    let (path, pg): (String, i32) = (r.get(0), r.get(1));
    cl.batch_execute(
        "SET search_path = pg_catalog, pg_temp; SET statement_timeout = 0; SET lock_timeout = '5s'; SET idle_in_transaction_session_timeout = '10min';
         SET client_min_messages = warning; SET standard_conforming_strings = on; SET bytea_output = 'hex'; SET extra_float_digits = 1",
    )
    .await?;
    let cols: String = (1..=b.cols).map(|i| format!(", c{i} text")).collect();
    cl.batch_execute(&format!("CREATE TEMP TABLE pgm_stage (n int8 NOT NULL, g text{cols})")).await.map_err(|e| {
        let E(m) = E::from(e);
        E(format!("Geçici tablo açılamadı (veritabanında TEMP yetkisi gerekir): {m}"))
    })?;
    let gis = ext(&cl, "postgis").await?;
    let mut safe_geom = false;
    if let Some(p) = &gis {
        // a broken WKT cell must count as a bad row, not stop the whole check
        let f = format!(
            "CREATE FUNCTION pg_temp.pgm_geom(t text) RETURNS {p}.geometry LANGUAGE plpgsql IMMUTABLE AS
             $f$ BEGIN RETURN t::{p}.geometry; EXCEPTION WHEN OTHERS THEN RETURN NULL; END $f$"
        );
        safe_geom = cl.batch_execute(&f).await.is_ok();
    }
    let id = crate::token()?;
    let ctx = Ctx { ncols: b.cols, path, pg, gis: gis.clone(), safe_geom };
    let j = Arc::new(AMutex::new(Job { id: id.clone(), tok, cl, rows: 0, used: Instant::now(), ctx }));
    *JOB.lock().unwrap() = Some(j.clone());
    // an abandoned file must not hold a session on the server for ever
    let weak = Arc::downgrade(&j);
    tokio::spawn(async move {
        loop {
            tokio::time::sleep(Duration::from_secs(60)).await;
            let Some(j) = weak.upgrade() else { return };
            if j.lock().await.used.elapsed() > IDLE {
                let mut cur = JOB.lock().unwrap();
                if cur.as_ref().is_some_and(|c| Arc::ptr_eq(c, &j)) {
                    *cur = None;
                }
                return;
            }
        }
    });
    Ok(Json(json!({"id": id, "gis": gis.is_some(), "pg": pg})))
}

#[derive(Deserialize)]
pub struct Rows {
    id: String,
    /// each row: geometry or null, then one cell per column
    rows: Vec<Vec<Option<String>>>,
}
pub async fn rows(State(app): State<App>, h: HeaderMap, Json(b): Json<Rows>) -> R<Json<Value>> {
    let (tok, _) = who(&app, &h)?;
    let mut j = job(&b.id, &tok).await?;
    let width = j.ctx.ncols + 1;
    if let Some(bad) = b.rows.iter().position(|r| r.len() != width) {
        return Err(format!("{}. satırda kolon sayısı tutmuyor.", j.rows + bad as i64 + 1).into());
    }
    let cols: String = (1..=j.ctx.ncols).map(|i| format!(", c{i}")).collect();
    let sink = j.cl.copy_in(&format!("COPY pg_temp.pgm_stage (n, g{cols}) FROM STDIN BINARY")).await?;
    let mut types = vec![Type::INT8];
    types.resize(width + 1, Type::TEXT);
    let mut w = pin!(BinaryCopyInWriter::new(sink, &types));
    let first = j.rows;
    for (i, r) in b.rows.iter().enumerate() {
        let n = first + i as i64 + 1;
        // text can not hold a zero byte
        let clean: Vec<Option<String>> = r.iter().map(|c| c.as_ref().map(|s| if s.contains('\0') { s.replace('\0', "") } else { s.clone() })).collect();
        let mut v: Vec<&(dyn ToSql + Sync)> = Vec::with_capacity(width + 1);
        v.push(&n);
        v.extend(clean.iter().map(|c| c as &(dyn ToSql + Sync)));
        w.as_mut().write(&v).await?;
    }
    w.as_mut().finish().await?;
    j.rows += b.rows.len() as i64;
    Ok(Json(json!({"rows": j.rows})))
}

#[derive(Deserialize)]
struct Col {
    /// column of the file, counted from 1
    src: usize,
    /// column of the target; for a new table the name it gets
    name: String,
    /// new table only: one of TYPES
    #[serde(default)]
    ty: String,
}
#[derive(Deserialize)]
struct Geom {
    /// "g": read by the page (shapefile, GeoJSON, KML), "wkt": a text column, "xy": two number columns
    kind: String,
    #[serde(default)]
    wkt: usize,
    #[serde(default)]
    x: usize,
    #[serde(default)]
    y: usize,
    #[serde(default)]
    z: usize,
    /// geometry column of the target; for a new table the name it gets
    col: String,
    /// coordinate system of the file: an SRID, or 0 with `prj` set
    #[serde(default)]
    from: i32,
    /// text of the .prj file, given to PROJ as it is
    #[serde(default)]
    prj: String,
    /// new table only: SRID to store in
    #[serde(default)]
    to: i32,
    /// new table only: "2" drop Z, "3" always Z, "" as in the file. An existing column decides for itself.
    #[serde(default)]
    dims: String,
    /// new table only: "yes", "no", "" = make all multi if the file mixes single and multi
    #[serde(default)]
    multi: String,
    /// repair invalid shapes
    #[serde(default)]
    fix: bool,
    /// x and y came swapped (latitude first)
    #[serde(default)]
    flip: bool,
    /// new table only: GiST index
    #[serde(default)]
    index: bool,
}
#[derive(Deserialize)]
pub struct Plan {
    id: String,
    /// existing target, 0 for a new table
    #[serde(default)]
    table: u32,
    #[serde(default)]
    schema: String,
    #[serde(default)]
    name: String,
    /// new table: name of the key column to add, '' for none
    #[serde(default)]
    idcol: String,
    #[serde(default)]
    comment: String,
    cols: Vec<Col>,
    #[serde(default)]
    geom: Option<Geom>,
    /// decimal mark in the file: "," or "."
    #[serde(default)]
    decimal: String,
    /// order in dates like 03.04.2024: "DMY", "MDY" or "YMD"
    #[serde(default)]
    dates: String,
    #[serde(default)]
    trim: bool,
    /// an empty text cell becomes NULL
    #[serde(default)]
    empty_null: bool,
    /// existing target, a row whose key is there already: "" stop, "skip", "update"
    #[serde(default)]
    conflict: String,
    /// existing target with a whole-number key that has no default: go on from the biggest value
    #[serde(default)]
    fill_key: bool,
    /// existing target: pull a sequence that fell behind up to the biggest value before inserting
    #[serde(default)]
    fix_seq: bool,
    /// existing target: empty it first, in the same transaction
    #[serde(default)]
    truncate: bool,
    /// with "Aktar": the SRID the check has shown
    #[serde(default)]
    srid: Option<i32>,
}

#[derive(Clone, Copy, PartialEq)]
enum Fam {
    Text,
    Int,
    Num,
    Bool,
    Other,
}
fn ident(s: &str, what: &str) -> R<String> {
    if s.is_empty() || s.len() > 63 || s.contains('\0') {
        return Err(format!("{what} adı 1–63 bayt olmalı: {s:?}").into());
    }
    Ok(qi(s))
}

/// One column of the insert: target name, cleaned text of the cell, value to insert, type for the check.
struct Out {
    name: String,
    src: usize,
    /// cell as text after trimming and number clean-up; NULL when empty
    norm: String,
    /// value handed to INSERT
    val: String,
    /// type text for pg_input_is_valid, '' if any text fits
    check: String,
    notnull: bool,
}

struct Built<'a> {
    plan: &'a Plan,
    tgt: Option<Target>,
    /// quoted schema.table
    table: String,
    outs: Vec<Out>,
    /// FROM clause that yields `s` (staged row) and, with geometry, `r.g` raw, `v.g` cleaned, `f.g` final
    from: String,
    gcol: Option<String>,
    /// SRID the final geometry has
    to: i32,
    /// where `to` comes from when the target column does not say it
    to_why: Option<String>,
    multi: bool,
    geog: bool,
    /// text parameters of the statements ($1 = .prj text when set)
    args: Vec<String>,
}

impl Plan {
    fn num(&self, c: &str) -> String {
        let x = format!("NULLIF(pg_catalog.btrim({c}, {WS}), '')");
        if self.decimal == "," {
            // 1.234,5 -> 1234.5 ; 12,5 -> 12.5
            format!("(SELECT CASE WHEN x ~ '^[+-]?[0-9]{{1,3}}(\\.[0-9]{{3}})+(,[0-9]+)?$' THEN pg_catalog.replace(pg_catalog.replace(x, '.', ''), ',', '.') ELSE pg_catalog.replace(x, ',', '.') END FROM (SELECT {x} AS x) n)")
        } else {
            // 1,234.5 -> 1234.5
            format!("(SELECT CASE WHEN x ~ '^[+-]?[0-9]{{1,3}}(,[0-9]{{3}})+(\\.[0-9]+)?$' THEN pg_catalog.replace(x, ',', '') ELSE x END FROM (SELECT {x} AS x) n)")
        }
    }
    fn norm(&self, src: usize, fam: Fam) -> String {
        let c = format!("s.c{src}");
        let x = format!("NULLIF(pg_catalog.btrim({c}, {WS}), '')");
        match fam {
            Fam::Text => {
                let c = if self.trim { format!("pg_catalog.btrim({c}, {WS})") } else { c };
                if self.empty_null {
                    format!("NULLIF({c}, '')")
                } else {
                    c
                }
            }
            // 12.0 and 12,00 are whole numbers too
            Fam::Int => format!("pg_catalog.regexp_replace({}, '\\.0+$', '')", self.num(&c)),
            Fam::Num => self.num(&c),
            Fam::Bool => format!(
                "(SELECT CASE WHEN pg_catalog.lower(x) IN ('evet', 'e', 'doğru', 'dogru', 'var') THEN 'true' WHEN pg_catalog.lower(x) IN ('hayır', 'hayir', 'h', 'yanlış', 'yanlis', 'yok') THEN 'false' ELSE x END FROM (SELECT {x} AS x) n)"
            ),
            Fam::Other => x,
        }
    }
    fn datestyle(&self) -> &'static str {
        match self.dates.as_str() {
            "MDY" => "ISO, MDY",
            "YMD" => "ISO, YMD",
            _ => "ISO, DMY",
        }
    }
    fn prj(&self) -> Option<&str> {
        self.geom.as_ref().map(|g| g.prj.trim()).filter(|p| !p.is_empty())
    }
}

fn src_ok(src: usize, j: &Ctx) -> R<usize> {
    if src == 0 || src > j.ncols {
        return Err("Dosyada böyle bir kolon yok".into());
    }
    Ok(src)
}

/// Raw geometry of a staged row, no SRID yet.
fn raw_geom(plan: &Plan, g: &Geom, j: &Ctx, p: &str) -> R<String> {
    Ok(match g.kind.as_str() {
        "g" => format!("s.g::{p}.geometry"),
        "wkt" => {
            let c = format!("NULLIF(pg_catalog.btrim(s.c{}, {WS}), '')", src_ok(g.wkt, j)?);
            if j.safe_geom {
                format!("pg_temp.pgm_geom({c})")
            } else {
                format!("({c})::{p}.geometry")
            }
        }
        "xy" => {
            let (x, y) = (plan.num(&format!("s.c{}", src_ok(g.x, j)?)), plan.num(&format!("s.c{}", src_ok(g.y, j)?)));
            let z = if g.z > 0 { Some(plan.num(&format!("s.c{}", src_ok(g.z, j)?))) } else { None };
            let point = match &z {
                Some(z) => format!("CASE WHEN {z} ~ {NUM} THEN {p}.ST_MakePoint(({x})::float8, ({y})::float8, ({z})::float8) ELSE {p}.ST_MakePoint(({x})::float8, ({y})::float8) END"),
                None => format!("{p}.ST_MakePoint(({x})::float8, ({y})::float8)"),
            };
            format!("CASE WHEN {x} ~ {NUM} AND {y} ~ {NUM} THEN {point} END")
        }
        _ => return Err("Geometri kaynağı tanınmadı".into()),
    })
}
/// Text that should have given a geometry: not empty means the row has one, so NULL after reading is a bad row.
fn geom_given(g: &Geom) -> String {
    match g.kind.as_str() {
        "g" => "s.g IS NOT NULL".into(),
        "wkt" => format!("NULLIF(pg_catalog.btrim(s.c{}, {WS}), '') IS NOT NULL", g.wkt),
        _ => format!("(NULLIF(pg_catalog.btrim(s.c{}, {WS}), '') IS NOT NULL OR NULLIF(pg_catalog.btrim(s.c{}, {WS}), '') IS NOT NULL)", g.x, g.y),
    }
}

impl<'a> Built<'a> {
    /// Work out the statements for a plan. `multi`: None = decide from the data later.
    async fn new(plan: &'a Plan, j: &Ctx, c: &Transaction<'_>) -> R<Built<'a>> {
        let tgt = if plan.table != 0 { Some(target(c, plan.table, &j.gis).await?) } else { None };
        let table = match &tgt {
            Some(t) => t.name(),
            None => format!("{}.{}", ident(&plan.schema, "Şema")?, ident(&plan.name, "Tablo")?),
        };
        let mut seen = HashSet::new();
        let mut outs = vec![];
        for col in &plan.cols {
            src_ok(col.src, j)?;
            if !seen.insert(col.name.clone()) {
                return Err(format!("{:?} kolonu iki kez eşlenmiş.", col.name).into());
            }
            let (fam, cast, check, notnull) = match &tgt {
                Some(t) => {
                    let tc = t.col(&col.name).ok_or_else(|| E(format!("Hedef tabloda {:?} kolonu yok.", col.name)))?;
                    if tc.generated {
                        return Err(format!("{:?} hesaplanan bir kolon, değer yazılamaz.", col.name).into());
                    }
                    let fam = match tc.cat.as_str() {
                        "S" => Fam::Text,
                        "N" if tc.int() => Fam::Int,
                        "N" => Fam::Num,
                        "B" => Fam::Bool,
                        _ => Fam::Other,
                    };
                    // a string type with no length takes any text
                    let check = if fam == Fam::Text && tc.ty == tc.cast { String::new() } else { tc.ty.clone() };
                    (fam, tc.cast.clone(), check, tc.notnull)
                }
                None => {
                    ident(&col.name, "Kolon")?;
                    let ty = TYPES.iter().find(|t| t.0 == col.ty).ok_or("Kolon tipi tanınmadı")?.1;
                    let fam = match col.ty.as_str() {
                        "text" => Fam::Text,
                        "integer" | "bigint" => Fam::Int,
                        "numeric" | "double precision" => Fam::Num,
                        "boolean" => Fam::Bool,
                        _ => Fam::Other,
                    };
                    (fam, ty.to_string(), if fam == Fam::Text { String::new() } else { ty.to_string() }, false)
                }
            };
            let norm = plan.norm(col.src, fam);
            let val = if fam == Fam::Text { norm.clone() } else { format!("({norm})::{cast}") };
            outs.push(Out { name: col.name.clone(), src: col.src, norm, val, check, notnull });
        }
        let mut b =
            Built { plan, tgt, table, outs, from: "pg_temp.pgm_stage s".into(), gcol: None, to: 0, to_why: None, multi: false, geog: false, args: vec![] };
        if let Some(g) = &plan.geom {
            let p = j.gis.as_ref().ok_or("Bu veritabanında PostGIS kurulu değil; geometri aktarılamaz.")?;
            if seen.contains(&g.col) {
                return Err(format!("{:?} hem veri kolonu hem geometri kolonu olarak seçilmiş.", g.col).into());
            }
            let (to, dims, multi) = match &b.tgt {
                Some(t) => {
                    let gc = t.geoms.iter().find(|x| x.name == g.col).ok_or_else(|| E(format!("Hedef tabloda {:?} adlı geometri kolonu yok.", g.col)))?;
                    b.geog = gc.geog;
                    let mut to = gc.srid;
                    if to <= 0 {
                        let from = if plan.prj().is_some() { 0 } else { g.from.max(0) };
                        let (n, why) = free_srid(c, p, t, gc, from, plan.truncate).await?;
                        (to, b.to_why) = (n, Some(why));
                    }
                    (to, gc.dims, Some(gc.gtype.starts_with("MULTI")))
                }
                None => {
                    ident(&g.col, "Geometri kolonu")?;
                    if g.col == plan.idcol {
                        return Err("Geometri kolonu ile anahtar kolonu aynı adı taşıyor.".into());
                    }
                    let d = match g.dims.as_str() {
                        "2" => 2,
                        "3" => 3,
                        _ => 0,
                    };
                    (
                        g.to.max(0),
                        d,
                        match g.multi.as_str() {
                            "yes" => Some(true),
                            "no" => Some(false),
                            _ => None,
                        },
                    )
                }
            };
            b.to = to;
            let raw = raw_geom(plan, g, j, p)?;
            let mut v = "r.g".to_string();
            if g.flip {
                v = format!("{p}.ST_FlipCoordinates({v})");
            }
            v = match dims {
                2 => format!("{p}.ST_Force2D({v})"),
                3 => format!("{p}.ST_Force3DZ({v})"),
                4 => format!("{p}.ST_Force4D({v})"),
                _ => v,
            };
            let prj = plan.prj().map(str::to_string);
            let from = if prj.is_some() { 0 } else { g.from.max(0) };
            v = format!("{p}.ST_SetSRID({v}, {from})");
            // repaired pieces of the kind the shape had: a polygon stays a polygon
            let fixed = if g.fix {
                format!("CASE WHEN {p}.ST_IsValid(v.g) THEN v.g ELSE {p}.ST_CollectionHomogenize({p}.ST_CollectionExtract({p}.ST_MakeValid(v.g), {p}.ST_Dimension(v.g) + 1)) END")
            } else {
                "v.g".into()
            };
            let moved = match &prj {
                Some(t) if to > 0 => {
                    b.args.push(t.clone());
                    format!("{p}.ST_Transform({fixed}, $1::text, {to})")
                }
                Some(_) if b.tgt.is_none() => return Err("Hedef kolonun koordinat sistemi belli değil; .prj dönüşümü yapılamaz.".into()),
                _ if from == 0 || to == 0 || from == to => format!("{p}.ST_SetSRID({fixed}, {to})"),
                _ => format!("{p}.ST_Transform({fixed}, {to})"),
            };
            // decided from the data when the plan leaves it open
            b.multi = match multi {
                Some(m) => m,
                None => {
                    let probe = format!(
                        "SELECT count(DISTINCT pg_catalog.replace({p}.ST_GeometryType(r.g), 'ST_Multi', 'ST_')), bool_or({p}.ST_GeometryType(r.g) LIKE 'ST\\_Multi%')
                         FROM pg_temp.pgm_stage s CROSS JOIN LATERAL (SELECT {raw} AS g OFFSET 0) r WHERE r.g IS NOT NULL"
                    );
                    let r = c.query_one(&probe, &[]).await?;
                    r.get::<_, i64>(0) == 1 && r.get::<_, Option<bool>>(1).unwrap_or(false)
                }
            };
            let last = if b.multi { format!("{p}.ST_Multi(m.g)") } else { "m.g".into() };
            // OFFSET 0 keeps each step a step: without it the planner would paste the text of r.g
            // into every place it is used and read the same shape many times
            b.from = format!(
                "pg_temp.pgm_stage s CROSS JOIN LATERAL (SELECT {raw} AS g OFFSET 0) r
                 CROSS JOIN LATERAL (SELECT {v} AS g OFFSET 0) v
                 CROSS JOIN LATERAL (SELECT {moved} AS g OFFSET 0) m
                 CROSS JOIN LATERAL (SELECT {last} AS g OFFSET 0) f"
            );
            b.gcol = Some(g.col.clone());
        }
        Ok(b)
    }

    fn params(&self) -> Vec<&(dyn ToSql + Sync)> {
        self.args.iter().map(|a| a as &(dyn ToSql + Sync)).collect()
    }
    fn gval(&self, p: &str) -> String {
        if self.geog {
            format!("f.g::{p}.geography")
        } else {
            "f.g".into()
        }
    }

    /// Key column that gets its values here: one whole-number key, NOT NULL, no default, not in the file.
    fn fill(&self) -> Option<&TCol> {
        let t = self.tgt.as_ref()?;
        let pk = t.pk();
        let c = *pk.first()?;
        let mapped = self.outs.iter().any(|o| o.name == c.name);
        (self.plan.fill_key && pk.len() == 1 && c.int() && !c.hasdef && c.identity.is_empty() && !mapped).then_some(c)
    }

    /// Target columns that must get a value and get none.
    fn missing(&self) -> Vec<String> {
        let Some(t) = &self.tgt else { return vec![] };
        let fill = self.fill().map(|c| c.name.clone());
        t.cols
            .iter()
            .filter(|c| c.notnull && !c.hasdef && c.identity.is_empty() && !c.generated)
            .filter(|c| !self.outs.iter().any(|o| o.name == c.name) && self.gcol.as_ref() != Some(&c.name) && fill.as_ref() != Some(&c.name))
            .map(|c| c.name.clone())
            .collect()
    }

    fn insert(&self, p: &str) -> R<String> {
        let mut names: Vec<String> = self.outs.iter().map(|o| qi(&o.name)).collect();
        let mut vals: Vec<String> = self.outs.iter().map(|o| o.val.clone()).collect();
        if let Some(g) = &self.gcol {
            names.push(qi(g));
            vals.push(self.gval(p));
        }
        if let Some(k) = self.fill() {
            names.push(qi(&k.name));
            vals.push(format!("(SELECT coalesce(max(t.{0}), 0) FROM {1} t) + pg_catalog.row_number() OVER (ORDER BY s.n)", qi(&k.name), self.table));
        }
        if names.is_empty() {
            return Err("Aktarılacak kolon seçilmedi.".into());
        }
        let mut tail = String::new();
        let mut over = "";
        // xmax = 0: the row is new; anything else: an old row written again
        let (mut ret, mut fresh) = ("(xmax = 0) AS fresh".to_string(), "w.fresh".to_string());
        if let Some(t) = &self.tgt {
            if self.outs.iter().any(|o| t.col(&o.name).is_some_and(|c| c.identity == "a")) {
                over = " OVERRIDING SYSTEM VALUE";
            }
            // a partitioned table has no xmax to give back; without an update every row written is new
            if t.parted {
                ret = "true AS fresh".into();
            }
            match self.plan.conflict.as_str() {
                "skip" => tail = " ON CONFLICT DO NOTHING".into(),
                "update" => {
                    let pk = t.pk();
                    if pk.is_empty() || !pk.iter().all(|k| self.outs.iter().any(|o| o.name == k.name)) {
                        return Err("Var olan kaydı güncellemek için tablonun anahtar kolonları dosyadan eşlenmeli.".into());
                    }
                    let set: Vec<String> = names.iter().filter(|n| !pk.iter().any(|k| qi(&k.name) == **n)).map(|n| format!("{n} = EXCLUDED.{n}")).collect();
                    let keys: Vec<String> = pk.iter().map(|k| qi(&k.name)).collect();
                    tail = if set.is_empty() {
                        " ON CONFLICT DO NOTHING".into()
                    } else {
                        if t.parted {
                            // the whole statement sees the table as it was before it: a key found there is an old row
                            // (a row someone else adds meanwhile is updated, too, but counted as new)
                            ret = keys.join(", ");
                            let on: Vec<String> = keys.iter().map(|k| format!("t.{k} = w.{k}")).collect();
                            fresh = format!("NOT EXISTS (SELECT 1 FROM {} t WHERE {})", self.table, on.join(" AND "));
                        }
                        format!(" ON CONFLICT ({}) DO UPDATE SET {}", keys.join(", "), set.join(", "))
                    };
                }
                _ => {}
            }
        }
        Ok(format!(
            "WITH w AS (INSERT INTO {} ({}){over} SELECT {} FROM {} ORDER BY s.n{tail} RETURNING {ret})
             SELECT count(*) FILTER (WHERE q.f), count(*) FILTER (WHERE NOT q.f) FROM (SELECT {fresh} AS f FROM w OFFSET 0) q",
            self.table,
            names.join(", "),
            vals.join(", "),
            self.from
        ))
    }
}

const GEOMS: [(&str, &str); 7] = [
    ("ST_Point", "Point"),
    ("ST_LineString", "LineString"),
    ("ST_Polygon", "Polygon"),
    ("ST_MultiPoint", "MultiPoint"),
    ("ST_MultiLineString", "MultiLineString"),
    ("ST_MultiPolygon", "MultiPolygon"),
    ("ST_GeometryCollection", "GeometryCollection"),
];

/// Kinds and dimensions of the final geometries: (kind -> rows, flags seen: 0 2D, 1 M, 2 Z, 3 ZM).
async fn kinds(tx: &Transaction<'_>, b: &Built<'_>, p: &str) -> R<(BTreeMap<String, i64>, Vec<i16>)> {
    let q = format!("SELECT {p}.ST_GeometryType(f.g), {p}.ST_Zmflag(f.g)::int2, count(*) FROM {} WHERE f.g IS NOT NULL GROUP BY 1, 2", b.from);
    let (mut by, mut zm) = (BTreeMap::new(), vec![]);
    for r in tx.query(&q, &b.params()).await? {
        *by.entry(r.get::<_, String>(0)).or_insert(0) += r.get::<_, i64>(2);
        let f: i16 = r.get(1);
        if !zm.contains(&f) {
            zm.push(f);
        }
    }
    Ok((by, zm))
}
/// Column type of a new table for what the file holds: geometry(MultiPolygonZ, 4326).
fn geom_type(by: &BTreeMap<String, i64>, zm: &[i16]) -> R<String> {
    let kind = match by.len() {
        1 => GEOMS.iter().find(|g| by.contains_key(g.0)).map_or("Geometry", |g| g.1),
        _ => "Geometry",
    };
    let suffix = match zm {
        [] | [0] => "",
        [1] => "M",
        [2] => "Z",
        [3] => "ZM",
        _ => return Err("Dosyada hem 2 boyutlu hem Z değerli şekiller var. \"2 boyuta çevir\" ya da \"Z ekle\" seç.".into()),
    };
    Ok(format!("{kind}{suffix}"))
}

async fn begin_tx<'a>(j: &'a mut Job, plan: &Plan) -> R<Transaction<'a>> {
    let tx = j.cl.transaction().await?;
    tx.batch_execute(&format!("SET LOCAL datestyle = '{}'; SET LOCAL intervalstyle = 'postgres'", plan.datestyle())).await?;
    Ok(tx)
}

/// Look at the staged rows as the plan would write them. Nothing is written.
pub async fn check(State(app): State<App>, h: HeaderMap, Json(plan): Json<Plan>) -> R<Json<Value>> {
    let (tok, _) = who(&app, &h)?;
    let mut j = job(&plan.id, &tok).await?;
    let (ctx, rows) = (j.ctx.clone(), j.rows);
    let (pg, gis) = (ctx.pg, ctx.gis.clone());
    let tx = begin_tx(&mut j, &plan).await?;
    let b = Built::new(&plan, &ctx, &tx).await?;
    let (mut errors, mut warns): (Vec<String>, Vec<String>) = (vec![], vec![]);
    let mut out = json!({"rows": rows});
    if rows == 0 {
        errors.push("Dosyada aktarılacak satır yok.".into());
    }
    if let Some(t) = &b.tgt {
        if !t.can_insert {
            errors.push(format!("{} tablosuna kayıt ekleme yetkin yok.", t.name()));
        }
        let miss = b.missing();
        if !miss.is_empty() {
            errors.push(format!("Zorunlu kolonlar eşlenmedi ve varsayılan değerleri yok: {}", miss.join(", ")));
        }
    } else {
        let ok: Option<bool> =
            tx.query_opt("SELECT has_schema_privilege(oid, 'CREATE') FROM pg_namespace WHERE nspname = $1::text", &[&plan.schema]).await?.map(|r| r.get(0));
        match ok {
            None => errors.push(format!("{:?} adında şema yok.", plan.schema)),
            Some(false) => errors.push(format!("{:?} şemasında tablo oluşturma yetkin yok.", plan.schema)),
            Some(true) => {}
        }
        let there = "SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace WHERE n.nspname = $1::text AND c.relname = $2::text";
        if tx.query_opt(there, &[&plan.schema, &plan.name]).await?.is_some() {
            errors.push(format!("{} adında bir tablo ya da nesne zaten var. Başka ad ver ya da \"Var olan tablo\"yu seç.", b.table));
        }
        if !plan.idcol.is_empty() {
            ident(&plan.idcol, "Anahtar kolonu")?;
            if b.outs.iter().any(|o| o.name == plan.idcol) {
                errors.push(format!("Eklenecek anahtar kolonu ({:?}) dosyadaki bir kolonla aynı adı taşıyor. Birinin adını değiştir.", plan.idcol));
            }
        }
    }
    // each column: empty cells, and cells its type does not take (PostgreSQL 16+ can ask without failing)
    let soft = pg >= 160_000;
    let mut cols = vec![];
    if rows > 0 && !b.outs.is_empty() {
        let mut parts = vec![];
        for o in &b.outs {
            parts.push(format!("count(*) FILTER (WHERE {} IS NULL)", o.norm));
            parts.push(if soft && !o.check.is_empty() {
                format!("count(*) FILTER (WHERE NOT pg_catalog.pg_input_is_valid({}, {}))", o.norm, lit(&o.check))
            } else {
                "0::int8".into()
            });
        }
        // 2 results a column: ask in runs that stay under the 1664 result column limit
        let mut got: Vec<i64> = vec![];
        for chunk in parts.chunks(800) {
            let r = tx.query_one(&format!("SELECT {} FROM pg_temp.pgm_stage s", chunk.join(", ")), &[]).await?;
            got.extend((0..chunk.len()).map(|i| r.get::<_, i64>(i)));
        }
        for (i, o) in b.outs.iter().enumerate() {
            let (nulls, bad) = (got[2 * i], got[2 * i + 1]);
            let mut v = json!({"name": o.name, "src": o.src, "nulls": nulls, "bad": bad});
            if bad > 0 {
                let q = format!(
                    "SELECT s.n, pg_catalog.left(s.c{}, 60) FROM pg_temp.pgm_stage s WHERE NOT pg_catalog.pg_input_is_valid({}, {}) ORDER BY s.n LIMIT 5",
                    o.src,
                    o.norm,
                    lit(&o.check)
                );
                let s: Vec<Value> = tx.query(&q, &[]).await?.iter().map(|r| json!([r.get::<_, i64>(0), r.get::<_, Option<String>>(1)])).collect();
                v["sample"] = json!(s);
                errors.push(format!("{:?} kolonunda {bad} hücre {} tipine uymuyor.", o.name, o.check));
            }
            if o.notnull && nulls > 0 {
                errors.push(format!("{:?} kolonu boş olamaz; dosyada {nulls} satırda boş.", o.name));
            }
            cols.push(v);
        }
    }
    out["cols"] = json!(cols);
    let blocked = !errors.is_empty();
    // geometry: what kinds, how many broken, where it lands
    if let (Some(g), Some(p)) = (&plan.geom, &gis) {
        warns.extend(b.to_why.clone());
        let given = geom_given(g);
        let q = format!(
            "SELECT count(*) FILTER (WHERE NOT ({given})), count(*) FILTER (WHERE ({given}) AND r.g IS NULL),
               count(*) FILTER (WHERE NOT {p}.ST_IsValid(v.g)), count(*) FILTER (WHERE {p}.ST_IsEmpty(v.g)),
               count(*) FILTER (WHERE {p}.ST_Zmflag(r.g) >= 2), count(*) FILTER (WHERE r.g IS NOT NULL),
               (pg_catalog.array_agg(s.n ORDER BY s.n) FILTER (WHERE ({given}) AND r.g IS NULL))[1:5]
             FROM {}",
            b.from
        );
        tx.batch_execute("SAVEPOINT g").await?;
        let mut gj = json!({"col": g.col, "to": b.to, "multi": b.multi});
        match tx.query_one(&q, &b.params()).await {
            Err(e) => {
                tx.batch_execute("ROLLBACK TO g").await?;
                let E(m) = E::from(e);
                errors.push(format!("Geometri okunamadı ya da dönüştürülemedi: {m}"));
            }
            Ok(r) => {
                let (none, bad, invalid, empty, z, n): (i64, i64, i64, i64, i64, i64) = (r.get(0), r.get(1), r.get(2), r.get(3), r.get(4), r.get(5));
                gj["none"] = none.into();
                gj["bad"] = bad.into();
                gj["invalid"] = invalid.into();
                gj["empty"] = empty.into();
                gj["z"] = z.into();
                gj["n"] = n.into();
                gj["badrows"] = json!(r.get::<_, Option<Vec<i64>>>(6).unwrap_or_default());
                if bad > 0 {
                    errors.push(format!("{bad} satırda geometri okunamıyor (bozuk koordinat ya da WKT)."));
                }
                if invalid > 0 && !g.fix {
                    warns.push(format!("{invalid} şekil geçersiz (kendini kesen sınır gibi). \"Geçersiz şekilleri onar\" ile düzeltilebilir."));
                }
                if n == 0 && rows > 0 {
                    warns.push("Hiçbir satırda geometri yok.".into());
                }
                let (by, zm) = kinds(&tx, &b, p).await?;
                gj["kinds"] = json!(by.iter().map(|(k, v)| (k.trim_start_matches("ST_").to_string(), *v)).collect::<BTreeMap<_, _>>());
                match &b.tgt {
                    None => match geom_type(&by, &zm) {
                        Ok(t) => gj["type"] = t.into(),
                        Err(E(m)) => errors.push(m),
                    },
                    Some(t) => {
                        let gc = t.geoms.iter().find(|x| x.name == g.col).expect("checked in Built");
                        gj["type"] = gc.gtype.clone().into();
                        if gc.gtype != "GEOMETRY" {
                            let want = format!("ST_{}", gc.gtype);
                            let other: Vec<String> =
                                by.iter().filter(|(k, _)| k.to_uppercase() != want).map(|(k, v)| format!("{v} {}", k.trim_start_matches("ST_"))).collect();
                            if !other.is_empty() {
                                errors.push(format!("Hedef kolon {} kabul eder; dosyada {} var.", gc.gtype, other.join(", ")));
                            }
                        }
                    }
                }
                // where it lands, in degrees: the quickest way to see a wrong coordinate system
                if n > 0 && b.to > 0 {
                    let e = if b.to == 4326 { "f.g".to_string() } else { format!("{p}.ST_Transform(f.g, 4326)") };
                    let q = format!(
                        "SELECT {p}.ST_XMin(x), {p}.ST_YMin(x), {p}.ST_XMax(x), {p}.ST_YMax(x) FROM (SELECT {p}.ST_Extent({e}) AS x FROM {}) q",
                        b.from
                    );
                    tx.batch_execute("SAVEPOINT g").await?;
                    match tx.query_one(&q, &b.params()).await {
                        Ok(r) => {
                            let bx: Vec<Option<f64>> = (0..4).map(|i| r.get(i)).collect();
                            if let [Some(w), Some(s), Some(e), Some(nn)] = bx[..] {
                                gj["box"] = json!([w, s, e, nn]);
                                if !(-180.0..=180.0).contains(&w)
                                    || !(-180.0..=180.0).contains(&e)
                                    || !(-90.0..=90.0).contains(&s)
                                    || !(-90.0..=90.0).contains(&nn)
                                {
                                    errors.push(
                                        "Dönüşümden sonra koordinatlar derece aralığının dışında kalıyor. Kaynak koordinat sistemi yanlış seçilmiş.".into(),
                                    );
                                }
                            }
                        }
                        Err(e) => {
                            tx.batch_execute("ROLLBACK TO g").await?;
                            let E(m) = E::from(e);
                            errors.push(format!("Koordinat dönüşümü yapılamadı: {m}"));
                        }
                    }
                }
            }
        }
        out["geom"] = gj;
    }
    // key and sequence of an existing table
    if let Some(t) = &b.tgt {
        let pk = t.pk();
        let mut kj = json!({"cols": pk.iter().map(|c| c.name.clone()).collect::<Vec<_>>()});
        let mapped: Vec<&Out> = pk.iter().filter_map(|k| b.outs.iter().find(|o| o.name == k.name)).collect();
        if !pk.is_empty() && mapped.len() == pk.len() && soft && !blocked && t.can_select {
            // the cast is safe here: every cell passed pg_input_is_valid above
            let keys: Vec<String> = mapped.iter().map(|o| o.val.clone()).collect();
            let dup = format!("SELECT count(*) FROM (SELECT 1 FROM pg_temp.pgm_stage s GROUP BY {} HAVING count(*) > 1) d", keys.join(", "));
            let on: Vec<String> = pk.iter().zip(&keys).map(|(k, v)| format!("t.{} = {v}", qi(&k.name))).collect();
            let hit = format!("SELECT count(*) FROM pg_temp.pgm_stage s WHERE EXISTS (SELECT 1 FROM {} t WHERE {})", t.name(), on.join(" AND "));
            let (d, e): (i64, i64) = (tx.query_one(&dup, &[]).await?.get(0), tx.query_one(&hit, &[]).await?.get(0));
            kj["dup"] = d.into();
            kj["exist"] = e.into();
            if d > 0 {
                errors.push(format!("Dosyada aynı anahtar değeri birden çok satırda geçiyor ({d} değer)."));
            }
            if e > 0 && !plan.truncate {
                match plan.conflict.as_str() {
                    "skip" => warns.push(format!("{e} satırın anahtarı tabloda zaten var; bu satırlar atlanacak.")),
                    "update" => warns.push(format!("{e} satırın anahtarı tabloda zaten var; bu kayıtlar dosyadaki değerlerle güncellenecek.")),
                    _ => errors.push(format!("{e} satırın anahtarı tabloda zaten var. \"Var olan kayıt\" için atla ya da güncelle seç.")),
                }
            }
        }
        // every sequence that feeds a column of this table
        let mut seqs = vec![];
        for c in t.cols.iter().filter(|c| c.seq != 0 && c.int()) {
            if let Some((name, inc, start, last)) = seq_state(&tx, c.seq).await? {
                let from_file = b.outs.iter().any(|o| o.name == c.name);
                let max: Option<i64> =
                    if t.can_select { tx.query_one(&format!("SELECT max({})::int8 FROM {}", qi(&c.name), t.name()), &[]).await?.get(0) } else { None };
                let behind = inc > 0 && !plan.truncate && max.is_some_and(|m| m > last.unwrap_or(start - inc));
                if behind && !from_file && !plan.fix_seq {
                    errors.push(format!("{name} sırası geride: son verdiği değer {}, tablodaki en büyük {:?} {}. Yeni kayıtlar var olan anahtarlarla çakışır; \"Geride kalan sırayı düzelt\" seçili olmalı.", last.map_or("yok".into(), |l| l.to_string()), c.name, max.unwrap_or(0)));
                }
                seqs.push(json!({"col": c.name, "name": name, "last": last, "max": max, "behind": behind, "from_file": from_file}));
            }
        }
        kj["seqs"] = json!(seqs);
        kj["fill"] = b.fill().map(|c| c.name.clone()).into();
        out["key"] = kj;
        // rows that point to a parent that is not there
        if soft && !blocked && rows > 0 {
            let mut fj = vec![];
            for f in &t.fks {
                let vals: Option<Vec<&Out>> = f.cc.iter().map(|c| b.outs.iter().find(|o| o.name == *c)).collect();
                let Some(vals) = vals else { continue };
                let on: Vec<String> = f.pc.iter().zip(&vals).zip(&f.pcast).map(|((pc, o), ty)| format!("p.{} = ({})::{ty}", qi(pc), o.norm)).collect();
                let full: Vec<String> = vals.iter().map(|o| format!("{} IS NOT NULL", o.norm)).collect();
                let q = format!(
                    "SELECT count(*), (pg_catalog.array_agg(s.n ORDER BY s.n))[1:5] FROM pg_temp.pgm_stage s WHERE {} AND NOT EXISTS (SELECT 1 FROM {} p WHERE {})",
                    full.join(" AND "),
                    f.parent,
                    on.join(" AND ")
                );
                tx.batch_execute("SAVEPOINT f").await?;
                match tx.query_one(&q, &[]).await {
                    Ok(r) => {
                        let n: i64 = r.get(0);
                        if n > 0 {
                            let self_ref = f.parent == t.name();
                            fj.push(json!({"name": f.name, "cols": f.cc, "parent": f.parent, "missing": n, "rows": r.get::<_, Option<Vec<i64>>>(1).unwrap_or_default(), "self": self_ref}));
                            let m = format!("{n} satırın {} değeri {} tablosunda yok ({}).", f.cc.join(", "), f.parent, f.name);
                            if self_ref {
                                warns.push(format!("{m} Aynı dosyadaki başka bir satırı gösteriyorsa sorun olmaz."));
                            } else {
                                errors.push(m);
                            }
                        }
                    }
                    Err(_) => tx.batch_execute("ROLLBACK TO f").await?,
                }
            }
            out["fks"] = json!(fj);
        }
        if plan.truncate {
            warns.push(format!("{} tablosundaki bütün kayıtlar aktarımdan önce silinecek.", t.name()));
        }
    }
    if !soft {
        warns.push("Bu PostgreSQL sürümünde hücre tipleri önceden denetlenemiyor (16 ve üstü gerekir). Uymayan değer olursa aktarım hata verir ve hiçbir satır yazılmaz.".into());
    }
    tx.rollback().await?;
    out["errors"] = json!(errors);
    out["warns"] = json!(warns);
    out["table"] = b.table.clone().into();
    Ok(Json(out))
}

/// Pull a sequence up to the biggest value of its column, if it fell behind. Says what it did.
async fn sync_seq(tx: &Transaction<'_>, t: &Target, c: &TCol) -> R<Option<Value>> {
    let Some((name, inc, start, last)) = seq_state(tx, c.seq).await? else { return Ok(None) };
    if inc <= 0 {
        return Ok(None);
    }
    let max: Option<i64> = tx.query_one(&format!("SELECT max({})::int8 FROM {}", qi(&c.name), t.name()), &[]).await?.get(0);
    let Some(max) = max.filter(|m| *m > last.unwrap_or(start - inc)) else { return Ok(None) };
    tx.query_one("SELECT pg_catalog.setval($1::oid::regclass, $2::int8)", &[&c.seq, &max]).await?;
    Ok(Some(json!({"name": name, "col": c.name, "from": last, "to": max})))
}

/// Write the staged rows. One transaction: every row, or nothing.
pub async fn run(State(app): State<App>, h: HeaderMap, Json(plan): Json<Plan>) -> R<Json<Value>> {
    let (tok, _) = who(&app, &h)?;
    let mut j = job(&plan.id, &tok).await?;
    let (ctx, rows) = (j.ctx.clone(), j.rows);
    if rows == 0 {
        return Err("Dosyada aktarılacak satır yok.".into());
    }
    let tx = begin_tx(&mut j, &plan).await?;
    let b = Built::new(&plan, &ctx, &tx).await?;
    if plan.srid.is_some_and(|n| n != b.to) {
        return Err("Tablodaki kayıtlar kontrolden sonra değişti; şekiller söylenenden başka bir koordinat sistemiyle yazılırdı. Yeniden kontrol et.".into());
    }
    let p = ctx.gis.clone().unwrap_or_default();
    let miss = b.missing();
    if !miss.is_empty() {
        return Err(format!("Zorunlu kolonlar eşlenmedi ve varsayılan değerleri yok: {}", miss.join(", ")).into());
    }
    let mut seqs = vec![];
    // geometry type of a new table is read from the data before the write path is switched
    let gtype = match (&b.tgt, &b.gcol) {
        (None, Some(_)) => {
            let (by, zm) = kinds(&tx, &b, &p).await?;
            Some(geom_type(&by, &zm)?)
        }
        _ => None,
    };
    // From here on with the role's own search_path (pg_catalog first), so triggers and defaults
    // of the target find what they name. Everything written here carries its schema.
    let path = if ctx.path.trim().is_empty() { "pg_catalog, pg_temp".to_string() } else { format!("pg_catalog, {}, pg_temp", ctx.path) };
    tx.query_one("SELECT pg_catalog.set_config('search_path', $1::text, true)", &[&path]).await?;
    match &b.tgt {
        None => {
            let mut defs = vec![];
            if !plan.idcol.is_empty() {
                defs.push(format!("{} bigint GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY", ident(&plan.idcol, "Anahtar kolonu")?));
            }
            for (o, c) in b.outs.iter().zip(&plan.cols) {
                let ty = TYPES.iter().find(|t| t.0 == c.ty).ok_or("Kolon tipi tanınmadı")?.1;
                defs.push(format!("{} {ty}", qi(&o.name)));
            }
            if let (Some(g), Some(t)) = (&b.gcol, &gtype) {
                defs.push(format!("{} {p}.geometry({t}, {})", qi(g), b.to));
            }
            if defs.is_empty() {
                return Err("Aktarılacak kolon seçilmedi.".into());
            }
            tx.batch_execute(&format!("CREATE TABLE {} ({})", b.table, defs.join(", "))).await?;
            if !plan.comment.trim().is_empty() {
                let c: String = plan.comment.chars().filter(|c| *c != '\0').take(500).collect();
                tx.batch_execute(&format!("COMMENT ON TABLE {} IS {}", b.table, lit(&c))).await?;
            }
        }
        Some(t) => {
            if plan.truncate {
                tx.batch_execute(&format!("TRUNCATE TABLE {}", b.table)).await?;
            }
            if b.fill().is_some() {
                // two imports at once must not hand out the same numbers
                tx.batch_execute(&format!("LOCK TABLE {} IN SHARE ROW EXCLUSIVE MODE", b.table)).await?;
            }
            if plan.fix_seq {
                for c in t.cols.iter().filter(|c| c.seq != 0 && c.int() && !b.outs.iter().any(|o| o.name == c.name)) {
                    seqs.extend(sync_seq(&tx, t, c).await?);
                }
            }
        }
    }
    let r = tx.query_one(&b.insert(&p)?, &b.params()).await.map_err(|e| {
        let izin = e.code() == Some(&tokio_postgres::error::SqlState::INSUFFICIENT_PRIVILEGE);
        let E(m) = E::from(e);
        E(if izin { format!("{m} — Tablonun tetikleyicisi başka bir tabloya yazıyor olabilir; o tabloya da yetki gerekir.") } else { m })
    })?;
    let (fresh, updated): (i64, i64) = (r.get(0), r.get(1));
    match &b.tgt {
        None => {
            if let (Some(g), Some(gm)) = (&b.gcol, &plan.geom) {
                if gm.index {
                    tx.batch_execute(&format!("CREATE INDEX ON {} USING gist ({})", b.table, qi(g))).await?;
                }
            }
        }
        Some(t) => {
            // key values came from the file: the sequence must not hand them out again
            for c in t.cols.iter().filter(|c| c.seq != 0 && c.int() && b.outs.iter().any(|o| o.name == c.name)) {
                seqs.extend(sync_seq(&tx, t, c).await?);
            }
        }
    }
    let oid: u32 = tx.query_one(&format!("SELECT {}::pg_catalog.regclass::pg_catalog.oid", lit(&b.table)), &[]).await?.get(0);
    tx.commit().await?;
    let (table, made) = (b.table.clone(), b.tgt.is_none());
    drop(b);
    // fresh statistics, so row counts and the planner are right at once; not worth failing for
    let _ = j.cl.batch_execute(&format!("ANALYZE {table}")).await;
    drop(j);
    forget();
    Ok(Json(
        json!({"table": table, "oid": oid, "created": made, "rows": rows, "inserted": fresh, "updated": updated, "skipped": rows - fresh - updated, "seqs": seqs}),
    ))
}

#[derive(Deserialize)]
pub struct Srs {
    /// search text: a number or part of a name
    #[serde(default)]
    q: String,
    /// text of a .prj file to recognise
    #[serde(default)]
    prj: String,
    /// sample points of the file, in its own coordinates
    #[serde(default)]
    pts: Vec<[f64; 2]>,
    /// offer the usual systems of Turkey with where the first point would land
    #[serde(default)]
    guess: bool,
}
/// Coordinate systems: search by code or name, recognise a .prj, or list likely ones for bare numbers.
pub async fn srs(State(app): State<App>, h: HeaderMap, Json(q): Json<Srs>) -> R<Json<Value>> {
    let mut cl = open(&who(&app, &h)?.1).await?;
    let tx = ro(&mut cl).await?;
    let p = ext(&tx, "postgis").await?.ok_or("Bu veritabanında PostGIS kurulu değil.")?;
    let name = "pg_catalog.substring(srtext, '^\\s*[A-Za-z_]+\\s*\\[\\s*\"([^\"]*)\"')";
    let pts: Vec<[f64; 2]> = q.pts.iter().filter(|p| p[0].is_finite() && p[1].is_finite()).take(3).copied().collect();
    // where a point lands with one system, in degrees; None if it can not be moved
    async fn land(tx: &Transaction<'_>, p: &str, pt: [f64; 2], srid: i32, prj: Option<&str>) -> R<Option<[f64; 2]>> {
        tx.batch_execute("SAVEPOINT l").await?;
        let r = match prj {
            Some(w) => {
                tx.query_one(&format!("SELECT {p}.ST_X(g), {p}.ST_Y(g) FROM (SELECT {p}.ST_Transform({p}.ST_MakePoint($1::float8, $2::float8), $3::text, 4326) AS g) x"), &[&pt[0], &pt[1], &w])
                    .await
            }
            None => {
                tx.query_one(
                    &format!("SELECT {p}.ST_X(g), {p}.ST_Y(g) FROM (SELECT {p}.ST_Transform({p}.ST_SetSRID({p}.ST_MakePoint($1::float8, $2::float8), $3::int4), 4326) AS g) x"),
                    &[&pt[0], &pt[1], &srid],
                )
                .await
            }
        };
        match r {
            Ok(r) => Ok(match (r.get::<_, Option<f64>>(0), r.get::<_, Option<f64>>(1)) {
                (Some(x), Some(y)) if x.is_finite() && y.is_finite() => Some([x, y]),
                _ => None,
            }),
            Err(_) => {
                tx.batch_execute("ROLLBACK TO l").await?;
                Ok(None)
            }
        }
    }
    if !q.prj.trim().is_empty() {
        let w = q.prj.trim();
        let k = tx
            .query_one(
                "SELECT (pg_catalog.substring(w, '(?i)AUTHORITY\\s*\\[\\s*\"EPSG\"\\s*,\\s*\"?([0-9]{1,9})\"?\\s*\\]\\s*\\]\\s*$'))::int4,
                   pg_catalog.upper(pg_catalog.substring(w, '^\\s*([A-Za-z]+)')), pg_catalog.substring(w, '^\\s*[A-Za-z_]+\\s*\\[\\s*\"([^\"]*)\"'),
                   (pg_catalog.substring(w, '(?i)\"central_meridian\"\\s*,\\s*([-+0-9.eE]+)'))::float8,
                   (pg_catalog.substring(w, '(?i)\"false_easting\"\\s*,\\s*([-+0-9.eE]+)'))::float8,
                   (pg_catalog.substring(w, '(?i)\"scale_factor\"\\s*,\\s*([-+0-9.eE]+)'))::float8,
                   (pg_catalog.substring(w, '(?i)SPHEROID\\s*\\[\\s*\"[^\"]*\"\\s*,\\s*([0-9.]+)'))::float8
                 FROM (SELECT $1::text AS w) x",
                &[&w],
            )
            .await?;
        let (auth, kind, pname): (Option<i32>, Option<String>, Option<String>) = (k.get(0), k.get(1), k.get(2));
        let geo = matches!(kind.as_deref(), Some("GEOGCS" | "GEOGCRS" | "GEODCRS"));
        let mut out = json!({"name": pname, "geo": geo});
        // is the text usable as it is? PROJ 6+ reads it; older ones need a code
        let probe = pts.first().copied().unwrap_or(if geo { [33.0, 39.0] } else { [500000.0, 4400000.0] });
        let via = land(&tx, &p, probe, 0, Some(w)).await?;
        out["usable"] = via.is_some().into();
        out["land"] = json!(via);
        let mut found: Option<i32> = None;
        if let Some(a) = auth {
            if tx.query_opt(&format!("SELECT 1 FROM {p}.spatial_ref_sys WHERE srid = $1::int4"), &[&a]).await?.is_some() {
                found = Some(a);
            }
        }
        if found.is_none() {
            // same projection numbers first, then the same result on the sample points
            let head = if geo { "GEOGCS" } else { "PROJCS" };
            let cand = if geo {
                format!(
                    "SELECT srid, {name} FROM {p}.spatial_ref_sys WHERE srtext LIKE '{head}%' AND auth_name = 'EPSG'
                       AND pg_catalog.abs((pg_catalog.substring(srtext, 'SPHEROID\\[\"[^\"]*\",([0-9.]+)'))::float8 - $1::float8) < 0.01 ORDER BY srid LIMIT 400"
                )
            } else {
                format!(
                    "SELECT srid, {name} FROM {p}.spatial_ref_sys WHERE srtext LIKE '{head}%' AND auth_name = 'EPSG'
                       AND pg_catalog.abs((pg_catalog.substring(srtext, '(?i)\"central_meridian\",([-+0-9.eE]+)'))::float8 - $1::float8) < 1e-9
                       AND pg_catalog.abs((pg_catalog.substring(srtext, '(?i)\"false_easting\",([-+0-9.eE]+)'))::float8 - $2::float8) < 1e-6
                       AND pg_catalog.abs((pg_catalog.substring(srtext, '(?i)\"scale_factor\",([-+0-9.eE]+)'))::float8 - $3::float8) < 1e-12 ORDER BY srid LIMIT 60"
                )
            };
            let (cm, fe, sf, sph): (Option<f64>, Option<f64>, Option<f64>, Option<f64>) = (k.get(3), k.get(4), k.get(5), k.get(6));
            let rows = if geo {
                match sph {
                    Some(a) => tx.query(&cand, &[&a]).await?,
                    None => vec![],
                }
            } else {
                match (cm, fe, sf) {
                    (Some(a), Some(b), Some(c)) => tx.query(&cand, &[&a, &b, &c]).await?,
                    _ => vec![],
                }
            };
            let flat = |s: &str| s.to_lowercase().chars().filter(|c| c.is_alphanumeric()).collect::<String>();
            let want = flat(pname.as_deref().unwrap_or(""));
            let mut best: Option<(usize, i32)> = None;
            if let Some(target) = via {
                for r in rows.iter().take(if geo { 40 } else { 60 }) {
                    let (srid, nm): (i32, Option<String>) = (r.get(0), r.get(1));
                    let mut same = true;
                    for (i, pt) in std::iter::once(&probe).chain(pts.iter().skip(1)).enumerate() {
                        let a = if i == 0 { Some(target) } else { land(&tx, &p, *pt, 0, Some(w)).await? };
                        let b = land(&tx, &p, *pt, srid, None).await?;
                        same &= matches!((a, b), (Some(a), Some(b)) if (a[0] - b[0]).abs() < 1e-9 && (a[1] - b[1]).abs() < 1e-9);
                        if !same {
                            break;
                        }
                    }
                    if same {
                        // of equal systems take the one whose name is closest to the file's
                        let n = flat(nm.as_deref().unwrap_or(""));
                        let score = n.chars().zip(want.chars()).take_while(|(a, b)| a == b).count() + usize::from(srid == 4326) * 2;
                        if best.is_none_or(|(s, _)| score > s) {
                            best = Some((score, srid));
                        }
                    }
                }
            }
            found = best.map(|b| b.1);
        }
        if let Some(s) = found {
            let nm: Option<String> =
                tx.query_opt(&format!("SELECT {name} FROM {p}.spatial_ref_sys WHERE srid = $1::int4"), &[&s]).await?.and_then(|r| r.get(0));
            out["srid"] = s.into();
            out["epsg"] = nm.into();
            if via.is_none() {
                out["land"] = json!(land(&tx, &p, probe, s, None).await?);
            }
        }
        return Ok(Json(out));
    }
    let list = if q.guess {
        // the systems data in Turkey usually comes in; names as this server knows them
        tx.query(
            &format!(
                "SELECT srid, {name}, srtext LIKE 'GEOGCS%' FROM {p}.spatial_ref_sys WHERE auth_name = 'EPSG'
                   AND srtext ~ '^(PROJCS|GEOGCS)\\[\"(TUREF / TM[0-9]+|ED50 / TM[0-9]+|WGS 84 / UTM zone 3[5-8]N|ED50 / UTM zone 3[5-8]N|WGS 84 / Pseudo-Mercator|WGS 84|ED50|TUREF|ITRF96)\"'
                 ORDER BY srtext LIKE 'GEOGCS%' DESC, srid"
            ),
            &[],
        )
        .await?
    } else {
        let t = q.q.trim();
        if t.is_empty() {
            return Ok(Json(json!({"list": []})));
        }
        match t.trim_start_matches("EPSG:").trim_start_matches("epsg:").parse::<i32>() {
            Ok(n) => tx.query(&format!("SELECT srid, {name}, srtext LIKE 'GEOGCS%' FROM {p}.spatial_ref_sys WHERE srid = $1::int4"), &[&n]).await?,
            Err(_) => {
                tx.query(
                    &format!("SELECT srid, {name}, srtext LIKE 'GEOGCS%' FROM {p}.spatial_ref_sys WHERE pg_catalog.strpos(pg_catalog.lower({name}), pg_catalog.lower($1::text)) > 0 ORDER BY srid LIMIT 40"),
                    &[&t],
                )
                .await?
            }
        }
    };
    let mut out = vec![];
    for r in &list {
        let (srid, nm, geo): (i32, Option<String>, bool) = (r.get(0), r.get(1), r.get(2));
        let mut v = json!({"srid": srid, "name": nm, "geo": geo});
        if let Some(pt) = pts.first() {
            // degrees can not be metres and the other way round: do not offer those
            let deg = pt[0].abs() <= 180.0 && pt[1].abs() <= 90.0;
            if q.guess && deg != geo {
                continue;
            }
            match land(&tx, &p, *pt, srid, None).await? {
                Some(l) => v["land"] = json!(l),
                None if q.guess => continue,
                None => {}
            }
        }
        out.push(v);
    }
    Ok(Json(json!({"list": out})))
}

#[derive(Deserialize)]
pub struct Id {
    id: String,
}
pub async fn cancel(State(app): State<App>, h: HeaderMap, Json(b): Json<Id>) -> R<Json<Value>> {
    let (tok, _) = who(&app, &h)?;
    let mut cur = JOB.lock().unwrap();
    if let Some(j) = cur.as_ref() {
        // a running step holds the lock: then the id can not be read, and the job stays
        if j.try_lock().is_ok_and(|g| g.id == b.id && g.tok == tok) {
            *cur = None;
        }
    }
    Ok(Json(json!({})))
}
