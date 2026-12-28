//! Who may do what. The review screens log in as a user that can only read. Veri aktarımı logs in as another
//! one, which may write only to the tables given to it one by one. A user can not give itself rights, so an
//! admin's login is asked for at exactly two moments: setup, and giving the right on a table. It opens one
//! connection of its own, runs the fixed commands below and is dropped: it reaches no pool, token, file or log.
use crate::{dial, imp, key, lit, qi, sor::sor, who, yazan, App, Conn, Gizli, R};
use axum::{extract::State, http::HeaderMap, Json};
use serde::Deserialize;
use serde_json::{json, Value};
use tokio_postgres::{Client, Transaction};

pub const OKUYAN: &str = "dbmanager_user";
pub const YAZAN: &str = "dbmanager_aktarim";

/// Roles this login is, or can become, that can do more than read and write the tables given to them.
async fn guclu(cl: &Client) -> R<Vec<String>> {
    let q = "SELECT rolname::text FROM pg_catalog.pg_roles
             WHERE (rolsuper OR rolcreaterole OR rolcreatedb OR rolreplication OR rolbypassrls OR rolname::text = ANY (ARRAY[
                 'pg_write_all_data', 'pg_read_server_files', 'pg_write_server_files', 'pg_execute_server_program',
                 'pg_signal_backend', 'pg_create_subscription', 'pg_maintain']))
               AND pg_catalog.pg_has_role(oid, 'MEMBER') ORDER BY rolname <> current_user, 1";
    Ok(cl.query(q, &[]).await?.iter().map(|r| r.get(0)).collect())
}
/// The review screens open only for a login that can not write, so a stolen password changes nothing.
pub async fn yalniz_okur(cl: &Client, user: &str) -> R<()> {
    let son = format!("İnceleme ekranları yalnız okuyan bir kullanıcıyla açılır ({OKUYAN}). Yoksa aşağıdaki \"İlk kurulum\" ile oluştur.");
    if !guclu(cl).await?.is_empty() {
        return Err(format!("{user} yönetici yetkisi taşıyor; bu parola günlük kullanımda uygulamaya girilmemeli. {son}").into());
    }
    // what everybody (PUBLIC) may do is not this user's doing
    let q = "SELECT count(*) FROM pg_catalog.pg_class c JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
             WHERE c.relkind IN ('r', 'p') AND n.nspname !~ '^pg_' AND n.nspname <> 'information_schema'
               AND pg_catalog.has_table_privilege(c.oid, 'INSERT, UPDATE, DELETE, TRUNCATE')
               AND NOT pg_catalog.has_table_privilege('public', c.oid, 'INSERT, UPDATE, DELETE, TRUNCATE')";
    match cl.query_one(q, &[]).await?.get::<_, i64>(0) {
        0 => Ok(()),
        n => Err(format!("{user} {n} tabloya yazabiliyor. {son}").into()),
    }
}

#[derive(Deserialize)]
pub struct Yonetici {
    /// the user was told that this server has no TLS and wants to go on once
    #[serde(default)]
    tlssiz: bool,
    #[serde(default)]
    kabul: String,
}
impl Yonetici {
    /// Asks for the login in a window of the program's own. None = the user changed their mind.
    async fn ac(self, ne: &str, yer: Conn) -> R<Option<(Client, Gizli)>> {
        let metin = format!("{ne}\n{} · {}:{}\n\nBu giriş yalnız bu işlem için kullanılır ve saklanmaz.", yer.db, yer.host, yer.port);
        let Some((user, password)) = sor("Yönetici girişi", metin, true).await? else { return Ok(None) };
        let c = Conn { user, password: password.clone(), kabul: self.kabul, tls_sart: !self.tlssiz, ..yer };
        Ok(Some((dial(&c, key(&c)).await?.take(), password)))
    }
}
async fn islem(cl: &mut Client) -> R<Transaction<'_>> {
    let tx = cl.transaction().await?;
    // nothing planted by another user can be picked up by an admin's session
    tx.batch_execute("SET LOCAL search_path = pg_catalog, pg_temp; SET LOCAL lock_timeout = '5s'; SET LOCAL statement_timeout = '60s'; SET LOCAL standard_conforming_strings = on").await?;
    Ok(tx)
}

#[derive(Deserialize)]
pub struct Kur {
    host: String,
    port: u16,
    db: String,
    ssl: String,
    yonetici: Yonetici,
    /// new passwords; empty = the user is there already and keeps the one it has
    okuyan: String,
    yazan: String,
}
/// Makes the two users, or sets their passwords, and gives them what they need in this database.
pub async fn kur(Json(k): Json<Kur>) -> R<Json<Value>> {
    for p in [&k.okuyan, &k.yazan] {
        if !p.is_empty() && (p.chars().count() < 12 || p.chars().any(char::is_control)) {
            return Err("Yeni parolalar en az 12 karakter olmalı.".into());
        }
    }
    if !k.okuyan.is_empty() && k.okuyan == k.yazan {
        return Err("İki kullanıcının parolası birbirinden farklı olmalı.".into());
    }
    let yer =
        Conn { host: k.host, port: k.port, db: k.db.clone(), ssl: k.ssl, user: String::new(), password: Gizli::new(""), kabul: String::new(), tls_sart: true };
    let Some((mut cl, yonetici)) = k.yonetici.ac("İlk kurulum: iki kısıtlı kullanıcı oluşturulacak.", yer).await? else {
        return Ok(Json(json!({"vazgecti": true})));
    };
    if [&k.okuyan, &k.yazan].contains(&&yonetici.ac()) {
        return Err("Yeni parolalar yönetici parolasından farklı olmalı.".into());
    }
    let pg: i32 = cl.query_one("SELECT current_setting('server_version_num')::int4", &[]).await?.get(0);
    let tx = islem(&mut cl).await?;
    let (mut yap, mut soz, mut uyari) = (vec![], vec![], vec![]);
    for (ad, parola) in [(OKUYAN, &k.okuyan), (YAZAN, &k.yazan)] {
        let q = "SELECT rolsuper OR rolcreaterole OR rolcreatedb OR rolreplication OR rolbypassrls FROM pg_roles WHERE rolname = $1::text";
        let var = tx.query_opt(q, &[&ad]).await?.map(|r| r.get::<_, bool>(0));
        // the password itself never travels: the server gets the salted SCRAM form it would store anyway
        let ozet = lit(&postgres_protocol::password::scram_sha_256(parola.as_bytes()));
        match var {
            Some(true) => {
                return Err(format!("{ad} adında yönetici yetkili bir kullanıcı zaten var. Ona dokunulmadı; yetkisini kaldır ya da adını değiştir.").into())
            }
            None if parola.is_empty() => return Err(format!("{ad} henüz yok; ona bir parola ver.").into()),
            None => {
                yap.push(format!("CREATE ROLE {ad} LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS PASSWORD {ozet}"));
                soz.push(format!("{ad} oluşturuldu"));
            }
            Some(false) if !parola.is_empty() => {
                yap.push(format!("ALTER ROLE {ad} LOGIN PASSWORD {ozet}"));
                soz.push(format!("{ad} zaten vardı, parolası yenilendi"));
            }
            Some(false) => soz.push(format!("{ad} zaten vardı, parolası değişmedi")),
        }
    }
    let db = qi(&k.db);
    yap.push(format!("ALTER ROLE {OKUYAN} SET default_transaction_read_only = on"));
    yap.push(format!("GRANT CONNECT ON DATABASE {db} TO {OKUYAN}, {YAZAN}"));
    yap.push(format!("GRANT TEMPORARY ON DATABASE {db} TO {YAZAN}")); // the file is staged in a temporary table
    if pg >= 140_000 {
        yap.push(format!("GRANT pg_read_all_data TO {OKUYAN}"));
        soz.push(format!("{OKUYAN} bu sunucudaki tabloları okuyabilir, hiçbirine yazamaz"));
    } else {
        let q = "SELECT nspname::text FROM pg_namespace WHERE nspname !~ '^pg_' AND nspname <> 'information_schema' ORDER BY 1";
        for r in tx.query(q, &[]).await? {
            let s = qi(r.get(0));
            yap.push(format!("GRANT USAGE ON SCHEMA {s} TO {OKUYAN}"));
            yap.push(format!("GRANT SELECT ON ALL TABLES IN SCHEMA {s} TO {OKUYAN}"));
            yap.push(format!("GRANT SELECT ON ALL SEQUENCES IN SCHEMA {s} TO {OKUYAN}"));
        }
        // tables and schemas made later by those who make them today
        let q = "SELECT DISTINCT pg_get_userbyid(o)::text FROM (SELECT relowner o, relnamespace n FROM pg_class WHERE relkind IN ('r', 'p', 'v', 'm')
                 UNION SELECT nspowner, oid FROM pg_namespace) x JOIN pg_namespace s ON s.oid = n WHERE nspname !~ '^pg_' AND nspname <> 'information_schema' ORDER BY 1";
        for r in tx.query(q, &[]).await? {
            let o = qi(r.get(0));
            yap.push(format!("ALTER DEFAULT PRIVILEGES FOR ROLE {o} GRANT SELECT ON TABLES TO {OKUYAN}"));
            yap.push(format!("ALTER DEFAULT PRIVILEGES FOR ROLE {o} GRANT USAGE ON SCHEMAS TO {OKUYAN}"));
        }
        soz.push(format!("{OKUYAN} {} veritabanındaki tabloları okuyabilir, hiçbirine yazamaz. Başka bir veritabanı için kurulumu orada da çalıştır", k.db));
    }
    soz.push(format!("{YAZAN} henüz hiçbir tabloya yazamaz; yetki tablo tablo Veri aktarımı ekranında verilir"));
    for y in &yap {
        tx.batch_execute(y).await?;
    }
    let acik = "SELECT string_agg(nspname, ', ') FROM pg_namespace WHERE nspname !~ '^pg_' AND has_schema_privilege('public', oid, 'CREATE')";
    if let Some(s) = tx.query_one(acik, &[]).await?.get::<_, Option<String>>(0) {
        uyari.push(format!("Bu veritabanında her kullanıcı şu şemalarda nesne oluşturabiliyor: {s}. PostgreSQL bunu önermez (CVE-2018-1058); uygulamalarınız kullanmıyorsa kapatılmalı."));
    }
    tx.commit().await?;
    Ok(Json(json!({"yapilan": soz, "uyari": uyari})))
}

#[derive(Deserialize)]
pub struct Gir {
    password: Gizli,
}
/// The login of Veri aktarımı, kept beside the reading one until logout.
pub async fn gir(State(app): State<App>, h: HeaderMap, Json(g): Json<Gir>) -> R<Json<Value>> {
    let (t, c) = who(&app, &h)?;
    let y = Conn { user: YAZAN.into(), password: g.password, ..c };
    let cl = dial(&y, key(&y)).await?;
    if !guclu(&cl).await?.is_empty() {
        return Err(format!("{YAZAN} yönetici yetkisi taşıyor. Veri aktarımı yalnız kısıtlı bir kullanıcıyla çalışır.").into());
    }
    if let Some(o) = app.lock().unwrap().get_mut(&t) {
        o.yaz = Some(y);
    }
    Ok(Json(json!({})))
}

#[derive(Deserialize)]
pub struct Ver {
    yonetici: Yonetici,
    /// an existing table, or 0 and the schema a new table goes to
    #[serde(default)]
    table: u32,
    #[serde(default)]
    schema: String,
    #[serde(default)]
    update: bool,
    #[serde(default)]
    truncate: bool,
    /// take back what was given for other tables before
    #[serde(default)]
    geri: bool,
}
/// Gives the import user what one import needs, and nothing else.
pub async fn ver(State(app): State<App>, h: HeaderMap, Json(v): Json<Ver>) -> R<Json<Value>> {
    let (_, c) = yazan(&app, &h)?;
    let ne = if v.table != 0 { "Seçilen tabloya yazma yetkisi verilecek." } else { "Seçilen şemada yeni tablo oluşturma yetkisi verilecek." };
    let Some((mut cl, _)) = v.yonetici.ac(ne, c).await? else { return Ok(Json(json!({"vazgecti": true}))) };
    let tx = islem(&mut cl).await?;
    let mut yap = vec![];
    if v.geri {
        let q = "SELECT DISTINCT format('REVOKE ALL ON %s %I.%I FROM ', CASE relkind WHEN 'S' THEN 'SEQUENCE' ELSE 'TABLE' END, nspname, relname)
                 FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace JOIN pg_roles r ON r.rolname = $1::text AND r.oid <> c.relowner
                 WHERE EXISTS (SELECT FROM aclexplode(c.relacl) a WHERE a.grantee = r.oid)
                    OR EXISTS (SELECT FROM pg_attribute t, aclexplode(t.attacl) a WHERE t.attrelid = c.oid AND a.grantee = r.oid)
                 UNION ALL SELECT DISTINCT format('REVOKE ALL ON SCHEMA %I FROM ', nspname) FROM pg_namespace n JOIN pg_roles r ON r.rolname = $1::text,
                 aclexplode(n.nspacl) a WHERE a.grantee = r.oid ORDER BY 1";
        yap.extend(tx.query(q, &[&YAZAN]).await?.iter().map(|r| r.get::<_, String>(0) + YAZAN));
    }
    if v.table != 0 {
        yap.extend(imp::haklar(&tx, v.table, v.update, v.truncate).await?);
    } else {
        let q = "SELECT pg_get_userbyid(nspowner)::text FROM pg_namespace WHERE nspname = $1::text AND nspname !~ '^pg_' AND nspname <> 'information_schema'";
        let sahip = qi(tx.query_opt(q, &[&v.schema]).await?.ok_or("Şema bulunamadı")?.get(0));
        let s = qi(&v.schema);
        yap.push(format!("GRANT USAGE, CREATE ON SCHEMA {s} TO {YAZAN}"));
        // the new table will belong to the import user; the schema's owner and the review screens must reach it
        yap.push(format!("ALTER DEFAULT PRIVILEGES FOR ROLE {YAZAN} IN SCHEMA {s} GRANT ALL ON TABLES TO {sahip}"));
        yap.push(format!("ALTER DEFAULT PRIVILEGES FOR ROLE {YAZAN} IN SCHEMA {s} GRANT ALL ON SEQUENCES TO {sahip}"));
        yap.push(format!("ALTER DEFAULT PRIVILEGES FOR ROLE {YAZAN} IN SCHEMA {s} GRANT SELECT ON TABLES TO {OKUYAN}"));
    }
    for y in &yap {
        tx.batch_execute(y).await?;
    }
    tx.commit().await?;
    Ok(Json(json!({"yapilan": yap})))
}
