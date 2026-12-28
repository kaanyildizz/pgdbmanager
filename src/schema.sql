-- No file size function here (pg_database_size, pg_total_relation_size): they stat every file, tens of seconds on a big database.
SELECT json_build_object(
 'db', current_database(),
 'version', current_setting('server_version'),
 -- estimate from the catalog (pages as of the last VACUUM / ANALYZE)
 'size', '~' || pg_size_pretty((SELECT sum(relpages)::int8 FROM pg_class) * current_setting('block_size')::int8),
 'dbs', (SELECT json_agg(datname ORDER BY datname) FROM pg_database WHERE datallowconn AND NOT datistemplate),
 'tables', (SELECT coalesce(json_agg(t ORDER BY t.schema, t.name), '[]') FROM (
   SELECT c.oid::int8 AS oid, n.nspname AS schema, c.relname AS name, obj_description(c.oid, 'pg_class') AS comment,
     s.rows,
     (SELECT coalesce(json_agg(json_build_object(
         'n', a.attname, 't', format_type(a.atttypid, a.atttypmod), 'nn', a.attnotnull,
         'c', col_description(c.oid, a.attnum), 'pk', a.attnum = ANY (pk.cols)
       ) ORDER BY a.attnum), '[]')
      FROM pg_attribute a
      WHERE a.attrelid = c.oid AND a.attnum > 0 AND NOT a.attisdropped) AS cols
   FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
   -- key columns, read once for the table
   CROSS JOIN LATERAL (SELECT coalesce((SELECT i.indkey::int2[] FROM pg_index i WHERE i.indrelid = c.oid AND i.indisprimary), '{}') AS cols) pk
   -- Row estimate; NULL if the table was never analyzed. PG14+ says so with -1. Older versions say 0, the same
   -- as for an empty table: there an empty one counts only if the counters remember an ANALYZE or a VACUUM.
   CROSS JOIN LATERAL (
     SELECT CASE WHEN c.relkind = 'r' THEN (
       SELECT c.reltuples::int8 WHERE c.reltuples > 0 OR c.reltuples = 0 AND (c.relpages > 0 OR current_setting('server_version_num')::int >= 140000
         OR num_nonnulls(pg_stat_get_last_analyze_time(c.oid), pg_stat_get_last_autoanalyze_time(c.oid), pg_stat_get_last_vacuum_time(c.oid), pg_stat_get_last_autovacuum_time(c.oid)) > 0)
     ) ELSE (
       -- partitioned table: add up its parts
       WITH RECURSIVE x AS (
         SELECT c.oid AS id UNION ALL
         SELECT i.inhrelid FROM pg_inherits i JOIN x ON i.inhparent = x.id)
       SELECT sum(k.reltuples)::int8 FROM x JOIN pg_class k ON k.oid = x.id
       WHERE k.relkind <> 'p' AND (k.reltuples > 0 OR k.reltuples = 0 AND (k.relpages > 0 OR current_setting('server_version_num')::int >= 140000
         OR num_nonnulls(pg_stat_get_last_analyze_time(k.oid), pg_stat_get_last_autoanalyze_time(k.oid), pg_stat_get_last_vacuum_time(k.oid), pg_stat_get_last_autovacuum_time(k.oid)) > 0))
     ) END AS rows) s
   WHERE c.relkind IN ('r', 'p') AND NOT c.relispartition
     AND n.nspname !~ '^pg_' AND n.nspname <> 'information_schema') t),
 'indexes', (SELECT coalesce(json_agg(json_build_object('oid',i.indrelid::int8,'method',m.amname,
     'keys',ARRAY(SELECT a.attname FROM unnest(i.indkey) WITH ORDINALITY k(num,pos)
       LEFT JOIN pg_attribute a ON a.attrelid=i.indrelid AND a.attnum=k.num WHERE k.pos<=cardinality(i.indclass::oid[]) ORDER BY k.pos))), '[]')
   FROM pg_index i JOIN pg_class ix ON ix.oid=i.indexrelid JOIN pg_am m ON m.oid=ix.relam
   JOIN pg_class rel ON rel.oid=i.indrelid JOIN pg_namespace ns ON ns.oid=rel.relnamespace
   WHERE i.indisvalid AND i.indisready AND i.indpred IS NULL AND ns.nspname !~ '^pg_' AND ns.nspname<>'information_schema'),
 'spatial', (WITH RECURSIVE spatial_types(oid) AS (
     SELECT t.oid FROM pg_type t JOIN pg_depend d ON d.classid='pg_type'::regclass AND d.objid=t.oid AND d.deptype='e'
       JOIN pg_extension e ON d.refclassid='pg_extension'::regclass AND e.oid=d.refobjid
       WHERE e.extname='postgis' AND t.typname IN ('geometry','geography')
     UNION ALL SELECT t.oid FROM pg_type t JOIN spatial_types base ON t.typbasetype=base.oid)
   SELECT coalesce(json_agg(json_build_object('oid',c.oid::int8,'schema',n.nspname,'table',c.relname,'col',a.attname)
     ORDER BY n.nspname,c.relname,a.attnum),'[]') FROM pg_attribute a
     JOIN pg_class c ON c.oid=a.attrelid JOIN pg_namespace n ON n.oid=c.relnamespace
     -- no PostGIS: the columns are not read at all
     WHERE EXISTS (SELECT 1 FROM spatial_types) AND a.atttypid = ANY (ARRAY(SELECT t.oid FROM spatial_types t)) AND a.attnum>0 AND NOT a.attisdropped AND c.relkind IN ('r','p','m') AND NOT c.relispartition AND n.nspname !~ '^pg_' AND n.nspname<>'information_schema'),
 'fks', (SELECT coalesce(json_agg(f ORDER BY f.name), '[]') FROM (
   SELECT k.conname AS name, k.conrelid::int8 AS child, k.confrelid::int8 AS parent, k.confdeltype AS act,
     -- SET NULL on a NOT NULL column, or SET DEFAULT on one with no default: the delete fails, so it blocks
     k.confdeltype IN ('n', 'd') AND EXISTS (SELECT 1 FROM unnest(k.conkey) u(n) JOIN pg_attribute a ON a.attrelid = k.conrelid AND a.attnum = u.n WHERE a.attnotnull
       AND (k.confdeltype = 'n' OR NOT a.atthasdef)
       AND (coalesce(jsonb_typeof(to_jsonb(k)->'confdelsetcols'), 'null') <> 'array' OR to_jsonb(k)->'confdelsetcols' @> to_jsonb(a.attnum))) AS bad,
     -- one to one: a plain unique index on exactly the FK columns. indclass has one entry per key column (indnkeyatts: PG11+)
     EXISTS (SELECT 1 FROM pg_index i WHERE i.indrelid = k.conrelid AND i.indisunique AND i.indisvalid AND i.indpred IS NULL AND i.indexprs IS NULL
       AND (i.indkey::int2[])[0:cardinality(i.indclass::oid[]) - 1] @> k.conkey AND (i.indkey::int2[])[0:cardinality(i.indclass::oid[]) - 1] <@ k.conkey) AS uq,
     -- optional: a child row may point to no parent
     ch.opt, ch.cc,
     ARRAY(SELECT (SELECT a.attname FROM pg_attribute a WHERE a.attrelid = k.confrelid AND a.attnum = u.n) FROM unnest(k.confkey) WITH ORDINALITY u(n, o) ORDER BY o) AS pc
   FROM pg_constraint k
   -- columns of the child side, each found by its number
   CROSS JOIN LATERAL (
     SELECT coalesce(bool_or(NOT a.attnotnull), false) AS opt, coalesce(array_agg(a.attname ORDER BY u.o), '{}') AS cc
     FROM unnest(k.conkey) WITH ORDINALITY u(n, o) CROSS JOIN LATERAL (SELECT x.attname, x.attnotnull FROM pg_attribute x WHERE x.attrelid = k.conrelid AND x.attnum = u.n) a) ch
   -- the copy of a key on each partition is left out (conparentid: PG11+)
   WHERE k.contype = 'f' AND coalesce(to_jsonb(k)->>'conparentid', '0') = '0') f),
 -- views and the tables (or views) they read from. Extension views are left out.
 'views', (SELECT coalesce(json_agg(v ORDER BY v.schema, v.name), '[]') FROM (
   SELECT c.oid::int8 AS oid, n.nspname AS schema, c.relname AS name, c.relkind = 'm' AS mat, obj_description(c.oid, 'pg_class') AS comment,
     (SELECT coalesce(json_agg(json_build_object('n', a.attname, 't', format_type(a.atttypid, a.atttypmod)) ORDER BY a.attnum), '[]')
      FROM pg_attribute a WHERE a.attrelid = c.oid AND a.attnum > 0 AND NOT a.attisdropped) AS cols,
     (SELECT coalesce(json_agg(DISTINCT jsonb_build_array(d.refobjid::int8,a.attname)), '[]')
      FROM pg_rewrite w JOIN pg_depend d ON d.classid='pg_rewrite'::regclass AND d.objid=w.oid AND d.refclassid='pg_class'::regclass
      JOIN pg_attribute a ON a.attrelid=d.refobjid AND a.attnum=d.refobjsubid
      WHERE w.ev_class=c.oid AND d.refobjid<>c.oid AND d.refobjsubid>0) AS input_cols,
     (SELECT coalesce(json_agg(json_build_array(output.attname,source.attrelid::int8,source.attname)), '[]')
      FROM pg_rewrite w CROSS JOIN LATERAL regexp_matches(w.ev_action::text,
        ':resno ([0-9]+) :resname [^{}]*? :ressortgroupref [0-9]+ :resorigtbl ([0-9]+) :resorigcol ([0-9]+) :resjunk false', 'g') AS m(parts)
      JOIN pg_attribute source ON source.attrelid=m.parts[2]::oid AND source.attnum=m.parts[3]::int
      JOIN pg_attribute output ON output.attrelid=c.oid AND output.attnum=m.parts[1]::int
      WHERE w.ev_class=c.oid AND w.rulename='_RETURN') AS projections,
     ARRAY(SELECT DISTINCT d.refobjid::int8 FROM pg_rewrite w
       JOIN pg_depend d ON d.classid = 'pg_rewrite'::regclass AND d.objid = w.oid AND d.refclassid = 'pg_class'::regclass AND d.deptype = 'n'
       WHERE w.ev_class = c.oid AND d.refobjid <> c.oid) AS deps
   FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
   WHERE c.relkind IN ('v', 'm') AND n.nspname !~ '^pg_' AND n.nspname <> 'information_schema'
     AND NOT EXISTS (SELECT 1 FROM pg_depend d WHERE d.classid = 'pg_class'::regclass AND d.objid = c.oid AND d.deptype = 'e')) v)
)::text
