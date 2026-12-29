-- Test data for the version upgrade: what a plain database does not have. Run as postgres on a throwaway server.
\set ON_ERROR_STOP on
CREATE ROLE deneme_yonetici SUPERUSER LOGIN PASSWORD 'Deneme-1453';
CREATE ROLE "okuyan grup" NOLOGIN;
CREATE ROLE "şükrü" LOGIN PASSWORD 'Çiğdem-1923' CONNECTION LIMIT 7 VALID UNTIL '2031-01-01 00:00+00';
CREATE ROLE sahip NOLOGIN CREATEDB;
COMMENT ON ROLE sahip IS 'Şema sahibi';
SET password_encryption = 'md5'; CREATE ROLE eski_parola LOGIN PASSWORD 'Eski-1071'; RESET password_encryption;
SELECT current_setting('server_version_num')::int >= 110000 AS v11, current_setting('server_version_num')::int >= 120000 AS v12, current_setting('server_version_num')::int >= 150000 AS v15,
  current_setting('server_version_num')::int >= 160000 AS v16, current_setting('server_version_num')::int >= 170000 AS v17, current_setting('server_version_num')::int >= 180000 AS v18 \gset
GRANT "okuyan grup" TO "şükrü" WITH ADMIN OPTION;
ALTER ROLE "şükrü" SET work_mem = '12MB';
-- what was put in postgres and template1 must come along too
CREATE TABLE public.postgres_icinde(id int PRIMARY KEY, ad text);
INSERT INTO public.postgres_icinde VALUES (1, 'postgres veritabanındaki tablo');
CREATE DATABASE "Türkçe Örnek" OWNER sahip TEMPLATE template0 ENCODING 'UTF8' LC_COLLATE 'tr_TR.UTF-8' LC_CTYPE 'tr_TR.UTF-8';
ALTER DATABASE "Türkçe Örnek" SET statement_timeout = '11min';
ALTER ROLE "şükrü" IN DATABASE "Türkçe Örnek" SET search_path = "ölçüm", public;
REVOKE CONNECT ON DATABASE "Türkçe Örnek" FROM PUBLIC;
GRANT CONNECT ON DATABASE "Türkçe Örnek" TO "okuyan grup";

COMMENT ON DATABASE "Türkçe Örnek" IS 'Deneme veritabanı';
\if :v15
GRANT SET ON PARAMETER log_min_messages TO sahip;
CREATE DATABASE sirali TEMPLATE template0 LOCALE_PROVIDER icu ICU_LOCALE 'tr-TR'; -- another order than the server's
\endif
\if :v16
CREATE ROLE dar NOLOGIN; GRANT sahip TO dar WITH INHERIT FALSE, SET FALSE;
\endif

\connect "Türkçe Örnek"
\if :gis
CREATE EXTENSION postgis;
CREATE EXTENSION postgis_raster;
\endif
CREATE EXTENSION pg_trgm;
CREATE EXTENSION hstore;
CREATE SCHEMA "ölçüm" AUTHORIZATION sahip;
SET search_path = "ölçüm", public;
\if :gis
INSERT INTO public.spatial_ref_sys(srid, auth_name, auth_srid, srtext, proj4text)
  VALUES (990001, 'KURUM', 1, 'LOCAL_CS["Şantiye"]', '+proj=tmerc +lat_0=0 +lon_0=30 +k=1 +x_0=500000 +y_0=0 +ellps=GRS80 +units=m +no_defs');
\endif
CREATE TYPE durum AS ENUM ('açık', 'kapalı', 'ĞÜŞİÖÇ');
CREATE TYPE adres AS (il text, "kapı no" int);
CREATE DOMAIN yuzde AS numeric(5,2) CHECK (VALUE BETWEEN 0 AND 100);
CREATE SEQUENCE "sayaç" START 100 INCREMENT 5 CACHE 3;
SELECT nextval('"sayaç"'), nextval('"sayaç"');
CREATE TABLE "Yapı" (
  id int GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  "adı" text NOT NULL DEFAULT 'boş' COLLATE "C",
  d durum, a adres, oran yuzde, f4 real, f8 double precision, fa double precision[], n numeric,
  z timestamptz, g interval, b bytea, j json, jb jsonb, h hstore, para money, bosluk text
);
INSERT INTO "Yapı"("adı", d, a, oran, f4, f8, fa, n, z, g, b, j, jb, h, para, bosluk)
SELECT 'İĞÜŞÖÇ ığüşöç ' || i, (ARRAY['açık','kapalı','ĞÜŞİÖÇ'])[i % 3 + 1]::durum, ROW('İzmir', i)::adres, i % 100, i / 3.0, i / 7.0, ARRAY[(i / 9.0)::float8, 'NaN', '-Infinity'], i / 11.0,
  '2020-03-29 03:30+03'::timestamptz + i * interval '1 hour', make_interval(months => i % 14, secs => i / 8.0), decode(md5(i::text), 'hex'),
  '{"b": 1,  "a": 2}', '{"b": 1, "a": [1, null]}', hstore('k' || i, NULL), i, CASE i % 3 WHEN 0 THEN NULL WHEN 1 THEN '' ELSE E'satır\n"tırnak"\t\\' END
FROM generate_series(1, 20000) i;
\if :v12
ALTER TABLE "Yapı" ADD alan double precision GENERATED ALWAYS AS (f8 * 2) STORED;
\endif
\if :gis
ALTER TABLE "Yapı" ADD geom geometry(PolygonZ, 5254), ADD nokta geometry(Point, 990001), ADD cog geography(Point, 4326);
UPDATE "Yapı" SET geom = ST_Force3D(ST_SetSRID(ST_MakeEnvelope(500000 + id, 4400000 + id, 500010 + id, 4400010 + id), 5254)), nokta = ST_SetSRID(ST_MakePoint(id, id / 3.0), 990001), cog = ST_MakePoint(27 + id / 10000.0, 38)::geography;
CREATE INDEX "yapı_geom" ON "Yapı" USING gist (geom);
CREATE TABLE goruntu (id int PRIMARY KEY, r raster);
INSERT INTO goruntu SELECT i, ST_AddBand(ST_MakeEmptyRaster(20, 20, i, i, 1, -1, 0, 0, 4326), '8BUI'::text, i, 0) FROM generate_series(1, 5) i;
SELECT public.addrasterconstraints('ölçüm'::name, 'goruntu'::name, 'r'::name);
\endif
CREATE INDEX "yapı_ad_trgm" ON "Yapı" USING gin ("adı" public.gin_trgm_ops);
CREATE INDEX "yapı_ifade" ON "Yapı" (lower("adı") DESC NULLS LAST, id) WHERE d <> 'kapalı';
CREATE TABLE bagli (id bigserial PRIMARY KEY, yapi int REFERENCES "Yapı" ON DELETE SET NULL DEFERRABLE INITIALLY DEFERRED, tarih date NOT NULL, EXCLUDE USING gist (daterange(tarih, tarih + 1) WITH &&) WHERE (id < 0));
INSERT INTO bagli(yapi, tarih) SELECT i, date '2026-01-01' + i % 300 FROM generate_series(1, 5000) i;
CREATE TABLE bolumlu (id int, yil int, veri text) PARTITION BY RANGE (yil);
CREATE TABLE "bolumlu_2025" PARTITION OF bolumlu FOR VALUES FROM (2025) TO (2026);
\if :v11
CREATE TABLE "bolumlu_diğer" PARTITION OF bolumlu DEFAULT; ALTER TABLE bolumlu ADD PRIMARY KEY (id, yil);
CREATE INDEX "yapı_kapsayan" ON "Yapı" (oran) INCLUDE (d);
CREATE PROCEDURE "işle"(a int) LANGUAGE sql AS 'SELECT a';
\else
CREATE TABLE "bolumlu_diğer" PARTITION OF bolumlu FOR VALUES FROM (2000) TO (2025); CREATE TABLE bolumlu_son PARTITION OF bolumlu FOR VALUES FROM (2026) TO (2100);
\endif
INSERT INTO bolumlu SELECT i, 2024 + i % 3, 'satır ' || i FROM generate_series(1, 3000) i;
CREATE UNLOGGED TABLE gecici_is (id int); INSERT INTO gecici_is SELECT generate_series(1, 50);
CREATE TABLE kolonsuz (); CREATE TABLE silinmis_kolon (a int, b int, c text); ALTER TABLE silinmis_kolon DROP COLUMN b; INSERT INTO silinmis_kolon VALUES (1, 'x'), (1, 'x');
CREATE VIEW "yapı_özet" WITH (security_barrier) AS SELECT y.d, count(*) AS adet, max(y."adı") AS son FROM "Yapı" y LEFT JOIN bagli b ON b.yapi = y.id GROUP BY y.d;
CREATE MATERIALIZED VIEW "yapı_mv" AS SELECT id, "adı" FROM "Yapı" WHERE id <= 500; CREATE UNIQUE INDEX ON "yapı_mv" (id);
-- out of date on purpose, one that reads it, one that is never the same twice, one without rows
CREATE TABLE kaynak (a int); INSERT INTO kaynak SELECT generate_series(1, 10);
CREATE MATERIALIZED VIEW bayat AS SELECT a FROM kaynak; CREATE MATERIALIZED VIEW "bayattan beslenen" AS SELECT count(*) n FROM bayat; INSERT INTO kaynak VALUES (11);
CREATE MATERIALIZED VIEW saatli AS SELECT clock_timestamp() z; CREATE MATERIALIZED VIEW bos_mv AS SELECT a FROM kaynak WITH NO DATA;
CREATE FUNCTION "değişti"() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = "ölçüm" AS $$ BEGIN NEW.bosluk := coalesce(NEW.bosluk, 'dolduruldu'); RETURN NEW; END $$;
CREATE TRIGGER "yapı_değişti" BEFORE UPDATE OF "adı" ON "Yapı" FOR EACH ROW WHEN (OLD."adı" IS DISTINCT FROM NEW."adı") EXECUTE PROCEDURE "değişti"();
CREATE TRIGGER kapali_trigger AFTER DELETE ON "Yapı" FOR EACH ROW EXECUTE PROCEDURE "değişti"(); ALTER TABLE "Yapı" DISABLE TRIGGER kapali_trigger;
CREATE RULE "silme_yok" AS ON DELETE TO bagli DO INSTEAD NOTHING;
CREATE STATISTICS "yapı_ist" (dependencies) ON d, oran FROM "Yapı";
ALTER TABLE "Yapı" ENABLE ROW LEVEL SECURITY; ALTER TABLE "Yapı" FORCE ROW LEVEL SECURITY;
CREATE POLICY "yalnız açık" ON "Yapı" FOR SELECT TO "okuyan grup" USING (d = 'açık');
GRANT USAGE ON SCHEMA "ölçüm" TO "okuyan grup";
GRANT SELECT ON "Yapı", "yapı_özet", "yapı_mv" TO "okuyan grup"; GRANT UPDATE ("adı") ON "Yapı" TO "şükrü" WITH GRANT OPTION; GRANT ALL ON bagli TO "şükrü";
REVOKE EXECUTE ON FUNCTION "değişti"() FROM PUBLIC;
ALTER DEFAULT PRIVILEGES FOR ROLE sahip IN SCHEMA "ölçüm" GRANT SELECT ON TABLES TO "okuyan grup";
ALTER TABLE bagli OWNER TO sahip;
COMMENT ON TABLE "Yapı" IS 'Yapıların tablosu: ığüşöç'; COMMENT ON COLUMN "Yapı"."adı" IS 'Görünen ad';
SELECT lo_from_bytea(770001, decode(repeat(md5('büyük'), 9000), 'hex')); SELECT lo_from_bytea(770002, '\x00ff');
ALTER LARGE OBJECT 770001 OWNER TO sahip; GRANT SELECT ON LARGE OBJECT 770001 TO "şükrü";
CREATE PUBLICATION "yayın" FOR TABLE "Yapı" WITH (publish = 'insert');
CREATE AGGREGATE topla(int) (SFUNC = int4pl, STYPE = int, INITCOND = '0');
CREATE OPERATOR === (LEFTARG = int, RIGHTARG = int, PROCEDURE = int4eq); CREATE TYPE aralik AS RANGE (subtype = int);
CREATE FUNCTION olay() RETURNS event_trigger LANGUAGE plpgsql AS 'BEGIN END'; CREATE EVENT TRIGGER "olay tetik" ON ddl_command_end EXECUTE PROCEDURE olay(); ALTER EVENT TRIGGER "olay tetik" DISABLE;
CREATE EXTENSION postgres_fdw; CREATE SERVER uzak FOREIGN DATA WRAPPER postgres_fdw OPTIONS (host 'yok.gecersiz', dbname 'x'); CREATE USER MAPPING FOR sahip SERVER uzak OPTIONS (user 'u', password 'Uzak-1299');
CREATE FOREIGN TABLE uzak_tablo (a int) SERVER uzak;
-- views for the report: another result on every version, at every call, one that may not run as postgres, one that fails
CREATE VIEW "sürüm_yazan" AS SELECT current_setting('server_version_num') s; CREATE VIEW her_an AS SELECT clock_timestamp() z, random() r;
SET ROLE sahip; CREATE FUNCTION bagli_say() RETURNS bigint LANGUAGE sql STABLE AS 'select count(*) from "ölçüm".bagli'; RESET ROLE; CREATE VIEW kendi_fonksiyonu AS SELECT bagli_say() n; CREATE VIEW "sıfıra_bölen" AS SELECT id / (id - id) x FROM bagli;
-- one that fails on the old version only, and the other way round
CREATE VIEW eskide_bozuk AS SELECT 1 / (current_setting('server_version_num')::int / 10000 - :eski) x; CREATE VIEW yenide_bozuk AS SELECT 1 / (CASE WHEN current_setting('server_version_num')::int / 10000 = :eski THEN 1 ELSE 0 END) x;
-- rules that only compute, and bounds that hold only in the order of letters of this database
CREATE TABLE kural_ornek (x text CHECK (pg_column_size(x) < 1000), y text CHECK (y IS NULL OR xml_is_well_formed(y))); INSERT INTO kural_ornek VALUES ('a', '<b/>');
CREATE TABLE harfli (ad text) PARTITION BY RANGE (ad); CREATE TABLE harfli_1 PARTITION OF harfli FOR VALUES FROM ('a') TO ('ç'); CREATE TABLE harfli_2 PARTITION OF harfli FOR VALUES FROM ('ç') TO ('ı'); CREATE TABLE harfli_3 PARTITION OF harfli FOR VALUES FROM ('ı') TO ('z');
INSERT INTO harfli VALUES ('ada'), ('çatı'), ('ırmak'), ('şehir'), ('üst');
\if :v15
CREATE UNIQUE INDEX "yapı_tekil" ON bagli (yapi, id) NULLS NOT DISTINCT; CREATE VIEW "çağıran" WITH (security_invoker) AS SELECT id FROM bagli;
CREATE PUBLICATION "süzülen" FOR TABLE bagli (id, tarih) WHERE (id > 10);
\endif
\if :v17
GRANT MAINTAIN ON bagli TO "okuyan grup"; ALTER TABLE kaynak ALTER a SET STATISTICS 50;
\endif
\if :v18
CREATE TABLE sanal (a int, b int GENERATED ALWAYS AS (a + 1) VIRTUAL, c int NOT NULL); INSERT INTO sanal(a, c) SELECT i, i FROM generate_series(1, 10) i;
CREATE EXTENSION btree_gist; CREATE TABLE sureli (id int, gecerli daterange, PRIMARY KEY (id, gecerli WITHOUT OVERLAPS));
ALTER TABLE sanal ADD CONSTRAINT "uygulanmayan" CHECK (a > 100) NOT ENFORCED;
\endif
