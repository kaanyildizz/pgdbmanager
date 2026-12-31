//! Read-only login validation and initial setup.
use crate::{dial, key, lit, qi, sor::sor, Conn, Gizli, R};
use axum::Json;
use serde::Deserialize;
use serde_json::{json, Value};
use tokio_postgres::{Client, GenericClient, Transaction};

pub const OKUYAN: &str = "dbmanager_user";

/// Roles this login is, or can become, that can do more than read and write the tables given to them.
async fn guclu(cl: &Client) -> R<Vec<String>> {
    let q = "SELECT rolname::text FROM pg_catalog.pg_roles
             WHERE (rolsuper OR rolcreaterole OR rolcreatedb OR rolreplication OR rolbypassrls OR rolname::text = ANY (ARRAY[
                 'pg_write_all_data', 'pg_read_server_files', 'pg_write_server_files', 'pg_execute_server_program',
                 'pg_signal_backend', 'pg_create_subscription', 'pg_maintain']))
               AND pg_catalog.pg_has_role(oid, 'MEMBER') ORDER BY rolname <> current_user, 1";
    Ok(cl.query(q, &[]).await?.iter().map(|r| r.get(0)).collect())
}
/// Whoever reads pg_authid has the password hashes of everybody. pg_read_all_data allows it, too, and a role that
/// this one can only switch to is as good as its own. "" = the login itself.
async fn ozet_okur(cl: &impl GenericClient, rol: &str) -> R<bool> {
    let q = "SELECT EXISTS (SELECT FROM pg_catalog.pg_roles r WHERE pg_catalog.pg_has_role(coalesce(nullif($1::text, ''), current_user::text)::name, r.oid, 'MEMBER')
               AND (pg_catalog.has_column_privilege(r.oid, 'pg_catalog.pg_authid', 'rolpassword', 'SELECT')
                    OR pg_catalog.has_column_privilege(r.oid, 'pg_catalog.pg_shadow', 'passwd', 'SELECT')))";
    Ok(cl.query_one(q, &[&rol]).await?.get(0))
}
/// The review screens open only for a login that can not write, so a stolen password changes nothing.
pub async fn yalniz_okur(cl: &Client, user: &str) -> R<()> {
    let son = format!("İnceleme ekranları yalnız okuyan bir kullanıcıyla açılır ({OKUYAN}). Yoksa aşağıdaki \"İlk kurulum\" ile oluştur.");
    if !guclu(cl).await?.is_empty() {
        return Err(format!("{user} yönetici yetkisi taşıyor; bu parola günlük kullanımda uygulamaya girilmemeli. {son}").into());
    }
    if ozet_okur(cl, "").await? {
        let ne = if user == OKUYAN {
            "Aşağıdaki \"İlk kurulum\"u yeniden çalıştır: bu yetki geri alınır, boş bırakılan parolalar değişmez."
        } else {
            &son
        };
        return Err(format!("{user} bütün kullanıcıların parola özetlerini okuyabiliyor (pg_read_all_data). {ne}").into());
    }
    // what everybody (PUBLIC) may do is not this user's doing
    let q = "SELECT count(*) FROM pg_catalog.pg_class c JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
             WHERE c.relkind IN ('r', 'p', 'v', 'f') AND n.nspname !~ '^pg_' AND n.nspname <> 'information_schema'
               AND (EXISTS (SELECT FROM unnest(ARRAY['INSERT', 'UPDATE', 'DELETE', 'TRUNCATE']) p
                            WHERE pg_catalog.has_table_privilege(c.oid, p) AND NOT pg_catalog.has_table_privilege('public', c.oid, p))
                    OR EXISTS (SELECT FROM pg_catalog.pg_attribute a, unnest(ARRAY['INSERT', 'UPDATE']) p WHERE a.attrelid = c.oid AND a.attacl IS NOT NULL
                            AND pg_catalog.has_column_privilege(c.oid, a.attnum, p) AND NOT pg_catalog.has_column_privilege('public', c.oid, a.attnum, p)))";
    match cl.query_one(q, &[]).await?.get::<_, i64>(0) {
        0 => (),
        n => return Err(format!("{user} {n} tabloya yazabiliyor. {son}").into()),
    }
    let q = "SELECT string_agg(nspname, ', ' ORDER BY nspname) FROM pg_catalog.pg_namespace WHERE nspname !~ '^pg_'
               AND pg_catalog.has_schema_privilege(oid, 'CREATE') AND NOT pg_catalog.has_schema_privilege('public', oid, 'CREATE')";
    match cl.query_one(q, &[]).await?.get::<_, Option<String>>(0) {
        None => Ok(()),
        Some(s) => Err(format!("{user} şu şemalarda tablo ve fonksiyon oluşturabiliyor: {s}. {son}").into()),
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
    async fn ac(self, ne: &str, yer: Conn) -> R<Option<(Client, Conn)>> {
        let metin = format!("{ne}\n{} · {}:{}\n\nBu giriş yalnız bu işlem için kullanılır ve saklanmaz.", yer.db, yer.host, yer.port);
        let Some((user, password)) = sor("Yönetici girişi", metin, true).await? else { return Ok(None) };
        let c = Conn { user, password, kabul: self.kabul, tls_sart: !self.tlssiz, ..yer };
        Ok(Some((dial(&c, key(&c)).await?.take(), c)))
    }
}
async fn islem(cl: &mut Client) -> R<Transaction<'_>> {
    let tx = cl.transaction().await?;
    // nothing planted by another user can be picked up by an admin's session
    tx.batch_execute("SET LOCAL search_path = pg_catalog, pg_temp; SET LOCAL lock_timeout = '5s'; SET LOCAL statement_timeout = '60s'; SET LOCAL standard_conforming_strings = on").await?;
    Ok(tx)
}

/// One command that may fail without undoing the others: the admin of a managed server does not own everything.
async fn dene(tx: &Transaction<'_>, sql: &str) -> R<bool> {
    tx.batch_execute("SAVEPOINT bir").await?;
    let oldu = tx.batch_execute(sql).await.is_ok();
    tx.batch_execute(if oldu { "RELEASE SAVEPOINT bir" } else { "ROLLBACK TO SAVEPOINT bir" }).await?;
    Ok(oldu)
}
/// Reading in one database: every schema and table of today, and what their owners make later. Not through
/// pg_read_all_data: that role also reads the password hashes in pg_authid.
/// Gives back what could not be given, in words, and whether the reading user can now read all of it.
async fn oku_ver(tx: &Transaction<'_>, db: &str) -> R<(Vec<String>, bool)> {
    let d = qi(db);
    dene(tx, &format!("GRANT CONNECT ON DATABASE {d} TO {OKUYAN}")).await?;
    // only what this admin may give: asking for one table more would refuse them all
    let q = "SELECT nspname::text, string_agg(format('%I.%I', nspname, relname), ', ') FILTER (WHERE relkind <> 'S'), string_agg(format('%I.%I', nspname, relname), ', ') FILTER (WHERE relkind = 'S')
             FROM pg_namespace n LEFT JOIN pg_class c ON relnamespace = n.oid AND relkind IN ('r', 'p', 'v', 'm', 'f', 'S')
               AND (pg_has_role(relowner, 'USAGE') OR CASE relkind WHEN 'S' THEN has_sequence_privilege(c.oid, 'SELECT WITH GRANT OPTION') ELSE has_table_privilege(c.oid, 'SELECT WITH GRANT OPTION') END)
             WHERE nspname !~ '^pg_' AND nspname <> 'information_schema' GROUP BY 1 ORDER BY 1";
    for r in tx.query(q, &[]).await? {
        dene(tx, &format!("GRANT USAGE ON SCHEMA {} TO {OKUYAN}", qi(r.get(0)))).await?;
        for (tur, liste) in [("TABLE", r.get::<_, Option<String>>(1)), ("SEQUENCE", r.get(2))] {
            if let Some(l) = liste {
                dene(tx, &format!("GRANT SELECT ON {tur} {l} TO {OKUYAN}")).await?;
            }
        }
    }
    let q = "SELECT DISTINCT pg_get_userbyid(o)::text FROM (SELECT relowner o, relnamespace n FROM pg_class WHERE relkind IN ('r', 'p', 'v', 'm')
             UNION SELECT nspowner, oid FROM pg_namespace UNION SELECT datdba, 0 FROM pg_database WHERE datname = current_database()) x
             LEFT JOIN pg_namespace s ON s.oid = n WHERE (n = 0 OR nspname !~ '^pg_' AND nspname <> 'information_schema') AND pg_get_userbyid(o) <> 'pg_database_owner' ORDER BY 1";
    let (mut soz, mut sonra) = (vec![], vec![]);
    for r in tx.query(q, &[]).await? {
        let (ad, mut hepsi) = (r.get::<_, String>(0), true);
        for ne in ["SELECT ON TABLES", "SELECT ON SEQUENCES", "USAGE ON SCHEMAS"] {
            hepsi &= dene(tx, &format!("ALTER DEFAULT PRIVILEGES FOR ROLE {} GRANT {ne} TO {OKUYAN}", qi(&ad))).await?;
        }
        if !hepsi {
            sonra.push(ad);
        }
    }
    let q = "SELECT count(*), string_agg(ad, ', ') FILTER (WHERE s <= 5) FROM (SELECT format('%I.%I', nspname, relname) ad, row_number() OVER (ORDER BY nspname, relname) s
             FROM pg_class c JOIN pg_namespace n ON n.oid = relnamespace WHERE relkind IN ('r', 'p', 'v', 'm', 'f') AND nspname !~ '^pg_' AND nspname <> 'information_schema'
               AND NOT (has_schema_privilege($1::text::name, n.oid, 'USAGE') AND has_table_privilege($1::text::name, c.oid, 'SELECT'))) x";
    let r = tx.query_one(q, &[&OKUYAN]).await?;
    let mut tam = r.get::<_, i64>(0) == 0;
    if !tam {
        let (n, adlar): (i64, String) = (r.get(0), r.get(1));
        soz.push(format!(
            "{db}: {OKUYAN} {n} tabloyu okuyamıyor ({adlar}{}). Bu yönetici onların sahibi değil; kurulumu bir kez de sahipleriyle ya da süper kullanıcıyla çalıştır",
            if n > 5 { " …" } else { "" }
        ));
    }
    if !sonra.is_empty() {
        soz.push(format!(
            "{db}: şu kullanıcıların sonradan açacağı tablolar kendiliğinden okunmaz: {}. Yeni tablo açtıklarında kurulumu yeniden çalıştır",
            sonra.join(", ")
        ));
    }
    let q = "SELECT has_database_privilege($1::text::name, current_database(), 'CONNECT')";
    if !tx.query_one(q, &[&OKUYAN]).await?.get::<_, bool>(0) {
        tam = false;
        soz.push(format!("{db}: {OKUYAN} bu veritabanına giremiyor; giriş yetkisini veritabanının sahibi verebilir"));
    }
    Ok((soz, tam))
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
}
/// Sets up the reader in every database of the server.
pub async fn kur(Json(k): Json<Kur>) -> R<Json<Value>> {
    let p = &k.okuyan;
    if !p.is_empty() && (p.chars().count() < 12 || p.chars().any(char::is_control)) {
        return Err("Yeni parola en az 12 karakter olmalı.".into());
    }
    let yer = Conn {
        host: k.host,
        port: k.port,
        db: k.db.clone(),
        ssl: k.ssl,
        user: String::new(),
        password: Gizli::new(""),
        kabul: String::new(),
        herhangi: false,
        tls_sart: true,
    };
    let Some((mut cl, yonetici)) = k.yonetici.ac(&format!("İlk kurulum: {OKUYAN} bu sunucudaki bütün veritabanlarını okuyabilecek."), yer).await? else {
        return Ok(Json(json!({"vazgecti": true})));
    };
    if k.okuyan == yonetici.password.ac() {
        return Err("Yeni parola yönetici parolasından farklı olmalı.".into());
    }
    let tx = islem(&mut cl).await?;
    let (mut yap, mut soz, mut uyari) = (vec![], vec![], vec![]);
    {
        let (ad, parola) = (OKUYAN, &k.okuyan);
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
    // only if it is not so already: the owner of some tables may run this again without any right on the roles
    let q = "SELECT 1 FROM pg_roles WHERE rolname = $1::text AND 'default_transaction_read_only=on' = ANY (rolconfig)";
    if tx.query_opt(q, &[&OKUYAN]).await?.is_none() {
        yap.push(format!("ALTER ROLE {OKUYAN} SET default_transaction_read_only = on"));
    }
    for y in &yap {
        tx.batch_execute(y).await?;
    }
    // given by an earlier version of this program. From 16 on each giver has to be named, and only their own gift goes
    let q = "SELECT pg_get_userbyid(m.grantor)::text, current_setting('server_version_num')::int >= 160000 FROM pg_auth_members m JOIN pg_roles g ON g.oid = m.roleid JOIN pg_roles u ON u.oid = m.member
             WHERE g.rolname = 'pg_read_all_data' AND u.rolname = $1::text";
    let veren = tx.query(q, &[&OKUYAN]).await?;
    for v in &veren {
        let kimin = if v.get(1) { format!(" GRANTED BY {}", qi(v.get(0))) } else { String::new() };
        dene(&tx, &format!("REVOKE pg_read_all_data FROM {OKUYAN}{kimin}")).await?;
    }
    if let Some(v) = tx.query(q, &[&OKUYAN]).await?.first() {
        let kim: String = v.get(0);
        return Err(format!("{OKUYAN} parola özetlerini okuyabiliyor (pg_read_all_data) ve bu yetkiyi {kim} vermiş; onu yalnız {kim} ya da süper kullanıcı geri alabilir. Hiçbir şey değiştirilmedi.").into());
    }
    if !veren.is_empty() {
        soz.push(format!("{OKUYAN} artık parola özetlerini okuyamaz: eski geniş yetkisi geri alındı"));
    }
    if ozet_okur(&tx, OKUYAN).await? {
        return Err(format!("{OKUYAN} başka bir rol üzerinden parola özetlerini okuyabiliyor. Hiçbir şey değiştirilmedi; önce o üyelik kaldırılmalı.").into());
    }
    let (eksik, tam) = oku_ver(&tx, &k.db).await?;
    uyari.extend(eksik);
    let mut kac = i32::from(tam);
    let acik = "SELECT string_agg(nspname, ', ') FROM pg_namespace WHERE nspname !~ '^pg_' AND has_schema_privilege('public', oid, 'CREATE')";
    if let Some(s) = tx.query_one(acik, &[]).await?.get::<_, Option<String>>(0) {
        uyari.push(format!("Bu veritabanında her kullanıcı şu şemalarda nesne oluşturabiliyor: {s}. PostgreSQL bunu önermez (CVE-2018-1058); uygulamalarınız kullanmıyorsa kapatılmalı."));
    }
    tx.commit().await?;
    // some databases of a managed server belong to its provider and let nobody in
    let q = "SELECT datname::text, pg_catalog.has_database_privilege(oid, 'CONNECT') FROM pg_catalog.pg_database WHERE datallowconn AND NOT datistemplate
             AND datname <> pg_catalog.current_database() AND datname::text <> ALL (ARRAY['rdsadmin', 'cloudsqladmin', 'azure_maintenance', 'azure_sys']) ORDER BY 1";
    for r in cl.query(q, &[]).await? {
        if !r.get::<_, bool>(1) {
            uyari.push(format!("{}: bu yönetici oraya giremiyor, okuma yetkisi verilmedi", r.get::<_, String>(0)));
            continue;
        }
        let c = Conn { db: r.get(0), ..yonetici.clone() };
        let ver = async {
            let mut cl = dial(&c, key(&c)).await?.take();
            let tx = islem(&mut cl).await?;
            let eksik = oku_ver(&tx, &c.db).await?;
            tx.commit().await?;
            Ok::<_, crate::E>(eksik)
        };
        match ver.await {
            Ok((eksik, tam)) => {
                kac += i32::from(tam);
                uyari.extend(eksik);
            }
            Err(e) => uyari.push(format!("{} veritabanında okuma yetkisi verilemedi: {}", c.db, e.0)),
        }
    }
    soz.push(format!("{OKUYAN} bu sunucudaki {kac} veritabanının tamamını okuyabilir, hiçbirine yazamaz. Yeni bir veritabanı ya da tablo açan yeni bir kullanıcı olursa kurulumu yeniden çalıştır"));
    Ok(Json(json!({"yapilan": soz, "uyari": uyari})))
}
