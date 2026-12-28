-- Numbers for the dashboard. Only the catalog and the statistics views are read: no table file is touched.
-- Sizes come from relpages (kept by VACUUM / ANALYZE): estimates, but they cost nothing.
-- File size functions (pg_table_size, pg_database_size) stat every file: tens of seconds on a big database.
-- lk: tables under a heavy lock (ALTER, VACUUM FULL). Expression functions would wait there, so skip them.
WITH lk AS (SELECT ARRAY(
  SELECT l.relation FROM pg_locks l WHERE l.mode = 'AccessExclusiveLock' AND l.relation IS NOT NULL
  UNION SELECT i.indrelid FROM pg_locks l JOIN pg_index i ON i.indexrelid = l.relation WHERE l.mode = 'AccessExclusiveLock') AS ids),
u AS (SELECT oid FROM pg_namespace WHERE nspname !~ '^pg_' AND nspname <> 'information_schema'),
bs AS (SELECT current_setting('block_size')::int8 AS b),
t AS (
  -- a partition counts under its top table
  SELECT s.*, CASE WHEN c.relispartition THEN ( -- pg_partition_root came with PG12
      WITH RECURSIVE x(id, n) AS (SELECT s.relid, 0 UNION ALL SELECT i.inhparent, n + 1 FROM x JOIN pg_inherits i ON i.inhrelid = x.id JOIN pg_class k ON k.oid = i.inhparent AND k.relkind = 'p')
      SELECT id FROM x ORDER BY n DESC LIMIT 1) ELSE s.relid END AS root, c.relpages::int8 AS pages,
    ((SELECT coalesce(sum(x.relpages), 0) FROM pg_class x WHERE x.oid = c.reltoastrelid)
     + (SELECT coalesce(sum(x.relpages), 0) FROM pg_index i JOIN pg_class x ON x.oid = i.indexrelid WHERE i.indrelid = c.reltoastrelid))::int8 AS tpages,
    (SELECT coalesce(sum(x.relpages), 0) FROM pg_index i JOIN pg_class x ON x.oid = i.indexrelid WHERE i.indrelid = c.oid)::int8 AS ipages
  FROM pg_stat_user_tables s JOIN pg_class c ON c.oid = s.relid WHERE c.relkind <> 'p')
SELECT json_build_object(
 'tables', (SELECT coalesce(json_agg(json_build_object('oid', root::int8, 'name', format('%I.%I', n.nspname, r.relname), 'schema', n.nspname, 'rel', r.relname,
     'data', x.data, 'toast', x.toast, 'index', x.ib, 'live', x.live, 'dead', x.dead, 'seq', x.seq, 'seqrows', x.seqrows, 'idx', x.idx,
     'ins', x.ins, 'upd', x.upd, 'del', x.del, 'vac', x.vac)), '[]')
   FROM (SELECT root, sum(pages) * (SELECT b FROM bs) AS data, sum(tpages) * (SELECT b FROM bs) AS toast, sum(ipages) * (SELECT b FROM bs) AS ib,
       sum(n_live_tup)::int8 AS live, sum(n_dead_tup)::int8 AS dead,
       sum(seq_scan)::int8 AS seq, sum(seq_tup_read)::int8 AS seqrows, sum(coalesce(idx_scan, 0))::int8 AS idx,
       sum(n_tup_ins)::int8 AS ins, sum(n_tup_upd)::int8 AS upd, sum(n_tup_del)::int8 AS del,
       min(greatest(last_vacuum, last_autovacuum)) AS vac
     FROM t GROUP BY root) x
   JOIN pg_class r ON r.oid = x.root JOIN pg_namespace n ON n.oid = r.relnamespace),
 'db', (SELECT json_build_object('hit', blks_hit, 'read', blks_read, 'commit', xact_commit, 'rollback', xact_rollback,
     'deadlocks', deadlocks, 'temp', temp_bytes, 'reset', date_trunc('second', stats_reset),
     'conns', (SELECT sum(numbackends) FROM pg_stat_database), 'maxconn', current_setting('max_connections')::int,
     'xid', (SELECT age(datfrozenxid) FROM pg_database WHERE datname = current_database()))
   FROM pg_stat_database WHERE datname = current_database()),
 -- indexes never read since the counters were reset (unique and constraint indexes do their job without reads)
 'idx', (SELECT json_build_object('all', coalesce(sum(x.relpages), 0) * (SELECT b FROM bs), 'unused', coalesce(sum(x.relpages) FILTER (WHERE s.idx_scan = 0 AND NOT i.indisunique
       AND i.indexrelid NOT IN (SELECT conindid FROM pg_constraint WHERE conindid <> 0)), 0) * (SELECT b FROM bs))
   FROM pg_stat_user_indexes s JOIN pg_index i USING (indexrelid) JOIN pg_class x ON x.oid = i.indexrelid),
 -- same rules as health.sql, counted from the catalog only
 'nopk', (SELECT coalesce(json_agg(c.oid::int8), '[]') FROM pg_class c
   WHERE c.relkind IN ('r', 'p') AND NOT c.relispartition AND c.relnamespace IN (SELECT oid FROM u)
     AND NOT EXISTS (SELECT 1 FROM pg_index i WHERE i.indrelid = c.oid AND i.indisprimary)),
 'fknoidx', (SELECT count(*) FROM pg_constraint k
   WHERE k.contype = 'f' AND coalesce(to_jsonb(k)->>'conparentid', '0') = '0' AND NOT EXISTS (
     SELECT 1 FROM pg_index i WHERE i.indrelid = k.conrelid AND i.indisvalid
       AND (i.indpred IS NULL OR CASE WHEN i.indrelid = ANY ((SELECT ids FROM lk)::oid[]) THEN false ELSE pg_get_expr(i.indpred, i.indrelid) ~ '^\("?\w+"? IS NOT NULL\)$' END)
       AND (i.indkey::int2[])[0:cardinality(k.conkey) - 1] @> k.conkey))
)::text
