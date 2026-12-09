//! Fixed reports, orphan count, geometry check, object list for diff.
use crate::{impact::rels, json_sql, open, qi, ro, who, App, E, R};
use axum::{extract::State, http::HeaderMap, response::Response, Json};
use serde::Deserialize;
use serde_json::{json, Value};
use tokio_postgres::{SimpleQueryMessage as M, Transaction};

/// Run one of OUR fixed statements, get all cells as text.
async fn text(tx: &Transaction<'_>, sql: &str) -> R<Value> {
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
async fn ext(tx: &Transaction<'_>, name: &str) -> R<Option<String>> {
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
    let tx = ro(&mut cl).await?;
    let s = ext(&tx, "postgis").await?.ok_or("PostGIS kurulu değil")?;
    let rels = rels(&tx).await?;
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
    let tx = ro(&mut cl).await?;
    let rels = rels(&tx).await?;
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

#[derive(Deserialize)]
pub struct Other {
    db: Option<String>,
}
pub async fn objs(State(app): State<App>, h: HeaderMap, Json(o): Json<Other>) -> R<Response> {
    let mut c = who(&app, &h)?.1;
    c.db = o.db.unwrap_or(c.db);
    json_sql(&c, include_str!("objs.sql")).await
}
