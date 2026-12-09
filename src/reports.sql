-- Each report: "-- @group|title|note", then one query.
-- @canli|Kim kimi bekletiyor|Kilit yüzünden bekleyen oturum ve onu tutan oturum.
SELECT a.pid AS "Bekleyen", date_trunc('second', now() - a.query_start) AS "Süre", left(a.query, 150) AS "Bekleyen sorgu",
  b.pid AS "Tutan", b.usename AS "Tutan kullanıcı", b.state AS "Durum", left(b.query, 150) AS "Tutanın son sorgusu",
  format('SELECT pg_terminate_backend(%s);', b.pid) AS "Kesmek için"
FROM pg_stat_activity a CROSS JOIN LATERAL unnest(pg_blocking_pids(a.pid)) x JOIN pg_stat_activity b ON b.pid = x ORDER BY a.query_start
-- @canli|Açık unutulan işlemler|5 dakikadan uzun süren işlem. Kilit tutar, VACUUM'u durdurur.
SELECT pid AS "PID", datname AS "DB", usename AS "Kullanıcı", application_name AS "Uygulama", state AS "Durum",
  date_trunc('second', now() - xact_start) AS "Süre", left(query, 150) AS "Son sorgu"
FROM pg_stat_activity WHERE xact_start < now() - interval '5 min' AND backend_type = 'client backend' ORDER BY xact_start
-- @canli|Oturumlar|Sunucuya bağlı herkes.|i
SELECT pid AS "PID", datname AS "DB", usename AS "Kullanıcı", application_name AS "Uygulama", client_addr AS "Adres", state AS "Durum",
  wait_event AS "Bekleme", date_trunc('second', now() - state_change) AS "Süredir", left(query, 150) AS "Son sorgu"
FROM pg_stat_activity WHERE backend_type = 'client backend' AND pid <> pg_backend_pid() ORDER BY state = 'active' DESC, state_change DESC LIMIT 200
-- @canli|Süren VACUUM||i
SELECT p.pid AS "PID", p.datname AS "DB", p.relid::regclass AS "Tablo", p.phase AS "Aşama",
  round(100.0 * p.heap_blks_scanned / nullif(p.heap_blks_total, 0), 1) AS "% okundu"
FROM pg_stat_progress_vacuum p
-- @canli|Replikasyon|Yedek sunucular ve gerideki veri.|i
SELECT application_name AS "Yedek", client_addr AS "Adres", state AS "Durum", sync_state AS "Eşleme",
  CASE WHEN NOT pg_is_in_recovery() THEN pg_size_pretty(pg_wal_lsn_diff(pg_current_wal_lsn(), replay_lsn)) END AS "Geride"
FROM pg_stat_replication
-- @canli|Boşta replikasyon slotu|Kimse okumuyor ama WAL biriktirir. Disk dolabilir.
SELECT slot_name AS "Slot", slot_type AS "Tür", CASE WHEN NOT pg_is_in_recovery() THEN pg_size_pretty(pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn)) END AS "Biriken WAL"
FROM pg_replication_slots WHERE NOT active
-- @perf|Genel durum|Bellekten okuma %99 altıysa RAM ya da indeks az olabilir.|i
SELECT (SELECT count(*) FROM pg_stat_activity WHERE backend_type = 'client backend') || ' / ' || current_setting('max_connections') AS "Bağlantı",
  round(100.0 * blks_hit / nullif(blks_hit + blks_read, 0), 2) AS "Bellekten okuma %", xact_commit AS "Commit", xact_rollback AS "Rollback",
  deadlocks AS "Deadlock", pg_size_pretty(temp_bytes) AS "Diske taşan", date_trunc('second', stats_reset) AS "Sayaç başı", date_trunc('second', now() - pg_postmaster_start_time()) AS "Açık kalma"
FROM pg_stat_database WHERE datname = current_database()
-- @perf|En çok süre yiyen sorgular|pg_stat_statements eklentisi gerekir: shared_preload_libraries ayarına ekle, yeniden başlat, CREATE EXTENSION çalıştır.|i
SELECT round(total_exec_time::numeric / 1000, 1) AS "Toplam sn", calls AS "Çağrı", round(mean_exec_time::numeric, 2) AS "Ort. ms", rows AS "Satır",
  round(100 * total_exec_time::numeric / nullif(sum(total_exec_time::numeric) OVER (), 0), 1) AS "Pay %", left(query, 400) AS "Sorgu"
FROM {pgss}.pg_stat_statements WHERE dbid = (SELECT oid FROM pg_database WHERE datname = current_database()) ORDER BY total_exec_time DESC LIMIT 25
-- @perf|Baştan sona taranan tablolar|Çok satırlı tablo sık sık tümüyle okunuyor. İndeks eksik olabilir.
SELECT relid::regclass AS "Tablo", n_live_tup AS "Kayıt ~", seq_scan AS "Tam tarama", seq_tup_read AS "Okunan satır", coalesce(idx_scan, 0) AS "İndeks okuma"
FROM pg_stat_user_tables WHERE n_live_tup > 10000 AND seq_scan > 10 AND seq_tup_read / seq_scan > 5000 ORDER BY seq_tup_read DESC LIMIT 25
-- @perf|En büyük tablolar||i
SELECT relid::regclass AS "Tablo", pg_size_pretty(pg_total_relation_size(relid)) AS "Toplam", pg_size_pretty(pg_table_size(relid)) AS "Veri",
  pg_size_pretty(pg_indexes_size(relid)) AS "İndeks", n_live_tup AS "Kayıt ~"
FROM pg_stat_user_tables WHERE relid NOT IN (SELECT l.relation FROM pg_locks l WHERE l.mode = 'AccessExclusiveLock' AND l.relation IS NOT NULL
  UNION SELECT i.indrelid FROM pg_locks l JOIN pg_index i ON i.indexrelid = l.relation WHERE l.mode = 'AccessExclusiveLock')
ORDER BY pg_total_relation_size(relid) DESC LIMIT 25
-- @bakim|Ölü kaydı çok tablolar|Yer yer, sorguyu yavaşlatır. VACUUM temizler.
SELECT relid::regclass AS "Tablo", n_live_tup AS "Canlı", n_dead_tup AS "Ölü", round(100.0 * n_dead_tup / nullif(n_live_tup + n_dead_tup, 0), 1) AS "Ölü %",
  date_trunc('second', greatest(last_vacuum, last_autovacuum)) AS "Son VACUUM", format('VACUUM (ANALYZE) %s;', relid::regclass) AS "Öneri"
FROM pg_stat_user_tables WHERE n_dead_tup > 1000 AND n_dead_tup > n_live_tup * 0.1 ORDER BY n_dead_tup DESC LIMIT 25
-- @bakim|Eski istatistik|Planlayıcı yanlış tahmin yapar, yavaş plan seçer.
SELECT relid::regclass AS "Tablo", n_live_tup AS "Kayıt ~", n_mod_since_analyze AS "Değişen", date_trunc('second', greatest(last_analyze, last_autoanalyze)) AS "Son ANALYZE", format('ANALYZE %s;', relid::regclass) AS "Öneri"
FROM pg_stat_user_tables WHERE n_mod_since_analyze > 1000 AND n_mod_since_analyze > n_live_tup * 0.2 ORDER BY n_mod_since_analyze DESC LIMIT 25
-- @bakim|İşlem numarası yaşı|%100 olursa sunucu yazmayı durdurur. %50 üstü ciddi.|i
SELECT datname AS "DB", age(datfrozenxid) AS "Yaş", round(100.0 * age(datfrozenxid) / 2146483647, 1) AS "% dolu" FROM pg_database ORDER BY 2 DESC
-- @bakim|Güncellenebilir eklentiler|
SELECT name AS "Eklenti", installed_version AS "Kurulu", default_version AS "Sunucudaki", format('ALTER EXTENSION %I UPDATE;', name) AS "Öneri"
FROM pg_available_extensions WHERE installed_version <> default_version
-- @guv|KVKK: kişisel veri olabilecek kolonlar|Kolon adından tahmin, içeriğe bakmaz.
SELECT c.oid::regclass AS "Tablo", a.attname AS "Kolon", format_type(a.atttypid, a.atttypmod) AS "Tip", k.tur AS "Tür",
  CASE WHEN EXISTS (SELECT 1 FROM aclexplode(c.relacl) x WHERE x.grantee = 0 AND x.privilege_type = 'SELECT') THEN 'EVET' ELSE 'hayır' END AS "Herkese açık"
FROM pg_class c JOIN pg_attribute a ON a.attrelid = c.oid AND a.attnum > 0 AND NOT a.attisdropped
CROSS JOIN LATERAL (SELECT lower(translate(a.attname, 'İIıÜüĞğÖöÇçŞş', 'iiiuuggooccss')) AS n) l
CROSS JOIN LATERAL (SELECT CASE
  WHEN n ~ '(^|_)(tc|tckn|tc_?no|tc_?kimlik.*|kimlik_?no|pasaport.*|ssn|vkn)(_|$)' THEN 'Kimlik'
  WHEN n ~ '(sifre|parola|passw|secret|api_?key)' THEN 'Parola / anahtar'
  WHEN n ~ '(^|_)(iban|kart_?no|card_?number|hesap_?no)' THEN 'Banka'
  WHEN n ~ '(hasta|tani|teshis|kan_?grubu|recete|ilac|engel_?durum|diagnos|patient)' THEN 'Sağlık (özel nitelikli)'
  WHEN n ~ '(^|_)(din|mezhep|irk|sendika|biyometri|parmak_?izi)(_|$)' THEN 'Özel nitelikli'
  WHEN n ~ '(telefon|gsm|cep_?no|(^|_)(tel|phone|mobile)(_|$)|e_?mail|e_?posta)' THEN 'İletişim'
  WHEN n ~ '(dogum|birth)' THEN 'Doğum'
  WHEN n ~ '(^|_)(adres|address|ikamet)' THEN 'Adres'
  WHEN n ~ '(^|_)(ad_?soyad|soyad.*|soyisim|anne_?ad.*|baba_?ad.*|first_?name|last_?name|full_?name)(_|$)' THEN 'Ad' END AS tur) k
WHERE c.relkind IN ('r', 'p') AND NOT c.relispartition AND c.relnamespace::regnamespace::text !~ '^"?(pg_|information_schema)' AND k.tur IS NOT NULL
ORDER BY 5, 4, 1, 2 LIMIT 500
-- @guv|Herkese (PUBLIC) açık tablolar|
SELECT c.oid::regclass AS "Tablo", string_agg(x.privilege_type, ', ') AS "Yetki", format('REVOKE ALL ON %s FROM PUBLIC;', c.oid::regclass) AS "Öneri"
FROM pg_class c CROSS JOIN LATERAL aclexplode(c.relacl) x
WHERE c.relkind IN ('r', 'p', 'v', 'm') AND x.grantee = 0 AND c.relnamespace::regnamespace::text !~ '^"?(pg_|information_schema)'
  AND NOT EXISTS (SELECT 1 FROM pg_depend d WHERE d.classid = 'pg_class'::regclass AND d.objid = c.oid AND d.deptype = 'e') GROUP BY c.oid
-- @guv|Çok yetkili roller||i
SELECT rolname AS "Rol", rolsuper AS "Superuser", rolcreaterole AS "Rol açar", rolcreatedb AS "DB açar", rolbypassrls AS "RLS atlar", rolreplication AS "Replikasyon", rolvaliduntil AS "Geçerlilik"
FROM pg_roles WHERE rolcanlogin AND (rolsuper OR rolcreaterole OR rolbypassrls OR rolreplication OR rolcreatedb) ORDER BY rolsuper DESC, 1
-- @guv|Zayıf giriş kuralları|trust parola sormaz, password açık yollar, md5 eskidir. Superuser ister.
SELECT line_number AS "Satır", type AS "Tür", database AS "DB", user_name AS "Kullanıcı", address AS "Adres", auth_method AS "Yöntem"
FROM pg_hba_file_rules WHERE auth_method IN ('trust', 'password', 'md5') ORDER BY 1
-- @guv|Riskli SECURITY DEFINER fonksiyonlar|Sahibinin yetkisiyle çalışır, search_path sabit değil. Kötüye kullanılabilir.
SELECT p.oid::regprocedure AS "Fonksiyon", p.proowner::regrole AS "Sahip"
FROM pg_proc p WHERE p.prosecdef AND NOT coalesce(p.proconfig::text ~ 'search_path', false) AND p.pronamespace::regnamespace::text !~ '^"?(pg_|information_schema)'
  AND NOT EXISTS (SELECT 1 FROM pg_depend d WHERE d.classid = 'pg_proc'::regclass AND d.objid = p.oid AND d.deptype = 'e')
-- @guv|Riskli sunucu ayarları|
SELECT name AS "Ayar", setting AS "Şimdi", v.o AS "Önerilen", v.w AS "Neden"
FROM pg_settings JOIN (VALUES ('ssl', 'off', 'on', 'Ağda veri açık gider'), ('password_encryption', 'md5', 'scram-sha-256', 'md5 kolay kırılır'),
  ('fsync', 'off', 'on', 'Elektrik gidince veri bozulur'), ('full_page_writes', 'off', 'on', 'Çökme sonrası veri bozulur'), ('autovacuum', 'off', 'on', 'Tablolar şişer'),
  ('log_connections', 'off', 'on', 'Kim bağlandı izi yok'), ('listen_addresses', '*', 'belirli adres', 'Her ağdan bağlantı dinler')) v(n, bad, o, w) ON name = v.n AND setting = v.bad
-- @ayar|Ayarlar|
SELECT name, current_setting(name), context FROM pg_settings WHERE name IN ('max_connections', 'shared_buffers', 'effective_cache_size', 'maintenance_work_mem', 'work_mem', 'wal_buffers',
  'min_wal_size', 'max_wal_size', 'checkpoint_completion_target', 'random_page_cost', 'max_worker_processes', 'max_parallel_workers')
UNION ALL SELECT name, reset_val, context FROM pg_settings WHERE name = 'max_parallel_workers_per_gather'
-- @gis|Mekansal indeksi olmayan geometri|Harita sorgusu tüm tabloyu tarar.
SELECT c.oid::regclass AS "Tablo", a.attname AS "Kolon", format_type(a.atttypid, a.atttypmod) AS "Tip", c.reltuples::int8 AS "Kayıt ~",
  format('CREATE INDEX CONCURRENTLY ON %s USING gist (%I);', c.oid::regclass, a.attname) AS "Öneri"
FROM pg_class c JOIN pg_attribute a ON a.attrelid = c.oid AND a.attnum > 0 AND NOT a.attisdropped JOIN pg_type t ON t.oid = a.atttypid
WHERE t.typname IN ('geometry', 'geography') AND c.relkind IN ('r', 'm')
  AND NOT EXISTS (SELECT 1 FROM pg_index i JOIN pg_class ic ON ic.oid = i.indexrelid JOIN pg_am m ON m.oid = ic.relam
    WHERE i.indrelid = c.oid AND m.amname IN ('gist', 'spgist', 'brin') AND (i.indkey::int2[])[0] = a.attnum)
ORDER BY c.reltuples DESC
-- @gis|Türü ya da SRID'i belli olmayan geometri|Kolona her tür, her koordinat sistemi girebilir.
SELECT c.oid::regclass AS "Tablo", a.attname AS "Kolon", format_type(a.atttypid, a.atttypmod) AS "Tip"
FROM pg_class c JOIN pg_attribute a ON a.attrelid = c.oid AND a.attnum > 0 AND NOT a.attisdropped JOIN pg_type t ON t.oid = a.atttypid
WHERE t.typname IN ('geometry', 'geography') AND c.relkind IN ('r', 'p') AND NOT c.relispartition AND format_type(a.atttypid, a.atttypmod) !~ ',[0-9]+\)$' ORDER BY 1, 2
