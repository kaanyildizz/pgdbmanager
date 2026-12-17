-- Fingerprint of the catalogs rels.sql and fks.sql read: row count and sum of row versions (xmin).
-- DDL inserts, deletes or writes a new version of a row in one of them, which changes the pair;
-- VACUUM and ANALYZE update pg_class in place and do not. Read in the same snapshot as the
-- queries it stands for, so a kept list is never older than the data it is used with.
SELECT concat_ws('/',
  (SELECT count(*) || ':' || coalesce(sum(xmin::text::int8), 0) FROM pg_class),
  (SELECT count(*) || ':' || coalesce(sum(xmin::text::int8), 0) FROM pg_attribute WHERE attnum > 0),
  (SELECT count(*) || ':' || coalesce(sum(xmin::text::int8), 0) FROM pg_constraint),
  (SELECT count(*) || ':' || coalesce(sum(xmin::text::int8), 0) FROM pg_inherits),
  (SELECT count(*) || ':' || coalesce(sum(xmin::text::int8), 0) FROM pg_namespace),
  (SELECT count(*) || ':' || coalesce(sum(xmin::text::int8), 0) FROM pg_trigger),
  (SELECT count(*) || ':' || coalesce(sum(xmin::text::int8), 0) FROM pg_index),
  (SELECT count(*) || ':' || coalesce(sum(xmin::text::int8), 0) FROM pg_type WHERE typtype = 'd'))
