-- metadata.config üç ilişki tanımlar. Uygulama bunları FK olmadan okumalı.
CREATE SCHEMA kurum_ornek;
SET search_path TO kurum_ornek, public;
CREATE TABLE sozlesme (objectid integer PRIMARY KEY);
CREATE TABLE sozlesme_tebligat (
    objectid integer PRIMARY KEY, sozlesme_id integer, konum geometry(Point,4326));
CREATE TABLE mulk (objectid integer PRIMARY KEY);
CREATE TABLE lojman (objectid integer PRIMARY KEY, mulk_id integer, sinir geometry(Polygon,4326));
CREATE TABLE arsa (objectid integer PRIMARY KEY);
CREATE TABLE hisse (objectid integer PRIMARY KEY, arsa_id integer);
CREATE INDEX ON lojman (mulk_id);
CREATE INDEX ON lojman USING gist (sinir);
-- INCLUDE alanı ilişki anahtarı değildir. Kısmi GiST tüm kayıtları kapsamaz.
CREATE INDEX ON hisse (objectid) INCLUDE (arsa_id);
CREATE INDEX ON sozlesme_tebligat USING gist (konum) WHERE objectid > 0;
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
