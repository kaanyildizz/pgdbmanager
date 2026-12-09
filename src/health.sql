-- lk: tables under a heavy lock (ALTER, VACUUM FULL). Size and expression functions would wait there, so skip them.
WITH lk AS (SELECT ARRAY(
  SELECT l.relation FROM pg_locks l WHERE l.mode = 'AccessExclusiveLock' AND l.relation IS NOT NULL
  UNION SELECT i.indrelid FROM pg_locks l JOIN pg_index i ON i.indexrelid = l.relation WHERE l.mode = 'AccessExclusiveLock') AS ids),
u AS (SELECT oid FROM pg_namespace WHERE nspname !~ '^pg_' AND nspname <> 'information_schema'),
ix AS (
  SELECT i.*, format('%I.%I', n.nspname, c.relname) AS iname, i.indrelid::regclass::text AS tname, c.relam,
    EXISTS (SELECT 1 FROM pg_constraint k WHERE k.conindid = i.indexrelid) AS backed,
    CASE WHEN i.indrelid = ANY ((SELECT ids FROM lk)::oid[]) THEN 0 ELSE pg_relation_size(i.indexrelid) END AS bytes, c.relispartition AS part
  FROM pg_index i JOIN pg_class c ON c.oid = i.indexrelid JOIN pg_namespace n ON n.oid = c.relnamespace
  WHERE c.relnamespace IN (SELECT oid FROM u))
SELECT json_build_object(
 'fk_noindex', (SELECT coalesce(json_agg(json_build_object('table', k.conrelid::regclass::text, 'info', k.conname || ' → ' || k.confrelid::regclass::text,
     'sql', format('CREATE INDEX %sON %s (%s);', CASE WHEN c.relkind = 'p' THEN '' ELSE 'CONCURRENTLY ' END, k.conrelid::regclass,
       (SELECT string_agg(quote_ident(a.attname), ', ' ORDER BY o) FROM unnest(k.conkey) WITH ORDINALITY q(n, o) JOIN pg_attribute a ON a.attrelid = k.conrelid AND a.attnum = q.n)))
     ORDER BY c.relpages DESC), '[]')
   FROM pg_constraint k JOIN pg_class c ON c.oid = k.conrelid
   WHERE k.contype = 'f' AND coalesce(to_jsonb(k)->>'conparentid', '0') = '0' AND NOT EXISTS (
     SELECT 1 FROM pg_index i WHERE i.indrelid = k.conrelid AND i.indisvalid
       AND (i.indpred IS NULL OR CASE WHEN i.indrelid = ANY ((SELECT ids FROM lk)::oid[]) THEN false ELSE pg_get_expr(i.indpred, i.indrelid) ~ '^\("?\w+"? IS NOT NULL\)$' END)
       AND (i.indkey::int2[])[0:cardinality(k.conkey) - 1] @> k.conkey)),
 'no_pk', (SELECT coalesce(json_agg(json_build_object('table', c.oid::regclass::text, 'info', CASE WHEN c.oid = ANY ((SELECT ids FROM lk)::oid[]) THEN 'kilitli' ELSE pg_size_pretty(pg_total_relation_size(c.oid)) END) ORDER BY c.oid::regclass::text), '[]')
   FROM pg_class c WHERE c.relkind IN ('r', 'p') AND NOT c.relispartition AND c.relnamespace IN (SELECT oid FROM u)
     AND NOT EXISTS (SELECT 1 FROM pg_index i WHERE i.indrelid = c.oid AND i.indisprimary)),
 'dup', (SELECT coalesce(json_agg(json_build_object('table', d.tname, 'info', array_to_string(d.names, ' = '),
     'sql', CASE WHEN NOT d.backed[cardinality(d.backed)] THEN 'DROP INDEX CONCURRENTLY ' || d.names[cardinality(d.names)] || ';' END)), '[]')
   FROM (SELECT tname, array_agg(iname ORDER BY backed DESC, indisunique DESC, iname) AS names,
       array_agg(backed ORDER BY backed DESC, indisunique DESC, iname) AS backed
     FROM ix WHERE NOT part AND indisvalid
     GROUP BY tname, indrelid, relam, indkey::text, indclass::text, indcollation::text, indoption::text, indexprs::text, indpred::text
     HAVING count(*) > 1) d),
 'unused', (SELECT coalesce(json_agg(json_build_object('table', tname, 'info', iname || ' (' || pg_size_pretty(bytes) || ')') ORDER BY bytes DESC), '[]')
   FROM ix JOIN pg_stat_user_indexes s USING (indexrelid) WHERE s.idx_scan = 0 AND NOT indisunique AND NOT backed AND NOT part AND bytes > 65536),
 'seq', (SELECT coalesce(json_agg(json_build_object('table', format('%I.%I', schemaname, sequencename),
     'info', '%' || round(100.0 * last_value / max_value, 1) || ' dolu (' || last_value || ' / ' || max_value || ')') ORDER BY last_value::numeric / max_value DESC), '[]')
   FROM pg_sequences WHERE increment_by > 0 AND NOT cycle AND last_value > max_value * 0.5),
 'invalid', (SELECT coalesce(json_agg(json_build_object('table', t, 'info', i, 'sql', s)), '[]') FROM (
   SELECT conrelid::regclass::text t, conname || ' (NOT VALID)' i, format('ALTER TABLE %s VALIDATE CONSTRAINT %I;', conrelid::regclass, conname) s
     FROM pg_constraint WHERE NOT convalidated AND conrelid <> 0 AND connamespace IN (SELECT oid FROM u)
   UNION ALL SELECT tname, iname || ' (bozuk indeks)', 'REINDEX INDEX CONCURRENTLY ' || iname || ';' FROM ix WHERE NOT indisvalid AND NOT part) z)
)::text
