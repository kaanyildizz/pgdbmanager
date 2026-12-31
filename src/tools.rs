//! Fixed reports, orphan count, geometry check, object list for diff.
use crate::{
    impact::{refs, rels, txt, Pick},
    json_sql, open, qi, ro, who, App, E, R,
};
use axum::{extract::State, http::HeaderMap, response::Response, Json};
use serde::Deserialize;
use serde_json::{json, Value};
use tokio_postgres::{SimpleQueryMessage as M, Transaction};

/// Run one of OUR fixed statements, get all cells as text.
pub(crate) async fn text(tx: &Transaction<'_>, sql: &str) -> R<Value> {
    let (mut cols, mut rows): (Vec<String>, Vec<Vec<Option<String>>>) = (vec![], vec![]);
    for m in tx.simple_query(sql).await? {
        match m {
            M::RowDescription(c) => cols = c.iter().map(|x| x.name().to_string()).collect(),
            M::Row(r) => rows.push((0..r.len()).map(|i| r.get(i).map(String::from)).collect()),
            _ => {}
        }
    }
    Ok(json!({"cols": cols, "rows": rows}))
}

/// Schema of an installed extension, quoted. A look-alike made by a user does not count.
pub(crate) async fn ext(tx: &Transaction<'_>, name: &str) -> R<Option<String>> {
    let q = "SELECT quote_ident(n.nspname) FROM pg_extension e JOIN pg_namespace n ON n.oid = e.extnamespace WHERE e.extname = $1::text";
    Ok(tx.query_opt(q, &[&name]).await?.map(|r| r.get(0)))
}

#[derive(Deserialize)]
pub struct Group {
    group: String,
}
pub async fn reports(State(app): State<App>, h: HeaderMap, Json(g): Json<Group>) -> R<Json<Value>> {
    let mut cl = open(&who(&app, &h)?.1).await?;
    let tx = ro(&mut cl).await?;
    tx.batch_execute("SET LOCAL statement_timeout = '20s'; SAVEPOINT s").await?;
    let pgss = ext(&tx, "pg_stat_statements").await?;
    let mut out = vec![];
    for part in include_str!("reports.sql").split("-- @").skip(1) {
        let (head, sql) = part.split_once('\n').unwrap_or((part, ""));
        let f: Vec<&str> = head.trim().split('|').collect();
        if f[0] != g.group {
            continue;
        }
        let res = match &pgss {
            None if sql.contains("{pgss}") => Err("pg_stat_statements kurulu değil".into()),
            p => text(&tx, &sql.replace("{pgss}", p.as_deref().unwrap_or(""))).await,
        };
        // one broken report must not stop the rest
        let mut v = match res {
            Ok(v) => v,
            Err(E(e)) => {
                tx.batch_execute("ROLLBACK TO s").await?;
                json!({"error": e})
            }
        };
        v["title"] = f[1].into();
        v["note"] = f[2].into();
        v["info"] = f.get(3).is_some().into(); // plain facts, not a problem list
        out.push(v);
    }
    Ok(Json(json!(out)))
}

#[derive(Deserialize)]
pub struct Geo {
    table: u32,
    col: String,
}
pub async fn geo(State(app): State<App>, h: HeaderMap, Json(g): Json<Geo>) -> R<Json<Value>> {
    let mut cl = open(&who(&app, &h)?.1).await?;
    let key = cl.key.clone();
    let tx = ro(&mut cl).await?;
    let s = ext(&tx, "postgis").await?.ok_or("PostGIS kurulu değil")?;
    let rels = rels(&tx, &key).await?;
    let r = rels.get(&g.table).ok_or("Tablo bulunamadı")?;
    r.ty(&g.col)?;
    let c = format!("c.{}", qi(&g.col));
    let q = format!(
        "SELECT count(*) FILTER (WHERE NOT {s}.ST_IsValid({c})), count(*) FILTER (WHERE {c} IS NULL OR {s}.ST_IsEmpty({c})),
         string_agg(DISTINCT {s}.ST_SRID({c})::text, ', '), count(*) FROM {} c",
        r.name
    );
    let x = tx.query_one(&q, &[]).await?;
    Ok(Json(json!([x.get::<_, i64>(0), x.get::<_, i64>(1), x.get::<_, Option<String>>(2), x.get::<_, i64>(3)])))
}

#[derive(Deserialize)]
pub struct Guess {
    child: u32,
    col: String,
    parent: u32,
    pcol: String,
}
/// Count rows that point to nothing.
pub async fn orphans(State(app): State<App>, h: HeaderMap, Json(g): Json<Guess>) -> R<Json<Value>> {
    let mut cl = open(&who(&app, &h)?.1).await?;
    let key = cl.key.clone();
    let tx = ro(&mut cl).await?;
    let rels = rels(&tx, &key).await?;
    let (Some(c), Some(p)) = (rels.get(&g.child), rels.get(&g.parent)) else { return Err("Tablo bulunamadı".into()) };
    if c.ty(&g.col)?.is_empty() || p.ty(&g.pcol)?.is_empty() {
        return Err("Özel tipte sayım yapılmaz".into());
    }
    let (a, b) = (qi(&g.col), qi(&g.pcol));
    let q =
        format!("SELECT count(*), count(*) FILTER (WHERE p.{b} IS NULL) FROM {} c LEFT JOIN {} p ON p.{b} = c.{a} WHERE c.{a} IS NOT NULL", c.from(), p.from());
    let r = tx.query_one(&q, &[]).await?;
    Ok(Json(json!({"total": r.get::<_, i64>(0), "orphans": r.get::<_, i64>(1)})))
}

/// Netigma attachments. A file table is any table with both `ilgilitablo` and `ilgilitablo_verikodu`.
/// A file row belongs to a picked row when ilgilitablo is the table's own name (any ASCII case, so
/// "yapi" or "YAPI" but never "yapi_ruhsati") and ilgilitablo_verikodu, read as a whole number, is its key.
pub async fn files(State(app): State<App>, h: HeaderMap, Json(p): Json<Pick>) -> R<Json<Value>> {
    let mut cl = open(&who(&app, &h)?.1).await?;
    let key = cl.key.clone();
    let tx = ro(&mut cl).await?;
    let rels = rels(&tx, &key).await?;
    let r = rels.get(&p.table).ok_or("Tablo bulunamadı")?;
    let col = |cols: &[String], n: &str| cols.iter().find(|c| c.eq_ignore_ascii_case(n)).cloned();
    let mut found: Vec<_> = rels
        .iter()
        .filter(|(_, d)| d.up == 0)
        .filter_map(|(o, d)| Some((*o, d, col(&d.cols, "ilgilitablo")?, col(&d.cols, "ilgilitablo_verikodu")?)))
        .collect();
    if found.is_empty() {
        return Ok(Json(json!({"hits": []})));
    }
    found.sort_by(|a, b| a.1.name.cmp(&b.1.name));
    // the key is what ilgilitablo_verikodu holds: one column, a whole number
    if r.pk.len() != 1 || !matches!(r.ty(&r.pk[0])?, "smallint" | "integer" | "bigint") {
        return Ok(Json(json!({"skip": "Tablonun tek kolonlu tamsayı anahtarı yok, bağlı dosyalar aranmadı."})));
    }
    let (cond, mut args) = r.filter(&p)?;
    if cond == "true" {
        return Err("Kayıt seç".into());
    }
    let ids = format!("SELECT c.{}::int8 FROM {} c WHERE {cond}", qi(&r.pk[0]), r.name);
    let name: String = tx.query_one("SELECT relname::text FROM pg_class WHERE oid = $1", &[&p.table]).await?.get(0);
    args.push(vec![name.to_ascii_lowercase()]);
    let n = args.len();
    tx.batch_execute("SAVEPOINT s").await?;
    let mut hits = vec![];
    for (oid, d, a, b) in found {
        // A whole-number column is compared as it is, so an index on it is used.
        // A text code that is not a plain number never matches, and never breaks the query.
        let code = if matches!(d.ty(&b)?, "smallint" | "integer" | "bigint") {
            format!("c.{}", qi(&b))
        } else {
            let b = txt(&b);
            format!("CASE WHEN btrim({b}) ~ '^[0-9]{{1,18}}$' THEN btrim({b})::int8 END")
        };
        let a = txt(&a);
        // ASCII-only lower case: lower() would follow the server locale (YAPI -> yapı in Turkish).
        let q = format!(
            "SELECT count(*) OVER (), {} FROM {} c
             WHERE {code} IN ({ids})
               AND translate(btrim({a}), 'ABCDEFGHIJKLMNOPQRSTUVWXYZ', 'abcdefghijklmnopqrstuvwxyz') = (${n}::text[])[1]
             LIMIT 100",
            d.cells(),
            d.from()
        );
        match tx.query(&q, &refs(&args)).await {
            Ok(rows) if rows.is_empty() => {}
            Ok(rows) => {
                let v: Vec<Vec<Option<String>>> = rows.iter().map(|x| x.get(1)).collect();
                hits.push(json!({"to": oid, "cols": d.cols, "rows": v, "count": rows[0].get::<_, i64>(0)}));
            }
            Err(e) => {
                tx.batch_execute("ROLLBACK TO s").await?;
                hits.push(json!({"to": oid, "error": E::from(e).0}));
            }
        }
    }
    Ok(Json(json!({"hits": hits})))
}

#[derive(Deserialize)]
pub struct Other {
    db: Option<String>,
}
pub async fn objs(State(app): State<App>, h: HeaderMap, Json(o): Json<Other>) -> R<Response> {
    let mut c = who(&app, &h)?.1;
    c.db = o.db.unwrap_or(c.db);
    json_sql(&c, include_str!("objs.sql")).await
}
