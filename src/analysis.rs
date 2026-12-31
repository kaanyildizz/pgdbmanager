//! netDBHealth checks. Only the embedded catalog can select a statement.
use crate::{
    open, qi, ro,
    tools::{ext, text},
    who, yetki, App, Conn, E, R,
};
use axum::{extract::State, http::HeaderMap, Json};
use serde::Deserialize;
use serde_json::{json, Value};
use std::{
    collections::{BTreeMap, HashSet},
    sync::LazyLock,
    time::Duration,
};
use tokio_postgres::Transaction;

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Check {
    id: String,
    db: String,
    auth: Option<String>,
    boundary: Option<u32>,
    tables: Option<Vec<u32>>,
}

#[derive(Deserialize)]
struct Group {
    checks: Vec<Entry>,
}

#[derive(Deserialize)]
struct Entry {
    id: String,
}

static CHECKS: LazyLock<HashSet<String>> = LazyLock::new(|| {
    let groups: Vec<Group> = serde_json::from_str(include_str!("checks.json")).expect("embedded checks");
    groups.into_iter().flat_map(|g| g.checks).map(|c| c.id).collect()
});

fn statement(id: &str) -> Option<&'static str> {
    include_str!("checks.sql").split("-- @").skip(1).find_map(|part| {
        let (name, sql) = part.split_once('\n')?;
        (name.trim() == id).then_some(sql.trim())
    })
}

pub async fn run(State(app): State<App>, h: HeaderMap, Json(p): Json<Check>) -> R<Json<Value>> {
    let c = who(&app, &h)?.1;
    if c.db != p.db || c.user != yetki::OKUYAN {
        return Err("Geçerli veritabanına dbmanager_user ile bağlanın.".into());
    }
    if !CHECKS.contains(&p.id) {
        return Err("Bilinmeyen analiz".into());
    }
    tokio::time::timeout(Duration::from_secs(90), execute(c, p)).await.map_err(|_| E("Analiz zaman aşımına uğradı".into()))?.map(Json)
}

async fn execute(c: Conn, p: Check) -> R<Value> {
    let id = p.id.as_str();
    if matches!(id, "system_status" | "netcad_programs") {
        return tokio::task::spawn_blocking(move || local_inventory(p.id == "system_status")).await.map_err(|e| E(e.to_string()))?;
    }
    // Separate Auth session. Release it before acquiring the target connection.
    let mut workspaces = BTreeMap::<String, String>::new();
    if id.starts_with("ws_") {
        let db = p.auth.clone().filter(|s| !s.is_empty()).ok_or("Auth veritabanı seçin")?;
        let mut auth = open(&Conn { db, ..c.clone() }).await?;
        yetki::yalniz_okur(&auth, &c.user).await?;
        let tx = ro(&mut auth).await?;
        let sql = "SELECT adi::text, string_agg(DISTINCT split_part(kisa_adi, '.', 2), ', ')
                   FROM public.islemler WHERE adi IS NOT NULL AND kisa_adi IS NOT NULL GROUP BY adi";
        for row in tx.query(sql, &[]).await? {
            workspaces.insert(row.get(0), row.get(1));
        }
    }
    let mut cl = open(&c).await?;
    let tx = ro(&mut cl).await?;
    let mut result = match id {
        "geometry_control" | "ws_view_perf" | "ws_table_perf" | "ws_index" | "empty_views" | "top_views_by_rows" => inspect(&tx, &p, &workspaces).await?,
        _ => fixed(&tx, id).await?,
    };
    if matches!(
        id,
        "view_exec_times"
            | "unqueried_views"
            | "slow_queries"
            | "insert_count"
            | "connection_activity"
            | "blocking_locks"
            | "long_running_queries"
            | "idle_in_transaction"
    ) {
        if !tx.query_one("SELECT pg_has_role('pg_read_all_stats','USAGE')", &[]).await?.get::<_, bool>(0) {
            result["note"] = "İstatistik erişimi sınırlı. Diğer kullanıcıların sorguları görünmeyebilir.".into();
        }
    }
    Ok(result)
}

async fn fixed(tx: &Transaction<'_>, id: &str) -> R<Value> {
    let pattern = match id {
        "views_join" => r"\mjoin\M",
        "views_with" => r"\mwith\M",
        "views_order_by" => r"\morder\s+by\M",
        "views_group_by" => r"\mgroup\s+by\M",
        "views_cast" => r"::|\mcast\s*\(",
        "views_cast_coltype" => "::",
        "views_row_number" => r"\mrow_number\s*\(",
        "views_in_notin" => r"\mwhere\M.*(\min\M|=\s*ANY\s*\(|<>\s*ALL\s*\()",
        "views_like_ilike" => r"\mwhere\M.*(\mi?like\M|~~)",
        "views_st_select" => r"\mselect\M(?:(?!\mfrom\M).)*\mst_\w+\s*\(",
        "views_st_where" => r"\mwhere\M.*\mst_\w+\s*\(",
        _ => "",
    };
    if !pattern.is_empty() {
        let sql = "SELECT schemaname::text, viewname::text FROM pg_views
                   WHERE schemaname !~ '^pg_' AND schemaname <> 'information_schema' AND definition ~* $1 ORDER BY 1,2";
        let rows = tx.query(sql, &[&pattern]).await?;
        return Ok(json!({"cols":["Şema","View"],"rows":rows.iter().map(|r|[r.get::<_,String>(0),r.get(1)]).collect::<Vec<_>>()}));
    }
    let mut name = id;
    if id == "disk_io" && tx.query_one("SELECT current_setting('server_version_num')::int >= 170000", &[]).await?.get::<_, bool>(0) {
        name = "disk_io_new"
    }
    if id == "recommendations" {
        name = "health_summary"
    }
    let mut sql = statement(name).ok_or("Analiz bulunamadı")?.to_owned();
    if id == "recommendations" {
        sql.push_str(" WHERE total>0")
    }
    if sql.contains("{gis}") {
        sql = sql.replace("{gis}", &ext(tx, "postgis").await?.ok_or("PostGIS kurulu değil")?)
    }
    if sql.contains("{stats}") {
        let schema = ext(tx, "pg_stat_statements").await?.ok_or("pg_stat_statements kurulu değil")?;
        let mean = tx
            .query_one(
                "SELECT EXISTS(SELECT FROM pg_attribute WHERE attrelid=to_regclass($1) AND attname='mean_exec_time')",
                &[&format!("{schema}.pg_stat_statements")],
            )
            .await?
            .get::<_, bool>(0);
        sql = sql.replace("{mean}", if mean { "mean_exec_time" } else { "mean_time" }).replace("{stats}", &schema);
    }
    text(tx, &sql).await
}

fn local_inventory(system: bool) -> R<Value> {
    use std::os::windows::process::CommandExt;
    let script = if system {
        r#"
    $os=Get-CimInstance Win32_OperatingSystem
    $cpu=(Get-CimInstance Win32_Processor | Measure-Object LoadPercentage -Average).Average
    foreach($d in Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3'){
      [pscustomobject]@{Machine=$env:COMPUTERNAME;CPU=$cpu;RAM=[math]::Round(($os.TotalVisibleMemorySize-$os.FreePhysicalMemory)/1MB,2);Total=[math]::Round($os.TotalVisibleMemorySize/1MB,2);Drive=$d.DeviceID;Used=[math]::Round(($d.Size-$d.FreeSpace)/1GB,2);Free=[math]::Round($d.FreeSpace/1GB,2)}
    }"#
    } else {
        r#"
    foreach($root in 'HKLM:\SOFTWARE','HKLM:\SOFTWARE\WOW6432Node','HKCU:\SOFTWARE'){
      $path="$root\Microsoft\Windows\CurrentVersion\Uninstall"
      if(Test-Path $path){Get-ItemProperty "$path\*" | Where-Object DisplayName -like '*Netcad*' | Select-Object @{Name='Machine';Expression={$env:COMPUTERNAME}},DisplayName,DisplayVersion}
    }"#
    };
    let cmd=format!("$ErrorActionPreference='Stop';[Console]::OutputEncoding=[Text.Encoding]::UTF8; $items=@(& {{ {script} }}); ConvertTo-Json -Compress -InputObject $items");
    let out = std::process::Command::new(crate::yuk::sys(r"WindowsPowerShell\v1.0\powershell.exe"))
        .creation_flags(0x08000000)
        .args(["-NoProfile", "-NonInteractive", "-Command", &cmd])
        .output()
        .map_err(|e| E(e.to_string()))?;
    if !out.status.success() {
        return Err("Yerel Windows ölçümleri okunamadı".into());
    }
    let data: Vec<Value> = serde_json::from_slice(&out.stdout).map_err(|e| E(e.to_string()))?;
    let (cols, keys) = if system {
        (
            vec!["Bilgisayar", "CPU %", "RAM kullanılan GiB", "RAM toplam GiB", "Disk", "Kullanılan GiB", "Boş GiB"],
            vec!["Machine", "CPU", "RAM", "Total", "Drive", "Used", "Free"],
        )
    } else {
        (vec!["Bilgisayar", "Program", "Sürüm"], vec!["Machine", "DisplayName", "DisplayVersion"])
    };
    let rows: Vec<Vec<_>> = data.iter().map(|r| keys.iter().map(|k| &r[*k]).collect()).collect();
    Ok(json!({"cols":cols,"rows":rows}))
}

async fn inspect(tx: &Transaction<'_>, p: &Check, ws: &BTreeMap<String, String>) -> R<Value> {
    let id = p.id.as_str();
    let views = matches!(id, "empty_views" | "top_views_by_rows" | "ws_view_perf");
    let workspace = id.starts_with("ws_");
    let geometry = id == "geometry_control";
    let gis = if workspace || geometry { ext(tx, "postgis").await?.ok_or("PostGIS kurulu değil")? } else { String::new() };
    let selected = p.tables.as_deref().unwrap_or_default();
    if geometry && selected.is_empty() {
        return Err("Geometri tablosu seçin".into());
    }
    let bbox = if workspace {
        let oid = p.boundary.ok_or("İdari sınır tablosu seçin")?;
        let row = tx
            .query_opt(
                "SELECT c.oid::regclass::text,a.attname::text FROM pg_class c JOIN pg_attribute a ON a.attrelid=c.oid
            JOIN pg_type t ON t.oid=a.atttypid JOIN pg_extension e ON e.extnamespace=t.typnamespace AND e.extname='postgis'
            WHERE c.oid=$1 AND c.relkind IN ('r','m','p') AND t.typname='geometry' AND a.attnum>0 AND NOT a.attisdropped
            ORDER BY a.attname='poly' DESC,a.attnum LIMIT 1",
                &[&oid],
            )
            .await?
            .ok_or("İdari sınır geometrisi bulunamadı")?;
        let table: String = row.get(0);
        let col = qi(row.get(1));
        tx.query_opt(
            &format!(
                "SELECT {gis}.st_asewkt({gis}.st_envelope({col})) FROM {table} WHERE {col} IS NOT NULL AND NOT {gis}.st_isempty({col}) ORDER BY {gis}.st_area({col}) DESC NULLS LAST LIMIT 1"
            ),
            &[],
        )
        .await?
        .ok_or("İdari sınır boş")?
        .get::<_, String>(0)
    } else {
        String::new()
    };
    let cols = match id {
        "empty_views" => vec!["View"],
        "top_views_by_rows" => vec!["View", "Tahmini satır"],
        "geometry_control" => vec!["Tablo", "Kolon", "Tip", "Boyut", "SRID", "Geçerli", "Geçersiz", "NULL", "Dolu"],
        _ => vec![
            "Workspace",
            "Nesne",
            "Geometri",
            "Kaynak",
            "Süre (ms)",
            "Sorgu",
            "B-tree / GiST",
            "CLUSTER",
            "Öneri",
            "Kullanılan indeks",
            "Plan",
            "Geçersiz",
            "Oran %",
            "Neden",
        ],
    };
    let mut rows = Vec::new();
    let mut errors = Vec::new();
    let catalog = tx
        .query(
            "SELECT c.oid,c.relname::text,c.oid::regclass::text,g.col,
        (SELECT string_agg(DISTINCT d.refobjid::regclass::text||'.'||a.attname,', ')
         FROM pg_rewrite r JOIN pg_depend d ON d.objid=r.oid AND d.classid='pg_rewrite'::regclass AND d.refclassid='pg_class'::regclass
         JOIN pg_attribute a ON a.attrelid=d.refobjid AND a.attnum=d.refobjsubid JOIN pg_type t ON t.oid=a.atttypid
         WHERE r.ev_class=c.oid AND d.refobjid<>c.oid AND t.typname='geometry') AS source
        FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
        LEFT JOIN LATERAL (SELECT a.attname::text AS col FROM pg_attribute a JOIN pg_type t ON t.oid=a.atttypid
         JOIN pg_extension e ON e.extnamespace=t.typnamespace AND e.extname='postgis'
         WHERE a.attrelid=c.oid AND a.attnum>0 AND NOT a.attisdropped AND t.typname IN ('geometry','geography') AND $2) g ON true
        WHERE n.nspname !~ '^pg_' AND n.nspname<>'information_schema' AND
        (CASE WHEN $1 THEN c.relkind='v' ELSE c.relkind IN ('r','m','p') END) ORDER BY 3",
            &[&views, &(workspace || geometry)],
        )
        .await?;
    for r in catalog {
        let oid: u32 = r.get(0);
        let table: &str = r.get(2);
        let col: Option<&str> = r.get(3);
        if geometry && (!selected.contains(&oid) || col.is_none()) {
            continue;
        }
        let names = ws.get(r.get::<_, &str>(1));
        if workspace && names.is_none() {
            continue;
        }
        tx.batch_execute("SAVEPOINT item").await?;
        let result: R<()> = async {
            if id == "empty_views" {
                if tx.query_opt(&format!("SELECT 1 FROM {table} LIMIT 1"), &[]).await?.is_none() {
                    rows.push(json!([table]))
                }
            } else if geometry {
                let column = qi(col.unwrap());
                let sql = format!(
                    "SELECT {gis}.geometrytype(g),{gis}.st_ndims(g)::int,{gis}.st_srid(g),
                    count(*) FILTER (WHERE {gis}.st_isvalid(g)),count(*) FILTER (WHERE NOT {gis}.st_isvalid(g)),
                    count(*) FILTER (WHERE g IS NULL),count(g) FROM (SELECT {column}::{gis}.geometry g FROM {table}) t GROUP BY 1,2,3"
                );
                for x in tx.query(&sql, &[]).await? {
                    rows.push(json!([
                        table,
                        col,
                        x.get::<_, Option<String>>(0),
                        x.get::<_, Option<i32>>(1),
                        x.get::<_, Option<i32>>(2),
                        x.get::<_, i64>(3),
                        x.get::<_, i64>(4),
                        x.get::<_, i64>(5),
                        x.get::<_, i64>(6)
                    ]))
                }
                if rows.last().is_none_or(|last| last[0] != table || last[1] != col.unwrap()) {
                    rows.push(json!([table, col, null, null, null, 0, 0, 0, 0]))
                }
            } else {
                let mut query = format!("SELECT * FROM {table}");
                let mut args: Vec<&(dyn tokio_postgres::types::ToSql + Sync)> = vec![];
                if let Some(column) = col {
                    query.push_str(&format!(" WHERE {}::{gis}.geometry OPERATOR({gis}.&&) {gis}.st_geomfromewkt($1)", qi(column)));
                    args.push(&bbox);
                }
                let analyze = if workspace { "ANALYZE, TIMING OFF," } else { "" };
                let plan: Value = tx.query_one(&format!("EXPLAIN ({analyze} FORMAT JSON) {query}"), &args).await?.get(0);
                let plan = &plan[0];
                if !workspace {
                    rows.push(json!([table, plan["Plan"]["Plan Rows"]]));
                    return Ok(());
                }
                let idx = tx
                    .query_one(
                        "SELECT string_agg(am.amname||': '||ix.relname,', '),max(ix.relname::text) FILTER (WHERE i.indisclustered),
                    max(ix.relname::text) FILTER(WHERE am.amname='gist' AND i.indpred IS NULL)
                    FROM pg_index i JOIN pg_class ix ON ix.oid=i.indexrelid JOIN pg_am am ON am.oid=ix.relam
                    WHERE i.indisvalid AND am.amname IN ('btree','gist') AND (i.indrelid=$1 OR i.indrelid IN
                    (SELECT d.refobjid FROM pg_rewrite r JOIN pg_depend d ON r.oid=d.objid AND d.classid='pg_rewrite'::regclass
                     AND d.refclassid='pg_class'::regclass WHERE r.ev_class=$1))",
                        &[&oid],
                    )
                    .await?;
                let cluster: Option<String> = idx.get(1);
                let advice = idx.get::<_, Option<String>>(2).filter(|_| cluster.is_none()).map(|ix| format!("{ix} ile CLUSTER değerlendirilebilir"));
                let mut used = vec![];
                used_indexes(&plan["Plan"], &mut used);
                let mut invalid = json!([null, null, null]);
                if let ("ws_index", Some(column)) = (id, col) {
                    let sql = format!(
                        "SELECT json_build_array(count(*) FILTER(WHERE NOT valid),round(100.0*count(*) FILTER(WHERE NOT valid)/nullif(count(g),0),2),
                    string_agg(DISTINCT split_part({gis}.st_isvalidreason(g),'[',1),', ') FILTER(WHERE NOT valid))
                    FROM (SELECT g,{gis}.st_isvalid(g) valid FROM (SELECT {}::{gis}.geometry g FROM {table}) t) s",
                        qi(column)
                    );
                    invalid = tx.query_one(&sql, &[]).await?.get(0)
                }
                rows.push(json!([
                    names,
                    table,
                    col,
                    r.get::<_, Option<String>>(4),
                    plan["Execution Time"],
                    query,
                    idx.get::<_, Option<String>>(0),
                    cluster,
                    advice,
                    used.join(", "),
                    plan["Plan"].to_string(),
                    invalid[0],
                    invalid[1],
                    invalid[2]
                ]));
            }
            Ok(())
        }
        .await;
        if let Err(E(e)) = result {
            tx.batch_execute("ROLLBACK TO item").await?;
            errors.push(format!("{table}: {e}"));
        }
        tx.batch_execute("RELEASE item").await?;
    }
    if id == "top_views_by_rows" {
        rows.sort_by_key(|r| std::cmp::Reverse(r[1].as_i64()))
    }
    if geometry && rows.is_empty() && errors.is_empty() {
        return Err("Seçilen geometri bulunamadı".into());
    }
    Ok(json!({"cols":cols,"rows":rows,"note":errors.join("\n")}))
}
fn used_indexes<'a>(node: &'a Value, out: &mut Vec<&'a str>) {
    if let Some(ix) = node["Index Name"].as_str() {
        out.push(ix)
    }
    if let Some(children) = node["Plans"].as_array() {
        for child in children {
            used_indexes(child, out)
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn catalog_has_56_distinct_checks() {
        let groups: Vec<Group> = serde_json::from_str(include_str!("checks.json")).unwrap();
        assert_eq!(groups.len(), 8);
        assert_eq!(groups.iter().map(|g| g.checks.len()).sum::<usize>(), 56);
        assert_eq!(CHECKS.len(), 56);
        for part in include_str!("checks.sql").split("-- @").skip(1) {
            let id = part.lines().next().unwrap().trim();
            assert!(CHECKS.contains(id) || id == "disk_io_new", "{id}");
            assert!(statement(id).is_some_and(|sql| !sql.is_empty()));
        }
    }

    #[test]
    fn rejects_sql_and_non_catalog_names() {
        assert!(serde_json::from_value::<Check>(json!({"db":"test","id":"pg_version","sql":"SELECT 1"})).is_err());
        assert!(serde_json::from_value::<Check>(json!({"db":"test","id":"geometry_control","tables":["public.t"]})).is_err());
        assert!(!CHECKS.contains("SELECT 1"));
        assert!(!CHECKS.contains("disk_io_new"));
    }
}
