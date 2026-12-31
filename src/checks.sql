-- @pg_version
SHOW server_version

-- @connection_activity
SELECT
    datname,
    state,
    COUNT(*) AS connection_count,
    MAX(now() - query_start) AS longest_running
FROM pg_stat_activity
WHERE datname = current_database()
GROUP BY datname, state
ORDER BY connection_count DESC

-- @disk_io
SELECT buffers_alloc, buffers_clean, buffers_backend, buffers_checkpoint
FROM pg_stat_bgwriter

-- @top_tables_by_rows
SELECT relname, n_live_tup, pg_total_relation_size(relid)
FROM pg_stat_user_tables
ORDER BY n_live_tup DESC
LIMIT 20

-- @top_tables_by_size
SELECT relname, n_live_tup, pg_total_relation_size(relid)
FROM pg_stat_user_tables
ORDER BY pg_total_relation_size DESC
LIMIT 20

-- @insert_count
SELECT
    query,
    calls AS total_inserts
FROM
    {stats}.pg_stat_statements
WHERE
    query LIKE 'INSERT%'
    AND dbid = (SELECT oid FROM pg_database WHERE datname = current_database())
ORDER BY
    total_inserts DESC
LIMIT 20

-- @multiple_btree
SELECT n.nspname,t.relname AS table_name,
       a.attname AS column_name,
       COUNT(c.oid) AS index_count
FROM pg_index i
JOIN pg_class c ON c.oid = i.indexrelid
JOIN pg_class t ON t.oid = i.indrelid
JOIN pg_attribute a ON a.attnum = ANY(i.indkey)
                     AND a.attrelid = t.oid
JOIN pg_am am ON am.oid = c.relam
JOIN pg_namespace n ON n.oid = t.relnamespace
WHERE am.amname = 'btree'
  AND n.nspname NOT LIKE 'pg_%'
  AND n.nspname <> 'information_schema'
GROUP BY n.nspname,t.relname, a.attname
HAVING COUNT(c.oid) > 1

-- @yedek_tables
SELECT table_name
FROM information_schema.tables
WHERE table_schema = 'public'
AND table_name ~* '.*_\d{2,}$'
AND table_name NOT LIKE '%_1000'
AND table_name NOT LIKE '%_100000'
AND table_name NOT LIKE '%_5000'

-- @constraints_on_poly
SELECT
    cl.relname AS table_name,
    att.attname AS column_name,
    COUNT(*) AS constraint_count
FROM
    pg_constraint AS pc
JOIN
    pg_class AS cl ON pc.conrelid = cl.oid
JOIN
    pg_attribute AS att ON att.attnum = ANY(pc.conkey) AND att.attrelid = cl.oid
WHERE
    pc.contype = 'c'
GROUP BY
    cl.relname, att.attname
HAVING
    COUNT(*) > 1
ORDER BY
    constraint_count DESC

-- @index_types
SELECT
    CASE
        WHEN indexdef ILIKE '% USING btree %' THEN 'btree'
        WHEN indexdef ILIKE '% USING hash %' THEN 'hash'
        WHEN indexdef ILIKE '% USING gist %' THEN 'gist'
        WHEN indexdef ILIKE '% USING gin %' THEN 'gin'
        WHEN indexdef ILIKE '% USING spgist %' THEN 'spgist'
        WHEN indexdef ILIKE '% USING brin %' THEN 'brin'
        ELSE 'other'
    END AS index_type,
    COUNT(*) AS index_count
FROM
    pg_indexes
WHERE
    schemaname NOT IN ('pg_catalog', 'information_schema')
GROUP BY
    index_type
ORDER BY
    index_count DESC

-- @index_usage_stats
SELECT
  relname,
  seq_tup_read,
  idx_tup_fetch,
  (seq_tup_read + idx_tup_fetch) AS total,
  CASE
    WHEN (seq_tup_read + idx_tup_fetch) = 0 THEN 0
    ELSE ROUND(100.0 * seq_tup_read / (seq_tup_read + idx_tup_fetch), 8)
  END AS seq_percent,
  CASE
    WHEN (seq_tup_read + idx_tup_fetch) = 0 THEN 0
    ELSE ROUND(100.0 * idx_tup_fetch / (seq_tup_read + idx_tup_fetch), 8)
  END AS idx_percent
FROM pg_stat_user_tables
ORDER BY seq_tup_read DESC

-- @txid_wraparound
-- Transaction ID wraparound yaşı: 2 milyara yaklaşan tablolar VT durma riski taşır.
-- En yaşlı (riskli) tablolar üstte.
SELECT
    n.nspname AS sema,
    c.relname AS tablo,
    age(c.relfrozenxid) AS xid_yasi,
    pg_size_pretty(pg_total_relation_size(c.oid)) AS boyut
FROM pg_class c
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE c.relkind IN ('r', 'm')
  AND n.nspname NOT IN ('pg_catalog', 'information_schema')
ORDER BY age(c.relfrozenxid) DESC
LIMIT 25

-- @invalid_indexes
-- Geçersiz indexler: CREATE INDEX CONCURRENTLY yarıda kalınca oluşur.
-- Sorgu planına girmez ama yer kaplar; DROP + yeniden oluşturulmalı.
SELECT
    n.nspname AS sema,
    t.relname AS tablo,
    i.relname AS index_adi,
    pg_size_pretty(pg_relation_size(i.oid)) AS index_boyutu
FROM pg_index x
JOIN pg_class i ON i.oid = x.indexrelid
JOIN pg_class t ON t.oid = x.indrelid
JOIN pg_namespace n ON n.oid = t.relnamespace
WHERE x.indisvalid = false
  AND n.nspname NOT IN ('pg_catalog', 'information_schema')
ORDER BY 1, 2, 3

-- @inactive_replication_slots
-- Replication slot durumu. active = false olan slot'lar WAL'ı süresiz biriktirip
-- diski doldurabilir; inaktif olanlar üstte gösterilir. (Yalnızca primary sunucu.)
SELECT
    slot_name AS slot_adi,
    slot_type AS tip,
    active AS aktif,
    pg_size_pretty(
        pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn)
    ) AS tutulan_wal
FROM pg_replication_slots
ORDER BY active ASC, slot_name

-- @dead_tuples
-- Ölü tuple oranı (bloat göstergesi). Yüksek oran = şişmiş tablo, yavaş tarama,
-- autovacuum'un yetişemediği anlamına gelebilir.
SELECT
    schemaname AS sema,
    relname AS tablo,
    n_live_tup AS canli_tuple,
    n_dead_tup AS olu_tuple,
    CASE WHEN n_live_tup + n_dead_tup > 0
         THEN round(100.0 * n_dead_tup / (n_live_tup + n_dead_tup), 1)
         ELSE 0 END AS olu_yuzde,
    pg_size_pretty(pg_total_relation_size(relid)) AS boyut
FROM pg_stat_user_tables
WHERE n_dead_tup > 0
ORDER BY n_dead_tup DESC
LIMIT 25

-- @vacuum_freshness
-- En uzun süredir vacuum/analyze görmemiş tablolar. Eski analyze → bayat istatistik
-- → kötü sorgu planı; eski vacuum → ölü tuple birikimi.
SELECT
    schemaname AS sema,
    relname AS tablo,
    n_dead_tup AS olu_tuple,
    last_vacuum,
    last_autovacuum,
    last_analyze,
    last_autoanalyze
FROM pg_stat_user_tables
ORDER BY GREATEST(
    COALESCE(last_vacuum,    TIMESTAMPTZ '1970-01-01'),
    COALESCE(last_autovacuum, TIMESTAMPTZ '1970-01-01')
) ASC
LIMIT 25

-- @idle_in_transaction
-- 'Idle in transaction' oturumlar: açık ama iş yapmayan transaction'lar kilit tutar
-- ve autovacuum'un ölü satırı temizlemesini engeller. Uzun süredir açık olanlar üstte.
SELECT
    pid,
    usename AS kullanici,
    state AS durum,
    now() - state_change AS suredir_bu_durumda,
    now() - xact_start AS islem_suresi,
    left(query, 100) AS son_sorgu
FROM pg_stat_activity
WHERE state IN ('idle in transaction', 'idle in transaction (aborted)')
ORDER BY xact_start ASC

-- @blocking_locks
-- Kilitler: hangi oturum hangisini bekletiyor. bekleyen_pid, engelleyen_pid
-- tarafından bloke ediliyor. En uzun bekleyen üstte.
SELECT
    bekleyen.pid                         AS bekleyen_pid,
    bekleyen.usename                     AS bekleyen_kullanici,
    now() - bekleyen.query_start         AS bekleme_suresi,
    left(bekleyen.query, 80)             AS bekleyen_sorgu,
    engelleyen.pid                       AS engelleyen_pid,
    engelleyen.usename                   AS engelleyen_kullanici,
    left(engelleyen.query, 80)           AS engelleyen_sorgu
FROM pg_stat_activity bekleyen
JOIN LATERAL unnest(pg_blocking_pids(bekleyen.pid)) AS engelleyen_pid ON true
JOIN pg_stat_activity engelleyen ON engelleyen.pid = engelleyen_pid
WHERE cardinality(pg_blocking_pids(bekleyen.pid)) > 0
ORDER BY bekleme_suresi DESC

-- @long_running_queries
-- 5 saniyeden uzun süredir çalışan aktif sorgular (anlık görüntü). Bu pencerenin
-- kendi sorgusu ve pg_stat_activity taramaları hariç tutulur.
SELECT
    pid,
    usename AS kullanici,
    now() - query_start AS sure,
    state AS durum,
    left(query, 120) AS sorgu
FROM pg_stat_activity
WHERE state = 'active'
  AND query_start IS NOT NULL
  AND now() - query_start > interval '5 seconds'
  AND pid <> pg_backend_pid()
  AND query NOT ILIKE '%pg_stat_activity%'
ORDER BY sure DESC

-- @connection_saturation
-- Bağlantı doygunluğu: aktif bağlantı / max_connections. %80+ ise bağlantı
-- havuzu/limit gözden geçirilmeli.
SELECT
    (SELECT count(*) FROM pg_stat_activity) AS aktif_baglanti,
    (SELECT setting::int FROM pg_settings WHERE name = 'max_connections') AS max_baglanti,
    round(
        100.0 * (SELECT count(*) FROM pg_stat_activity)
        / NULLIF((SELECT setting::int FROM pg_settings WHERE name = 'max_connections'), 0),
        1
    ) AS doluluk_yuzde


-- @postgis_version
SELECT {gis}.postgis_version()

-- @tune_settings
SELECT name, setting, unit, source, pending_restart FROM pg_settings
WHERE name IN ('shared_buffers','work_mem','maintenance_work_mem','effective_cache_size','random_page_cost',
 'max_connections','wal_buffers','checkpoint_completion_target','max_wal_size','autovacuum','max_parallel_workers_per_gather')
ORDER BY name

-- @disk_io_new
SELECT buffers_alloc, buffers_clean, num_timed, num_requested, buffers_written, write_time, sync_time
FROM pg_stat_bgwriter CROSS JOIN pg_stat_checkpointer

-- @object_counts
SELECT n.nspname AS schema,
 (SELECT count(*) FROM pg_class WHERE relnamespace=n.oid AND relkind IN ('r','p')) AS tables,
 (SELECT count(*) FROM pg_class WHERE relnamespace=n.oid AND relkind='v') AS views,
 (SELECT count(*) FROM pg_class WHERE relnamespace=n.oid AND relkind='m') AS materialized_views,
 (SELECT count(*) FROM pg_trigger t JOIN pg_class c ON c.oid=t.tgrelid WHERE c.relnamespace=n.oid AND NOT t.tgisinternal) AS triggers,
 (SELECT count(*) FROM pg_proc WHERE pronamespace=n.oid AND prorettype='trigger'::regtype) AS trigger_functions,
 (SELECT count(*) FROM pg_proc WHERE pronamespace=n.oid AND prorettype<>'trigger'::regtype AND prokind='f') AS functions
FROM pg_namespace n WHERE nspname !~ '^pg_' AND nspname <> 'information_schema'

-- @tables_without_pk
SELECT relid::regclass AS relation FROM pg_stat_user_tables t
WHERE NOT EXISTS (SELECT FROM pg_index WHERE indrelid=t.relid AND indisprimary)
AND EXISTS (SELECT FROM pg_class WHERE oid=t.relid AND relkind IN ('r','p'))

-- @pks_string
SELECT i.indrelid::regclass AS relation,a.attname FROM pg_index i
JOIN pg_attribute a ON a.attrelid=i.indrelid AND a.attnum=ANY(i.indkey)
JOIN pg_type t ON t.oid=a.atttypid
JOIN pg_stat_user_tables s ON s.relid=i.indrelid
WHERE i.indisprimary AND t.typcategory='S'

-- @tables_without_serial_pk
SELECT i.indrelid::regclass AS relation,a.attname FROM pg_index i
JOIN pg_attribute a ON a.attrelid=i.indrelid AND a.attnum=ANY(i.indkey)
JOIN pg_stat_user_tables s ON s.relid=i.indrelid
WHERE i.indisprimary AND pg_get_serial_sequence(i.indrelid::regclass::text,a.attname) IS NULL

-- @table_column_count
SELECT a.attrelid::regclass AS relation,count(*) AS columns FROM pg_attribute a
JOIN pg_stat_user_tables t ON t.relid=a.attrelid
WHERE a.attnum>0 AND NOT a.attisdropped GROUP BY 1 ORDER BY 2 DESC

-- @view_column_count
SELECT c.oid::regclass AS relation,count(*) AS columns FROM pg_class c JOIN pg_namespace n ON c.relnamespace=n.oid
JOIN pg_attribute a ON a.attrelid=c.oid AND a.attnum>0 AND NOT a.attisdropped
WHERE c.relkind='v' AND n.nspname !~ '^pg_' AND n.nspname<>'information_schema' GROUP BY 1 ORDER BY 2 DESC

-- @index_count
SELECT schemaname,tablename,count(*) AS indexes FROM pg_indexes
WHERE schemaname !~ '^pg_' AND schemaname<>'information_schema' GROUP BY 1,2 ORDER BY 3 DESC

-- @view_join_no_index
SELECT DISTINCT v.oid::regclass AS view_name,c.oid::regclass AS relation,a.attname,
 EXISTS(SELECT FROM pg_index i WHERE i.indrelid=c.oid AND i.indisvalid AND i.indkey[0]=a.attnum) AS indexed
FROM pg_rewrite r JOIN pg_class v ON v.oid=r.ev_class JOIN pg_namespace n ON n.oid=v.relnamespace
JOIN pg_depend d ON d.classid='pg_rewrite'::regclass AND d.objid=r.oid AND d.refclassid='pg_class'::regclass
JOIN pg_class c ON c.oid=d.refobjid AND c.oid<>v.oid
JOIN pg_attribute a ON a.attrelid=c.oid AND a.attnum=d.refobjsubid
WHERE v.relkind='v' AND n.nspname !~ '^pg_' AND n.nspname<>'information_schema'
AND pg_get_viewdef(v.oid) ~* '\mjoin\M'

-- @geometry_tables
SELECT f_table_schema,f_table_name,f_geometry_column,type,srid FROM {gis}.geometry_columns ORDER BY 1,2,3

-- @geom_no_gist
SELECT g.f_table_schema,g.f_table_name,g.f_geometry_column FROM {gis}.geometry_columns g
JOIN pg_namespace n ON n.nspname=g.f_table_schema JOIN pg_class c ON c.relnamespace=n.oid AND c.relname=g.f_table_name
JOIN pg_attribute a ON a.attrelid=c.oid AND a.attname=g.f_geometry_column
WHERE c.relkind IN ('r','m','p') AND NOT EXISTS (
 SELECT FROM pg_index i JOIN pg_class ix ON ix.oid=i.indexrelid JOIN pg_am am ON am.oid=ix.relam
 WHERE i.indrelid=c.oid AND i.indisvalid AND am.amname='gist' AND a.attnum=ANY(i.indkey))

-- @slow_queries
SELECT query,calls,{mean} AS mean_ms FROM {stats}.pg_stat_statements
WHERE dbid=(SELECT oid FROM pg_database WHERE datname=current_database())
AND query NOT LIKE '%pg_stat%' ORDER BY mean_ms DESC LIMIT 20

-- @view_exec_times
SELECT v.schemaname,v.viewname,s.calls,s.{mean} AS mean_ms,s.query
FROM pg_views v JOIN {stats}.pg_stat_statements s
ON s.dbid=(SELECT oid FROM pg_database WHERE datname=current_database())
AND position(lower(v.viewname) in lower(s.query))>0
WHERE v.schemaname !~ '^pg_' AND v.schemaname<>'information_schema' ORDER BY mean_ms DESC

-- @unqueried_views
SELECT schemaname,viewname FROM pg_views v
WHERE schemaname !~ '^pg_' AND schemaname<>'information_schema'
AND NOT EXISTS (SELECT FROM {stats}.pg_stat_statements s
 WHERE dbid=(SELECT oid FROM pg_database WHERE datname=current_database())
 AND position(lower(v.viewname) in lower(s.query))>0)

-- @health_summary
WITH metrics AS (
 SELECT 'Geçersiz indeks' AS finding,count(*) AS total,'Kritik' AS severity,'İndeksleri inceleyin' AS action FROM pg_index WHERE NOT indisvalid
 UNION ALL SELECT 'Ölü kayıt oranı > %20',count(*),'Uyarı','Autovacuum ayarlarını inceleyin' FROM pg_stat_user_tables WHERE n_dead_tup>0.2*(n_live_tup+n_dead_tup)
 UNION ALL SELECT 'Kilit bekleyen oturum',count(*),'Uyarı','Engelleyen işlemleri inceleyin' FROM pg_stat_activity WHERE cardinality(pg_blocking_pids(pid))>0
 UNION ALL SELECT 'XID yaşı > 1 milyar',count(*),'Kritik','VACUUM geçmişini inceleyin' FROM pg_class WHERE relkind IN ('r','m') AND age(relfrozenxid)>1000000000
 UNION ALL SELECT 'Etkin olmayan slot',count(*),'Uyarı','WAL birikimini kontrol edin' FROM pg_replication_slots WHERE NOT active
 UNION ALL SELECT 'Bağlantı kullanımı ≥ %80', (count(*)>=current_setting('max_connections')::int*0.8)::int,'Uyarı','Bağlantı havuzunu inceleyin' FROM pg_stat_activity WHERE backend_type='client backend'
)
SELECT finding,total,CASE WHEN total>0 THEN severity ELSE '—' END AS severity,
 CASE WHEN total>0 THEN action END AS action FROM metrics
