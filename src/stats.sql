-- Numbers for the dashboard. Counters come from the statistics views: no table is read.
-- lk: tables under a heavy lock (ALTER, VACUUM FULL). Size functions would wait there, so skip them.
WITH lk AS (SELECT ARRAY(
  SELECT l.relation FROM pg_locks l WHERE l.mode = 'AccessExclusiveLock' AND l.relation IS NOT NULL
  UNION SELECT i.indrelid FROM pg_locks l JOIN pg_index i ON i.indexrelid = l.relation WHERE l.mode = 'AccessExclusiveLock') AS ids),
t AS (
  -- a partition counts under its top table
  SELECT s.*, c.reltoastrelid, coalesce(pg_partition_root(s.relid), s.relid) AS root, s.relid = ANY ((SELECT ids FROM lk)::oid[]) AS locked
  FROM pg_stat_user_tables s JOIN pg_class c ON c.oid = s.relid WHERE c.relkind <> 'p'),
z AS (
  SELECT t.*, CASE WHEN locked THEN 0 ELSE pg_table_size(relid) END AS tb, CASE WHEN locked THEN 0 ELSE pg_indexes_size(relid) END AS ib,
    CASE WHEN locked OR reltoastrelid = 0 THEN 0 ELSE pg_total_relation_size(reltoastrelid) END AS toast
  FROM t)
SELECT json_build_object(
 'tables', (SELECT coalesce(json_agg(json_build_object('oid', root::int8, 'name', format('%I.%I', n.nspname, r.relname), 'schema', n.nspname, 'rel', r.relname,
     'data', x.data, 'toast', x.toast, 'index', x.ib, 'live', x.live, 'dead', x.dead, 'seq', x.seq, 'seqrows', x.seqrows, 'idx', x.idx,
     'ins', x.ins, 'upd', x.upd, 'del', x.del, 'vac', x.vac, 'locked', x.locked)), '[]')
   FROM (SELECT root, sum(tb - toast)::int8 AS data, sum(toast)::int8 AS toast, sum(ib)::int8 AS ib, sum(n_live_tup)::int8 AS live, sum(n_dead_tup)::int8 AS dead,
       sum(seq_scan)::int8 AS seq, sum(seq_tup_read)::int8 AS seqrows, sum(coalesce(idx_scan, 0))::int8 AS idx,
       sum(n_tup_ins)::int8 AS ins, sum(n_tup_upd)::int8 AS upd, sum(n_tup_del)::int8 AS del,
       min(greatest(last_vacuum, last_autovacuum)) AS vac, bool_or(locked) AS locked
     FROM z GROUP BY root) x
   JOIN pg_class r ON r.oid = x.root JOIN pg_namespace n ON n.oid = r.relnamespace),
 'db', (SELECT json_build_object('size', pg_database_size(current_database()), 'hit', blks_hit, 'read', blks_read, 'commit', xact_commit, 'rollback', xact_rollback,
     'deadlocks', deadlocks, 'temp', temp_bytes, 'reset', date_trunc('second', stats_reset),
     'conns', (SELECT count(*) FROM pg_stat_activity WHERE backend_type = 'client backend'), 'maxconn', current_setting('max_connections')::int,
     'xid', (SELECT age(datfrozenxid) FROM pg_database WHERE datname = current_database()))
   FROM pg_stat_database WHERE datname = current_database()),
 -- indexes never read since the counters were reset (unique and constraint indexes do their job without reads)
 'idx', (SELECT json_build_object('all', coalesce(sum(b), 0)::int8, 'unused', coalesce(sum(b) FILTER (WHERE s.idx_scan = 0 AND NOT i.indisunique
       AND NOT EXISTS (SELECT 1 FROM pg_constraint k WHERE k.conindid = i.indexrelid)), 0)::int8)
   FROM pg_stat_user_indexes s JOIN pg_index i USING (indexrelid)
   CROSS JOIN LATERAL (SELECT CASE WHEN s.relid = ANY ((SELECT ids FROM lk)::oid[]) THEN 0 ELSE pg_relation_size(s.indexrelid) END AS b) q),
 'states', (SELECT coalesce(json_object_agg(st, n), '{}') FROM (
   SELECT coalesce(state, 'bilinmiyor') AS st, count(*) AS n FROM pg_stat_activity WHERE backend_type = 'client backend' GROUP BY 1) a)
)::text
