-- Flat list of [kind, name, definition]. Two lists make a diff. Extension objects are left out.
WITH u AS (SELECT oid, nspname FROM pg_namespace WHERE nspname !~ '^pg_' AND nspname <> 'information_schema'),
r AS (SELECT c.*, format('%I.%I', u.nspname, c.relname) AS fn FROM pg_class c JOIN u ON u.oid = c.relnamespace
  WHERE NOT EXISTS (SELECT 1 FROM pg_depend d WHERE d.classid = 'pg_class'::regclass AND d.objid = c.oid AND d.deptype = 'e'))
SELECT coalesce(json_agg(json_build_array(k, n, d) ORDER BY k, n), '[]')::text FROM (
  SELECT 'Tablo' k, fn n, CASE relkind WHEN 'p' THEN 'bölümlü' ELSE 'tablo' END d FROM r WHERE relkind IN ('r', 'p')
  UNION ALL
  SELECT 'Kolon', fn || '.' || quote_ident(a.attname), format_type(a.atttypid, a.atttypmod) || CASE WHEN a.attnotnull THEN ' NOT NULL' ELSE '' END || coalesce(' DEFAULT ' || pg_get_expr(f.adbin, f.adrelid), '')
    FROM r JOIN pg_attribute a ON a.attrelid = r.oid AND a.attnum > 0 AND NOT a.attisdropped LEFT JOIN pg_attrdef f ON f.adrelid = a.attrelid AND f.adnum = a.attnum WHERE relkind IN ('r', 'p')
  UNION ALL
  SELECT 'Kural', fn || '.' || quote_ident(k.conname), pg_get_constraintdef(k.oid) FROM r JOIN pg_constraint k ON k.conrelid = r.oid WHERE k.contype IN ('p', 'u', 'f', 'c', 'x')
  UNION ALL
  SELECT 'İndeks', fn || '.' || quote_ident(i.indexrelid::regclass::text), pg_get_indexdef(i.indexrelid) FROM r JOIN pg_index i ON i.indrelid = r.oid
    WHERE NOT EXISTS (SELECT 1 FROM pg_constraint k WHERE k.conindid = i.indexrelid AND k.contype IN ('p', 'u', 'x'))
  UNION ALL
  SELECT CASE WHEN relkind='m' THEN 'Materialized View' ELSE 'View' END, fn, pg_get_viewdef(oid) FROM r WHERE relkind IN ('v', 'm')
  UNION ALL
  SELECT 'Tetikleyici', fn || '.' || quote_ident(t.tgname), pg_get_triggerdef(t.oid) FROM r JOIN pg_trigger t ON t.tgrelid = r.oid WHERE NOT t.tgisinternal
  UNION ALL
  SELECT 'Fonksiyon', format('%I.%I(%s)', u.nspname, p.proname, pg_get_function_identity_arguments(p.oid)), pg_get_functiondef(p.oid)
    FROM pg_proc p JOIN u ON u.oid = p.pronamespace WHERE p.prokind IN ('f', 'p')
      AND NOT EXISTS (SELECT 1 FROM pg_depend d WHERE d.classid = 'pg_proc'::regclass AND d.objid = p.oid AND d.deptype = 'e')
) z
