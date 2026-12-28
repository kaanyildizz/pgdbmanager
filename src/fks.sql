SELECT k.conname::text, k.conrelid, k.confrelid, k.confdeltype::text,
  ARRAY(SELECT a.attname::text FROM unnest(k.conkey) WITH ORDINALITY u(n, o) JOIN pg_attribute a ON a.attrelid = k.conrelid AND a.attnum = u.n ORDER BY o),
  ARRAY(SELECT a.attname::text FROM unnest(k.confkey) WITH ORDINALITY u(n, o) JOIN pg_attribute a ON a.attrelid = k.confrelid AND a.attnum = u.n ORDER BY o),
  s.cols, s.nn,
  ARRAY(SELECT format('OPERATOR(%I.%s)', n.nspname, p.oprname) FROM unnest(k.conpfeqop) WITH ORDINALITY u(x, o)
        JOIN pg_operator p ON p.oid = u.x JOIN pg_namespace n ON n.oid = p.oprnamespace ORDER BY o)
FROM pg_constraint k
-- columns that SET NULL / SET DEFAULT touches (PG15+ may list only some)
CROSS JOIN LATERAL (
  -- SET NULL fails on a NOT NULL column; SET DEFAULT fails on one that has no default to fall back to
  SELECT array_agg(a.attname::text) AS cols, bool_or(a.attnotnull AND (k.confdeltype = 'n' OR NOT a.atthasdef)) AS nn FROM pg_attribute a
  WHERE a.attrelid = k.conrelid AND a.attnum = ANY (k.conkey)
    AND (coalesce(jsonb_typeof(to_jsonb(k)->'confdelsetcols'), 'null') <> 'array' OR to_jsonb(k)->'confdelsetcols' @> to_jsonb(a.attnum))) s
WHERE k.contype = 'f' AND coalesce(to_jsonb(k)->>'conparentid', '0') = '0'
ORDER BY k.conname
