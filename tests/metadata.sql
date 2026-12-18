-- BELNET.config içinden seçilmiş üç ilişki. Uygulama bunları FK olmadan okumalı.
CREATE SCHEMA belnet_test;
SET search_path TO belnet_test, public;
CREATE TABLE tbs_kira_alma_sozlesme (objectid integer PRIMARY KEY);
CREATE TABLE tbs_kira_alma_sozlesme_tebligat (
    objectid integer PRIMARY KEY, tbs_kira_alma_sozlesme_id integer, konum geometry(Point,4326));
CREATE TABLE tbs_tasinmaz (objectid integer PRIMARY KEY);
CREATE TABLE tbs_tahsis_lojman (objectid integer PRIMARY KEY, tbs_tasinmaz_id integer, sinir geometry(Polygon,4326));
CREATE TABLE emlak_arsa_belediye (objectid integer PRIMARY KEY);
CREATE TABLE tasinmaz_hisse_durumu (objectid integer PRIMARY KEY, tasinmaz_id integer);
CREATE INDEX ON tbs_tahsis_lojman (tbs_tasinmaz_id);
CREATE INDEX ON tbs_tahsis_lojman USING gist (sinir);
-- INCLUDE alanı ilişki anahtarı değildir. Kısmi GiST tüm kayıtları kapsamaz.
CREATE INDEX ON tasinmaz_hisse_durumu (objectid) INCLUDE (tasinmaz_id);
CREATE INDEX ON tbs_kira_alma_sozlesme_tebligat USING gist (konum) WHERE objectid > 0;
-- Bağlı dosyalar: yapi 1 için yalnız ilk iki dosya doğrudur.
CREATE TABLE yapi (objectid integer PRIMARY KEY, ad text);
CREATE TABLE yapi_ruhsati (objectid integer PRIMARY KEY);
CREATE TABLE dosya (objectid serial PRIMARY KEY, ilgilitablo varchar(100), ilgilitablo_verikodu varchar(50), dosyaadi text);
INSERT INTO yapi VALUES (1, 'A'), (2, 'B');
INSERT INTO yapi_ruhsati VALUES (1);
INSERT INTO dosya (ilgilitablo, ilgilitablo_verikodu, dosyaadi) VALUES
  ('yapi', '1', 'dogru-1'), ('YAPI', '1', 'dogru-2'), ('yapi_ruhsati', '1', 'yanlis-ruhsat'), ('yapi', 'abc', 'yanlis-kod'), ('yapi', '2', 'yapi-2');
-- Kodu tamsayı kolonda tutan ikinci dosya tablosu: kolon olduğu gibi karşılaştırılır.
CREATE TABLE belge (objectid serial PRIMARY KEY, ilgilitablo text, ilgilitablo_verikodu integer, dosyaadi text);
INSERT INTO belge (ilgilitablo, ilgilitablo_verikodu, dosyaadi) VALUES
  ('yapi', 1, 'tam-1'), (' Yapi ', 2, 'tam-2'), ('yapi_ruhsati', 1, 'tam-yanlis'), ('yapi', NULL, 'tam-bos');
RESET search_path;
