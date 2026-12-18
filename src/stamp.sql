-- Fingerprint of the catalogs rels.sql and fks.sql read: row count and sum of row versions (xmin).
-- DDL inserts, deletes or writes a new version of a row in one of them, which changes the pair;
-- VACUUM and ANALYZE update pg_class in place and do not. Read in the same snapshot as the
-- queries it stands for, so a kept list is never older than the data it is used with.
-- Temporary tables are left out: they are never listed, and another session making one
-- (this tool's own import does) must not throw the kept lists away.
SELECT concat_ws('/',
  (SELECT count(*) || ':' || coalesce(sum(xmin::text::int8), 0) FROM pg_class WHERE relpersistence <> 't'),
  (SELECT count(*) || ':' || coalesce(sum(xmin::text::int8), 0) FROM pg_attribute a WHERE attnum > 0
     AND NOT EXISTS (SELECT 1 FROM pg_class c WHERE c.oid = a.attrelid AND c.relpersistence = 't')),
  (SELECT count(*) || ':' || coalesce(sum(xmin::text::int8), 0) FROM pg_constraint),
  (SELECT count(*) || ':' || coalesce(sum(xmin::text::int8), 0) FROM pg_inherits),
  (SELECT count(*) || ':' || coalesce(sum(xmin::text::int8), 0) FROM pg_namespace),
  (SELECT count(*) || ':' || coalesce(sum(xmin::text::int8), 0) FROM pg_trigger),
  (SELECT count(*) || ':' || coalesce(sum(xmin::text::int8), 0) FROM pg_index),
  (SELECT count(*) || ':' || coalesce(sum(xmin::text::int8), 0) FROM pg_type WHERE typtype = 'd'))
