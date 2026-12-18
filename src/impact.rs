//! Delete impact: walk FK links row by row. Read only. No row is changed.
use crate::{lit, qi, E, R};
use serde::Deserialize;
use serde_json::{json, Value};
use std::{
    collections::{BTreeMap, BTreeSet, HashMap, HashSet},
    sync::{Arc, LazyLock, Mutex},
};
use tokio_postgres::{types::ToSql, Transaction};

const MAX_ROWS: usize = 200_000;
const MAX_SCRIPT: usize = 50_000;
const CHUNK: usize = 5_000;
const SAMPLE: usize = 25;
/// Upward walk ("what does this row hang on"): rows and FK steps at most.
const UP_ROWS: usize = 20_000;
const UP_LEVELS: u8 = 8;

pub struct Rel {
    pub name: String,
    part: bool,
    /// parent table of a partition, 0 if none
    pub up: u32,
    pub cols: Vec<String>,
    gen: Vec<String>,
    pub pk: Vec<String>,
    del_trg: Vec<String>,
    upd_trg: Vec<String>,
    /// geometry, bytea: no use in text search, and slow
    skip: Vec<String>,
    types: Vec<String>,
}

/// Value as text by its own output function. A plain ::text could run a cast made by some user.
pub fn txt(col: &str) -> String {
    let c = format!("c.{}", qi(col));
    format!("CASE WHEN num_nulls({c}) = 0 THEN format('%s', {c}) END")
}
/// Names go into "--" comments too: a line break there would turn the rest into SQL.
fn note(s: &str) -> String {
    s.replace(['\n', '\r'], " ")
}

#[derive(Deserialize)]
pub struct Cond {
    col: String,
    op: String,
    #[serde(default)]
    val: String,
}
/// What the page may ask for. No SQL text in here.
#[derive(Deserialize)]
pub struct Pick {
    pub table: u32,
    /// primary key values, or [tableoid, ctid] if the table has no key
    #[serde(default)]
    keys: Vec<Vec<String>>,
    #[serde(default)]
    conds: Vec<Cond>,
    #[serde(default)]
    search: String,
    /// rows list only: page of 100 rows, counted from 0
    #[serde(default)]
    pub page: u32,
    /// rows list only: order by this column
    #[serde(default)]
    pub sort: Option<Sort>,
    /// rows list only: rows whose columns hold one of these value sets (a metadata link followed for many rows at once)
    #[serde(default)]
    pub among: Option<Among>,
    /// rows list only: the whole filtered list with whole cells, for the Excel file
    #[serde(default)]
    pub full: bool,
}
#[derive(Deserialize)]
pub struct Among {
    cols: Vec<String>,
    vals: Vec<Vec<String>>,
}
#[derive(Deserialize)]
pub struct Sort {
    pub col: String,
    #[serde(default)]
    pub desc: bool,
}

pub fn refs(v: &[Vec<String>]) -> Vec<&(dyn ToSql + Sync)> {
    v.iter().map(|x| x as _).collect()
}

impl Rel {
    /// Cast type of a column, '' if not a built-in type. Error if there is no such column.
    pub fn ty(&self, col: &str) -> R<&str> {
        let i = self.cols.iter().position(|c| c == col).ok_or("Kolon bulunamadı")?;
        Ok(&self.types[i])
    }

    /// WHERE text + bound values. Every value is a text[] parameter.
    pub fn filter(&self, p: &Pick) -> R<(String, Vec<Vec<String>>)> {
        let (mut sql, mut args): (_, Vec<Vec<String>>) = (vec!["true".to_string()], vec![]);
        // rows that match one of the value sets, column by column
        let one = |(i, c): (usize, &String)| {
            let t = self.ty(c)?;
            Ok(if t.is_empty() { format!("({}) = k.a{i}", txt(c)) } else { format!("c.{} = k.a{i}::{t}", qi(c)) })
        };
        let mut sets = |on: Vec<String>, n: usize, vals: &[Vec<String>]| {
            let ps: Vec<_> = (1..=n).map(|i| format!("${}::text[]", args.len() + i)).collect();
            let names: Vec<_> = (0..n).map(|i| format!("a{i}")).collect();
            sql.push(format!("EXISTS (SELECT 1 FROM unnest({}) k({}) WHERE {})", ps.join(","), names.join(","), on.join(" AND ")));
            args.extend((0..n).map(|i| vals.iter().map(|k| k[i].clone()).collect()));
        };
        if !p.keys.is_empty() {
            let n = if self.pk.is_empty() { 2 } else { self.pk.len() };
            if p.keys.iter().any(|k| k.len() != n) {
                return Err("Anahtar uymuyor".into());
            }
            let on: Vec<String> = if self.pk.is_empty() {
                vec!["c.tableoid = k.a0::oid AND c.ctid = k.a1::tid".into()]
            } else {
                self.pk.iter().enumerate().map(one).collect::<R<_>>()?
            };
            sets(on, n, &p.keys);
        }
        if let Some(a) = &p.among {
            let n = a.cols.len();
            if n == 0 || a.vals.is_empty() || a.vals.iter().any(|v| v.len() != n) {
                return Err("Değerler kolonlara uymuyor".into());
            }
            sets(a.cols.iter().enumerate().map(one).collect::<R<_>>()?, n, &a.vals);
        }
        for c in &p.conds {
            let (t, col) = (self.ty(&c.col)?, format!("c.{}", qi(&c.col)));
            let v = format!("(${}::text[])[1]", args.len() + 1);
            sql.push(match c.op.as_str() {
                "null" => format!("num_nulls({col}) = 1"),
                "notnull" => format!("num_nulls({col}) = 0"),
                "has" => format!("strpos(lower({}), lower({v})) > 0", txt(&c.col)),
                "=" | "<>" if t.is_empty() => format!("({}) {} {v}", txt(&c.col), c.op),
                "=" | "<>" | "<" | "<=" | ">" | ">=" if !t.is_empty() => format!("{col} {} {v}::{t}", c.op),
                _ => return Err("Bu kolonda bu karşılaştırma olmaz".into()),
            });
            if !c.op.ends_with("null") {
                args.push(vec![c.val.clone()]);
            }
        }
        if !p.search.is_empty() {
            let all: Vec<_> = self.cols.iter().filter(|c| !self.skip.contains(c)).map(|c| txt(c)).collect();
            sql.push(format!("strpos(lower(array_to_string(ARRAY[{}]::text[], chr(10))), lower((${}::text[])[1])) > 0", all.join(","), args.len() + 1));
            args.push(vec![p.search.clone()]);
        }
        Ok((sql.join(" AND "), args))
    }

    /// Values that name one row.
    pub fn key_cells(&self) -> String {
        if self.pk.is_empty() {
            return "ARRAY[c.tableoid::oid::text, c.ctid::text]".into();
        }
        format!("ARRAY[{}]::text[]", self.pk.iter().map(|k| txt(k)).collect::<Vec<_>>().join(","))
    }
    /// For scripts: gives a predicate text for one row, like `"id" = '5'`.
    fn key_expr(&self) -> String {
        if self.pk.is_empty() {
            return "''".into();
        }
        let p: Vec<_> = self.pk.iter().map(|k| format!("{} || quote_literal({})", lit(&format!("{} = ", qi(k))), txt(k))).collect();
        p.join(" || ' AND ' || ")
    }
    /// Short text of each column.
    pub fn cells(&self) -> String {
        self.cells_cut(120)
    }
    /// Text of each column, cut after `n` letters.
    pub fn cells_cut(&self, n: usize) -> String {
        let p: Vec<_> = self
            .cols
            .iter()
            .map(|k| {
                if self.skip.contains(k) {
                    format!("CASE WHEN c.{} IS NULL THEN NULL ELSE '[Veri önizlemesi yok]' END", qi(k))
                } else {
                    format!("left({}, {n})", txt(k))
                }
            })
            .collect();
        format!("ARRAY[{}]::text[]", p.join(","))
    }
    /// ORDER BY expression for a column. Types with no usual order (json, point, arrays, types
    /// from extensions) sort by their text form, so asking for a sort never breaks the query.
    pub fn order(&self, col: &str) -> R<String> {
        const ORD: [&str; 25] = [
            "smallint",
            "integer",
            "bigint",
            "numeric",
            "real",
            "double precision",
            "money",
            "text",
            "character varying",
            "character",
            "bpchar",
            "name",
            "\"char\"",
            "date",
            "timestamp without time zone",
            "timestamp with time zone",
            "time without time zone",
            "time with time zone",
            "interval",
            "boolean",
            "uuid",
            "oid",
            "inet",
            "bit",
            "bit varying",
        ];
        let t = self.ty(col)?;
        if self.skip.iter().any(|c| c == col) {
            return Err("Bu kolona göre sıralanmaz".into());
        }
        // numeric(10,2) -> numeric, timestamp(3) with time zone -> timestamp with time zone
        let base = match (t.find('('), t.find(')')) {
            (Some(a), Some(b)) if b > a => format!("{}{}", &t[..a], &t[b + 1..]),
            _ => t.to_string(),
        };
        Ok(if ORD.contains(&base.as_str()) { format!("c.{}", qi(col)) } else { txt(col) })
    }
    /// FK checks skip plain inheritance kids, so use ONLY. Partitioned needs all parts.
    pub fn from(&self) -> String {
        format!("{}{}", if self.part { "" } else { "ONLY " }, self.name)
    }
}

struct Fk {
    name: String,
    child: u32,
    parent: u32,
    act: String,
    cc: Vec<String>,
    pc: Vec<String>,
    /// equality operator of the constraint itself, schema included
    ops: Vec<String>,
    set: Vec<String>,
    set_nn: bool,
}

impl Fk {
    /// SET NULL on a NOT NULL column gives an error, so it blocks too. So does SET DEFAULT on a
    /// NOT NULL column with no default.
    fn blocks(&self) -> bool {
        matches!(self.act.as_str(), "a" | "r") || (matches!(self.act.as_str(), "n" | "d") && self.set_nn)
    }
}

pub type Rels = HashMap<u32, Rel>;
/// (tableoid, ctid): safe id of a row inside one snapshot.
type Row = (u32, String);

/// Tables and FKs, kept per login and database: on a database with thousands of tables reading
/// them takes a good part of a second, and every click would pay for it. Kept only while the
/// catalog fingerprint (stamp.sql) is the same, so a new FK is never missed.
#[derive(Default)]
struct Cat {
    stamp: String,
    rels: Option<Arc<Rels>>,
    fks: Option<Arc<Vec<Fk>>>,
}
static CACHE: LazyLock<Mutex<HashMap<String, Cat>>> = LazyLock::new(Default::default);

/// Drop all kept lists.
pub fn forget() {
    CACHE.lock().unwrap().clear();
}
async fn stamp(tx: &Transaction<'_>) -> R<String> {
    Ok(tx.query_one(include_str!("stamp.sql"), &[]).await?.get(0))
}
fn cached<T>(key: &str, stamp: &str, f: impl Fn(&Cat) -> Option<Arc<T>>) -> Option<Arc<T>> {
    CACHE.lock().unwrap().get(key).filter(|c| c.stamp == stamp).and_then(f)
}
fn store(key: &str, stamp: &str, f: impl FnOnce(&mut Cat)) {
    let mut c = CACHE.lock().unwrap();
    let e = c.entry(key.to_string()).or_default();
    if e.stamp != stamp {
        *e = Cat { stamp: stamp.to_string(), ..Default::default() };
    }
    f(e);
}

/// Tables of the database, kept while the catalog does not change.
pub async fn rels(tx: &Transaction<'_>, key: &str) -> R<Arc<Rels>> {
    let s = stamp(tx).await?;
    rels_at(tx, key, &s).await
}
/// Fill the kept lists ahead of the first click.
pub async fn warm(tx: &Transaction<'_>, key: &str) -> R<()> {
    let s = stamp(tx).await?;
    rels_at(tx, key, &s).await?;
    fks_at(tx, key, &s).await?;
    Ok(())
}
async fn rels_at(tx: &Transaction<'_>, key: &str, s: &str) -> R<Arc<Rels>> {
    if let Some(r) = cached(key, s, |c| c.rels.clone()) {
        return Ok(r);
    }
    let r = Arc::new(read_rels(tx).await?);
    store(key, s, |c| c.rels = Some(r.clone()));
    Ok(r)
}
async fn fks_at(tx: &Transaction<'_>, key: &str, s: &str) -> R<Arc<Vec<Fk>>> {
    if let Some(f) = cached(key, s, |c| c.fks.clone()) {
        return Ok(f);
    }
    let rows = tx.query(include_str!("fks.sql"), &[]).await?;
    let f: Arc<Vec<Fk>> = Arc::new(
        rows.iter()
            .map(|r| Fk {
                name: r.get(0),
                child: r.get(1),
                parent: r.get(2),
                act: r.get(3),
                cc: r.get(4),
                pc: r.get(5),
                set: r.get::<_, Option<_>>(6).unwrap_or_default(),
                set_nn: r.get::<_, Option<bool>>(7).unwrap_or(false),
                ops: r.get(8),
            })
            .collect(),
    );
    store(key, s, |c| c.fks = Some(f.clone()));
    Ok(f)
}

async fn read_rels(tx: &Transaction<'_>) -> R<Rels> {
    let rows = tx.query(include_str!("rels.sql"), &[]).await?;
    Ok(rows
        .iter()
        .map(|r| {
            let rel = Rel {
                name: r.get(1),
                part: r.get(2),
                up: r.get(3),
                cols: r.get(4),
                gen: r.get(5),
                pk: r.get(6),
                del_trg: r.get(7),
                upd_trg: r.get(8),
                skip: r.get(9),
                types: r.get(10),
            };
            (r.get(0), rel)
        })
        .collect())
}

struct Link {
    fk: usize,
    from: u32,
    row: Row,
    phase: u8,
}

pub struct Impact {
    rels: Arc<Rels>,
    fks: Arc<Vec<Fk>>,
    root: u32,
    roots: HashSet<Row>,
    /// 1 = goes away by itself, 2 = must be removed by hand first
    gone: HashMap<Row, u8>,
    links: Vec<Link>,
    truncated: bool,
}

impl Impact {
    /// Table, then its partition parents.
    fn lineage(&self, mut t: u32) -> Vec<u32> {
        let mut v = vec![t];
        while let Some(r) = self.rels.get(&t).filter(|r| r.up != 0) {
            t = r.up;
            v.push(t);
        }
        v
    }
    fn top(&self, t: u32) -> u32 {
        *self.lineage(t).last().unwrap()
    }
    fn rel(&self, t: u32) -> R<&Rel> {
        self.rels.get(&t).ok_or_else(|| "Tablo bulunamadı".into())
    }

    async fn base(tx: &Transaction<'_>, root: u32, key: &str) -> R<Impact> {
        let s = stamp(tx).await?;
        let (rels, fks) = (rels_at(tx, key, &s).await?, fks_at(tx, key, &s).await?);
        Ok(Impact { rels, fks, root, roots: HashSet::new(), gone: HashMap::new(), links: vec![], truncated: false })
    }

    pub async fn run(tx: &Transaction<'_>, p: &Pick, key: &str) -> R<Impact> {
        if p.keys.is_empty() && p.conds.is_empty() {
            return Err("Kayıt seç ya da koşul koy".into());
        }
        let mut me = Impact::base(tx, p.table, key).await?;
        // plain DELETE also hits inheritance kids: no ONLY here
        let r = me.rel(p.table)?;
        let (cond, args) = r.filter(p)?;
        let q = format!("SELECT c.tableoid, c.ctid::text FROM {} c WHERE {cond} LIMIT {}", r.name, MAX_ROWS + 1);
        let start: Vec<Row> = tx.query(&q, &refs(&args)).await?.iter().map(|r| (r.get(0), r.get(1))).collect();
        me.truncated = start.len() > MAX_ROWS;
        me.roots = start.iter().cloned().collect();
        me.gone = start.iter().map(|r| (r.clone(), 1)).collect();
        me.walk(tx, start, 1).await?;
        let mut hand = vec![];
        for i in 0..me.links.len() {
            let l = &me.links[i];
            if me.is_block(l) && !me.gone.contains_key(&l.row) {
                let row = l.row.clone();
                me.gone.insert(row.clone(), 2);
                hand.push(row);
            }
        }
        me.walk(tx, hand, 2).await?;
        Ok(me)
    }

    /// NO ACTION is checked last, so a row that is gone by then is fine.
    /// RESTRICT may be checked before a cascade gets there: count it as a block.
    fn is_block(&self, l: &Link) -> bool {
        let f = &self.fks[l.fk];
        l.phase == 1 && f.blocks() && (f.act != "a" || self.gone.get(&l.row) != Some(&1))
    }

    async fn walk(&mut self, tx: &Transaction<'_>, mut front: Vec<Row>, phase: u8) -> R<()> {
        while !front.is_empty() && !self.truncated {
            let mut by: BTreeMap<u32, Vec<String>> = BTreeMap::new();
            for (t, c) in front.drain(..) {
                by.entry(t).or_default().push(c);
            }
            for (t, ctids) in by {
                let line = self.lineage(t);
                for i in 0..self.fks.len() {
                    let f = &self.fks[i];
                    if !line.contains(&f.parent) {
                        continue;
                    }
                    let on: Vec<_> = f.cc.iter().zip(&f.pc).zip(&f.ops).map(|((c, p), o)| format!("p.{} {o} c.{}", qi(p), qi(c))).collect();
                    let q = format!(
                        "SELECT c.tableoid, c.ctid::text FROM ONLY {} p JOIN {} c ON {} WHERE p.ctid = ANY ($1::text[]::tid[]) LIMIT {}",
                        self.rel(t)?.name,
                        self.rel(f.child)?.from(),
                        on.join(" AND "),
                        MAX_ROWS + 1
                    );
                    let follow = f.act == "c" || (phase == 2 && f.blocks());
                    let st = tx.prepare(&q).await?;
                    for ch in ctids.chunks(CHUNK) {
                        for r in tx.query(&st, &[&ch]).await? {
                            let row: Row = (r.get(0), r.get(1));
                            if self.roots.contains(&row) {
                                continue;
                            }
                            if follow && !self.gone.contains_key(&row) {
                                self.gone.insert(row.clone(), phase);
                                front.push(row.clone());
                            }
                            self.links.push(Link { fk: i, from: t, row, phase });
                        }
                        if self.links.len() > MAX_ROWS {
                            self.truncated = true;
                            return Ok(());
                        }
                    }
                }
            }
        }
        Ok(())
    }

    fn status(&self, l: &Link) -> &'static str {
        if self.is_block(l) {
            return "block";
        }
        match self.gone.get(&l.row) {
            Some(1) => "delete",
            Some(_) => "manual",
            None => "update",
        }
    }

    /// Rows that stay but lose their link value: (row, fk).
    fn updates(&self) -> Vec<(&Row, usize)> {
        self.links.iter().filter(|l| !self.gone.contains_key(&l.row)).map(|l| (&l.row, l.fk)).collect()
    }

    pub async fn report(&self, tx: &Transaction<'_>) -> R<Value> {
        let mut groups: BTreeMap<(u8, usize, u32, &str), Vec<&Row>> = BTreeMap::new();
        for l in &self.links {
            groups.entry((l.phase, l.fk, self.top(l.from), self.status(l))).or_default().push(&l.row);
        }
        let mut edges = vec![];
        for ((_, i, from, st), rows) in &groups {
            let f = &self.fks[*i];
            let child = self.top(f.child);
            let top = self.rel(child)?;
            let mut by: BTreeMap<u32, Vec<String>> = BTreeMap::new();
            for (t, c) in rows.iter().take(SAMPLE) {
                by.entry(*t).or_default().push(c.clone());
            }
            let mut sample: Vec<Vec<Option<String>>> = vec![];
            for (t, c) in by {
                // parts may hold columns in other order: use top table's list
                let q = format!("SELECT {} FROM ONLY {} c WHERE c.ctid = ANY ($1::text[]::tid[])", top.cells(), self.rel(t)?.name);
                sample.extend(tx.query(&q, &[&c]).await?.iter().map(|r| r.get::<_, Vec<Option<String>>>(0)));
            }
            edges.push(json!({
                "fk": f.name, "from": from, "to": child, "act": f.act, "status": st,
                "count": rows.len(), "on": f.cc, "cols": top.cols, "rows": sample
            }));
        }
        let updated: HashSet<&Row> = self.updates().into_iter().map(|u| u.0).collect();
        let gone_t: HashSet<u32> = self.gone.keys().map(|r| r.0).collect();
        let upd_t: HashSet<u32> = updated.iter().map(|r| r.0).collect();
        let mut trg = vec![];
        for (set, del) in [(gone_t, true), (upd_t, false)] {
            let all: HashSet<u32> = set.into_iter().flat_map(|t| self.lineage(t)).collect();
            for r in all.iter().filter_map(|t| self.rels.get(t)) {
                let names = if del { &r.del_trg } else { &r.upd_trg };
                trg.extend(names.iter().map(|n| format!("{}: {} ({})", r.name, n, if del { "DELETE" } else { "UPDATE" })));
            }
        }
        trg.sort();
        let blocked = self.links.iter().any(|l| self.is_block(l));
        let hand = self.gone.values().filter(|s| **s == 2).count();
        Ok(json!({
            "root": self.root, "selected": self.roots.len(), "truncated": self.truncated,
            "verdict": if blocked { "blocked" } else if self.truncated { "unknown" } else { "ok" },
            "deleted": self.gone.len() - hand - self.roots.len(), "manual": hand, "updated": updated.len(),
            "edges": edges, "triggers": trg
        }))
    }

    /// Rows the picked rows hang on: their parent rows through each FK, then the parents' parents.
    /// Nothing is deleted or changed; this only answers "what does this record belong to".
    pub async fn parents(tx: &Transaction<'_>, p: &Pick, key: &str) -> R<Value> {
        if p.keys.is_empty() && p.conds.is_empty() {
            return Err("Kayıt seç ya da koşul koy".into());
        }
        let me = Impact::base(tx, p.table, key).await?;
        let r = me.rel(p.table)?;
        let (cond, args) = r.filter(p)?;
        let q = format!("SELECT c.tableoid, c.ctid::text FROM {} c WHERE {cond} LIMIT {}", r.name, UP_ROWS + 1);
        let mut front: Vec<Row> = tx.query(&q, &refs(&args)).await?.iter().map(|r| (r.get(0), r.get(1))).collect();
        let mut seen: HashSet<Row> = front.iter().cloned().collect();
        let mut truncated = front.len() > UP_ROWS;
        // (step, fk, child table) -> parent rows reached that way
        let mut groups: BTreeMap<(u8, usize, u32), BTreeSet<Row>> = BTreeMap::new();
        // a parent table the user may not read must not hide the others
        let mut errors: BTreeMap<u32, String> = BTreeMap::new();
        tx.batch_execute("SAVEPOINT s").await?;
        let mut level = 0;
        while !front.is_empty() && level < UP_LEVELS && !truncated {
            level += 1;
            let mut by: BTreeMap<u32, Vec<String>> = BTreeMap::new();
            for (t, c) in front.drain(..) {
                by.entry(t).or_default().push(c);
            }
            let mut next = vec![];
            for (t, ctids) in by {
                let line = me.lineage(t);
                for (i, f) in me.fks.iter().enumerate().filter(|(_, f)| line.contains(&f.child)) {
                    let on: Vec<_> = f.cc.iter().zip(&f.pc).zip(&f.ops).map(|((c, pc), o)| format!("p.{} {o} c.{}", qi(pc), qi(c))).collect();
                    let q = format!(
                        "SELECT p.tableoid, p.ctid::text FROM ONLY {} c JOIN {} p ON {} WHERE c.ctid = ANY ($1::text[]::tid[])",
                        me.rel(t)?.name,
                        me.rel(f.parent)?.from(),
                        on.join(" AND ")
                    );
                    let mut found = vec![];
                    let res: R<()> = async {
                        let st = tx.prepare(&q).await?;
                        for ch in ctids.chunks(CHUNK) {
                            found.extend(tx.query(&st, &[&ch]).await?.iter().map(|x| (x.get(0), x.get(1))));
                        }
                        Ok(())
                    }
                    .await;
                    if let Err(E(e)) = res {
                        tx.batch_execute("ROLLBACK TO s").await?;
                        errors.entry(me.top(f.parent)).or_insert(e);
                        continue;
                    }
                    for row in found {
                        groups.entry((level, i, me.top(t))).or_default().insert(row.clone());
                        if seen.insert(row.clone()) {
                            next.push(row);
                        }
                    }
                    truncated |= seen.len() > UP_ROWS;
                }
            }
            front = next;
        }
        // stopped at the step limit with rows still to climb from
        truncated |= !front.is_empty();
        let mut edges = vec![];
        for ((step, i, from), rows) in &groups {
            let f = &me.fks[*i];
            let to = me.top(f.parent);
            let top = me.rel(to)?;
            let mut by: BTreeMap<u32, Vec<String>> = BTreeMap::new();
            for (t, c) in rows.iter().take(SAMPLE) {
                by.entry(*t).or_default().push(c.clone());
            }
            let mut sample: Vec<Vec<Option<String>>> = vec![];
            for (t, c) in by {
                let q = format!("SELECT {} FROM ONLY {} c WHERE c.ctid = ANY ($1::text[]::tid[])", top.cells(), me.rel(t)?.name);
                sample.extend(tx.query(&q, &[&c]).await?.iter().map(|r| r.get::<_, Vec<Option<String>>>(0)));
            }
            edges.push(json!({
                "fk": f.name, "level": step, "from": from, "to": to, "on": f.cc,
                "count": rows.len(), "cols": top.cols, "rows": sample
            }));
        }
        let errors: Vec<_> = errors.into_iter().map(|(to, e)| json!({"to": to, "error": e})).collect();
        Ok(json!({"root": p.table, "edges": edges, "errors": errors, "truncated": truncated}))
    }

    /// Parents first. bool = there is an FK loop.
    fn order(&self) -> (Vec<u32>, bool) {
        let set: HashSet<u32> = self.gone.keys().map(|r| self.top(r.0)).collect();
        let mut left: Vec<u32> = set.into_iter().collect();
        let name = |t: &u32| self.rels.get(t).map(|r| r.name.as_str()).unwrap_or("");
        left.sort_by(|a, b| name(a).cmp(name(b)));
        let (mut out, mut looped) = (vec![], false);
        while !left.is_empty() {
            let free = left.iter().position(|t| {
                !self.fks.iter().any(|f| {
                    let (c, p) = (self.top(f.child), self.top(f.parent));
                    c == *t && p != c && left.contains(&p)
                })
            });
            looped |= free.is_none();
            out.push(left.remove(free.unwrap_or(0)));
        }
        (out, looped)
    }

    /// Text of a delete script and an undo script. Nothing is run here.
    pub async fn scripts(&self, tx: &Transaction<'_>) -> R<Value> {
        if self.truncated || self.gone.len() + self.links.len() > MAX_SCRIPT {
            return Err(format!("Çok fazla kayıt var (sınır {MAX_SCRIPT}). Seçimi daralt.").into());
        }
        if self.roots.is_empty() {
            return Err("Seçime uyan kayıt yok.".into());
        }
        let (order, looped) = self.order();
        let mut undo = String::from(
            "-- GERİ ALMA BETİĞİ: silinen ve boşaltılan kayıtları geri yazar.\n\
             -- Silmeden hemen önce üret. Tetikleyicilerin yaptığı işleri geri almaz.\n",
        );
        if looped {
            undo += "-- DİKKAT: FK döngüsü var. Superuser ile önce şunu çalıştır: SET session_replication_role = replica;\n";
        }
        undo += "SET client_encoding = 'UTF8';\nSET datestyle = 'ISO, YMD';\nSET intervalstyle = 'postgres';\nSET standard_conforming_strings = on;\nBEGIN;\n";
        let mut dels = vec![];
        for t in order {
            let r = self.rel(t)?;
            let mut by: BTreeMap<u32, Vec<String>> = BTreeMap::new();
            for (o, c) in self.gone.keys().filter(|k| self.top(k.0) == t) {
                by.entry(*o).or_default().push(c.clone());
            }
            let keep: Vec<&String> = r.cols.iter().filter(|c| !r.gen.contains(c)).collect();
            let cols: Vec<String> = keep.iter().map(|c| qi(c)).collect();
            let vals: Vec<String> = keep.iter().map(|c| format!("quote_nullable({})", txt(c))).collect();
            let (mut rows, mut keys): (Vec<String>, Vec<String>) = (vec![], vec![]);
            for (o, c) in by {
                let q = format!(
                    "SELECT '(' || array_to_string(ARRAY[{}]::text[], ', ') || ')', {} FROM ONLY {} c WHERE c.ctid = ANY ($1::text[]::tid[])",
                    vals.join(","),
                    r.key_expr(),
                    self.rel(o)?.name
                );
                for x in tx.query(&q, &[&c]).await? {
                    rows.push(x.get(0));
                    keys.push(x.get(1));
                }
            }
            // one statement per table: links inside the table are checked at its end
            undo += &format!(
                "\n-- {}: {} kayıt\nINSERT INTO {} ({}) OVERRIDING SYSTEM VALUE VALUES\n{};\n",
                note(&r.name),
                rows.len(),
                r.name,
                cols.join(", "),
                rows.join(",\n")
            );
            dels.push(if r.pk.is_empty() {
                format!("-- DİKKAT: {} tablosunda birincil anahtar yok. {} kaydı elle sil.\n", note(&r.name), keys.len())
            } else {
                format!("-- {}: {} kayıt\nDELETE FROM {} WHERE\n   ({});\n", note(&r.name), keys.len(), r.name, keys.join(")\nOR ("))
            });
        }
        let mut by: BTreeMap<(usize, u32), Vec<String>> = BTreeMap::new();
        for ((t, c), f) in self.updates() {
            by.entry((f, *t)).or_default().push(c.clone());
        }
        for ((f, t), c) in by {
            let r = self.rel(self.top(t))?;
            if r.pk.is_empty() {
                undo += &format!("\n-- DİKKAT: {} tablosunda birincil anahtar yok. {} kaydın FK değeri geri yazılamaz.\n", note(&r.name), c.len());
                continue;
            }
            let set: Vec<String> = self.fks[f].set.iter().map(|k| format!("{} || quote_nullable({})", lit(&format!("{} = ", qi(k))), txt(k))).collect();
            let q = format!(
                "SELECT {} || {} || ' WHERE ' || {} || ';' FROM ONLY {} c WHERE c.ctid = ANY ($1::text[]::tid[])",
                lit(&format!("UPDATE {} SET ", r.name)),
                set.join(" || ', ' || "),
                r.key_expr(),
                self.rel(t)?.name
            );
            undo += &format!("\n-- {}: boşaltılan FK değerleri\n", note(&r.name));
            for x in tx.query(&q, &[&c]).await? {
                undo += &x.get::<_, String>(0);
                undo.push('\n');
            }
        }
        undo += "\nCOMMIT;\n";
        dels.reverse();
        let del = format!(
            "-- SIRALI SİLME BETİĞİ: önce çocuk, sonra ana tablo.\n\
             -- Önce geri alma betiğini sakla. Üretimden sonra eklenen kayıtlar yedekte yoktur.\n\
             {}SET client_encoding = 'UTF8';\nBEGIN;\n\n{}\n-- Sonuç doğruysa ROLLBACK yerine COMMIT yaz.\nROLLBACK;\n",
            if looped { "-- DİKKAT: FK döngüsü var. Sıra elle düzeltme isteyebilir.\n" } else { "" },
            dels.join("\n")
        );
        Ok(json!({"delete": del, "undo": undo}))
    }
}
