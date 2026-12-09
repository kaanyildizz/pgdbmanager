SELECT c.oid, format('%I.%I', n.nspname, c.relname), c.relkind = 'p',
  coalesce((SELECT i.inhparent FROM pg_inherits i WHERE i.inhrelid = c.oid AND c.relispartition LIMIT 1), 0::oid),
  a.names, a.gen,
  ARRAY(SELECT a.attname::text FROM pg_index i CROSS JOIN LATERAL unnest(i.indkey::int2[]) WITH ORDINALITY k(n, o)
        JOIN pg_attribute a ON a.attrelid = i.indrelid AND a.attnum = k.n WHERE i.indrelid = c.oid AND i.indisprimary ORDER BY k.o),
  ARRAY(SELECT t.tgname::text FROM pg_trigger t WHERE t.tgrelid = c.oid AND NOT t.tgisinternal AND t.tgenabled <> 'D' AND t.tgtype & 8 <> 0),
  ARRAY(SELECT t.tgname::text FROM pg_trigger t WHERE t.tgrelid = c.oid AND NOT t.tgisinternal AND t.tgenabled <> 'D' AND t.tgtype & 16 <> 0),
  a.skip, a.types
FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
CROSS JOIN LATERAL (
  SELECT coalesce(array_agg(a.attname::text ORDER BY a.attnum), '{}') AS names,
    coalesce(array_agg(a.attname::text) FILTER (WHERE coalesce(to_jsonb(a)->>'attgenerated', '') <> ''), '{}') AS gen,
    coalesce(array_agg(a.attname::text) FILTER (WHERE y.typname IN ('geometry', 'geography', 'raster', 'topogeometry', 'bytea', 'tsvector')), '{}') AS skip,
    -- Type to cast user input to. Domains go to their base type. Types from outside pg_catalog give '':
    -- their casts can run code of other users, so we compare those as text.
    coalesce(array_agg(CASE WHEN y.typnamespace <> 'pg_catalog'::regnamespace THEN '' WHEN y.typname = 'bpchar' THEN 'bpchar'
      WHEN y.typname = 'bit' THEN format_type(y.oid, b.m) ELSE format_type(y.oid, NULL) END ORDER BY a.attnum), '{}') AS types
  FROM pg_attribute a
  CROSS JOIN LATERAL (
    WITH RECURSIVE d(t, m) AS (
      SELECT a.atttypid, a.atttypmod UNION ALL
      SELECT x.typbasetype, x.typtypmod FROM d JOIN pg_type x ON x.oid = d.t WHERE x.typtype = 'd')
    SELECT d.t, d.m FROM d JOIN pg_type x ON x.oid = d.t WHERE x.typtype <> 'd') b
  JOIN pg_type y ON y.oid = b.t
  WHERE a.attrelid = c.oid AND a.attnum > 0 AND NOT a.attisdropped) a
WHERE c.relkind IN ('r', 'p') AND n.nspname !~ '^pg_' AND n.nspname <> 'information_schema'
