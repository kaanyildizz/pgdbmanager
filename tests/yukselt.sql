-- Test data for the version upgrade: what a plain database does not have. Run as postgres on a throwaway server.
\set ON_ERROR_STOP on
CREATE ROLE deneme_yonetici SUPERUSER LOGIN PASSWORD 'Deneme-1453';
CREATE ROLE "okuyan grup" NOLOGIN;
CREATE ROLE "şükrü" LOGIN PASSWORD 'Çiğdem-1923' CONNECTION LIMIT 7 VALID UNTIL '2031-01-01 00:00+00';
CREATE ROLE sahip NOLOGIN CREATEDB;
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

\connect "Türkçe Örnek"
CREATE EXTENSION postgis;
CREATE EXTENSION postgis_raster;
CREATE EXTENSION pg_trgm;
CREATE EXTENSION hstore;
CREATE SCHEMA "ölçüm" AUTHORIZATION sahip;
SET search_path = "ölçüm", public;
INSERT INTO public.spatial_ref_sys(srid, auth_name, auth_srid, srtext, proj4text)
  VALUES (990001, 'KURUM', 1, 'LOCAL_CS["Şantiye"]', '+proj=tmerc +lat_0=0 +lon_0=30 +k=1 +x_0=500000 +y_0=0 +ellps=GRS80 +units=m +no_defs');
CREATE TYPE durum AS ENUM ('açık', 'kapalı', 'ĞÜŞİÖÇ');
CREATE TYPE adres AS (il text, "kapı no" int);
CREATE DOMAIN yuzde AS numeric(5,2) CHECK (VALUE BETWEEN 0 AND 100);
CREATE SEQUENCE "sayaç" START 100 INCREMENT 5 CACHE 3;
SELECT nextval('"sayaç"'), nextval('"sayaç"');
CREATE TABLE "Yapı" (
  id int GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  "adı" text NOT NULL DEFAULT 'boş' COLLATE "C",
  d durum, a adres, oran yuzde, f4 real, f8 double precision, fa double precision[], n numeric,
  z timestamptz, g interval, b bytea, j json, jb jsonb, h hstore, para money, bosluk text,
  alan double precision GENERATED ALWAYS AS (f8 * 2) STORED,
  geom geometry(PolygonZ, 5254), nokta geometry(Point, 990001), cog geography(Point, 4326)
);
INSERT INTO "Yapı"("adı", d, a, oran, f4, f8, fa, n, z, g, b, j, jb, h, para, bosluk, geom, nokta, cog)
SELECT 'İĞÜŞÖÇ ığüşöç ' || i, (ARRAY['açık','kapalı','ĞÜŞİÖÇ'])[i % 3 + 1]::durum, ROW('İzmir', i)::adres, i % 100, i / 3.0, i / 7.0, ARRAY[i / 9.0, 'NaN', '-Infinity'], i / 11.0,
  '2020-03-29 03:30+03'::timestamptz + i * interval '1 hour', make_interval(months => i % 14, secs => i / 8.0), decode(md5(i::text), 'hex'),
  '{"b": 1,  "a": 2}', '{"b": 1, "a": [1, null]}', hstore('k' || i, NULL), i, CASE i % 3 WHEN 0 THEN NULL WHEN 1 THEN '' ELSE E'satır\n"tırnak"\t\\' END,
  ST_Force3D(ST_SetSRID(ST_MakeEnvelope(500000 + i, 4400000 + i, 500010 + i, 4400010 + i), 5254)), ST_SetSRID(ST_MakePoint(i, i / 3.0), 990001), ST_MakePoint(27 + i / 10000.0, 38)::geography
FROM generate_series(1, 20000) i;
CREATE INDEX "yapı_geom" ON "Yapı" USING gist (geom);
CREATE INDEX "yapı_ad_trgm" ON "Yapı" USING gin ("adı" public.gin_trgm_ops);
CREATE INDEX "yapı_ifade" ON "Yapı" (lower("adı") DESC NULLS LAST, id) INCLUDE (d) WHERE d <> 'kapalı';
CREATE TABLE bagli (id bigserial PRIMARY KEY, yapi int REFERENCES "Yapı" ON DELETE SET NULL DEFERRABLE INITIALLY DEFERRED, tarih date NOT NULL, EXCLUDE USING gist (daterange(tarih, tarih + 1) WITH &&) WHERE (id < 0));
INSERT INTO bagli(yapi, tarih) SELECT i, date '2026-01-01' + i % 300 FROM generate_series(1, 5000) i;
CREATE TABLE bolumlu (id int, yil int, veri text, PRIMARY KEY (id, yil)) PARTITION BY RANGE (yil);
CREATE TABLE "bolumlu_2025" PARTITION OF bolumlu FOR VALUES FROM (2025) TO (2026);
CREATE TABLE "bolumlu_diğer" PARTITION OF bolumlu DEFAULT;
INSERT INTO bolumlu SELECT i, 2024 + i % 3, 'satır ' || i FROM generate_series(1, 3000) i;
CREATE UNLOGGED TABLE gecici_is (id int); INSERT INTO gecici_is SELECT generate_series(1, 50);
CREATE TABLE kolonsuz (); CREATE TABLE silinmis_kolon (a int, b int, c text); ALTER TABLE silinmis_kolon DROP COLUMN b; INSERT INTO silinmis_kolon VALUES (1, 'x'), (1, 'x');
CREATE TABLE goruntu (id int PRIMARY KEY, r raster);
INSERT INTO goruntu SELECT i, ST_AddBand(ST_MakeEmptyRaster(20, 20, i, i, 1, -1, 0, 0, 4326), '8BUI'::text, i, 0) FROM generate_series(1, 5) i;
CREATE VIEW "yapı_özet" WITH (security_barrier) AS SELECT y.d, count(*) AS adet, max(y."adı") AS son FROM "Yapı" y LEFT JOIN bagli b ON b.yapi = y.id GROUP BY y.d;
CREATE MATERIALIZED VIEW "yapı_mv" AS SELECT id, "adı" FROM "Yapı" WHERE id <= 500; CREATE UNIQUE INDEX ON "yapı_mv" (id);
CREATE FUNCTION "değişti"() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = "ölçüm" AS $$ BEGIN NEW.bosluk := coalesce(NEW.bosluk, 'dolduruldu'); RETURN NEW; END $$;
CREATE TRIGGER "yapı_değişti" BEFORE UPDATE OF "adı" ON "Yapı" FOR EACH ROW WHEN (OLD."adı" IS DISTINCT FROM NEW."adı") EXECUTE FUNCTION "değişti"();
CREATE TRIGGER kapali_trigger AFTER DELETE ON "Yapı" FOR EACH ROW EXECUTE FUNCTION "değişti"(); ALTER TABLE "Yapı" DISABLE TRIGGER kapali_trigger;
CREATE RULE "silme_yok" AS ON DELETE TO bagli DO INSTEAD NOTHING;
CREATE STATISTICS "yapı_ist" (dependencies) ON d, oran FROM "Yapı";
ALTER TABLE "Yapı" ENABLE ROW LEVEL SECURITY; ALTER TABLE "Yapı" FORCE ROW LEVEL SECURITY;
CREATE POLICY "yalnız açık" ON "Yapı" FOR SELECT TO "okuyan grup" USING (d = 'açık');
GRANT USAGE ON SCHEMA "ölçüm" TO "okuyan grup";
GRANT SELECT ON "Yapı", "yapı_özet" TO "okuyan grup"; GRANT UPDATE ("adı") ON "Yapı" TO "şükrü" WITH GRANT OPTION; GRANT ALL ON bagli TO "şükrü";
REVOKE EXECUTE ON FUNCTION "değişti"() FROM PUBLIC;
ALTER DEFAULT PRIVILEGES FOR ROLE sahip IN SCHEMA "ölçüm" GRANT SELECT ON TABLES TO "okuyan grup";
ALTER TABLE bagli OWNER TO sahip;
COMMENT ON TABLE "Yapı" IS 'Yapıların tablosu: ığüşöç'; COMMENT ON COLUMN "Yapı"."adı" IS 'Görünen ad';
SELECT lo_from_bytea(770001, decode(repeat(md5('büyük'), 9000), 'hex')); SELECT lo_from_bytea(770002, '\x00ff');
ALTER LARGE OBJECT 770001 OWNER TO sahip; GRANT SELECT ON LARGE OBJECT 770001 TO "şükrü";
CREATE PUBLICATION "yayın" FOR TABLE "Yapı" WITH (publish = 'insert');
