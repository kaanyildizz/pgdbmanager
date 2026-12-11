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
RESET search_path;
