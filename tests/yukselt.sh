#!/bin/bash
# Tests server/pgdbm-yukselt.sh on a THROWAWAY Debian/Ubuntu with systemd (a WSL distribution will do).
# Makes its own small clusters named "deneme" on port 5460 and leaves every other cluster alone.
#   sudo bash tests/yukselt.sh hazirla            packages, cluster 14/deneme with tests/yukselt.sql
#   sudo bash tests/yukselt.sh <senaryo>...       fark fark_durdurur kesinti_oldur geri_once disk_dolu servis_acilmaz test_hatasi sure_doldu acilis tam eski_is dokumsuz_geri geri_olur kapali_db sifre
#   sudo bash tests/yukselt.sh hepsi              all of them, one after the other
#   sudo bash tests/yukselt.sh temizle            removes the "deneme" clusters and their jobs
set -uo pipefail
export LC_ALL=C.UTF-8
YER=$(cd "$(dirname "$0")/.." && pwd); ESKI=14 PORT=5460 AD=deneme KOK=/var/lib/pgdbm-yukselt; HEDEF=${HEDEF:-18}
D=/tmp/pgdbm-deneme; mkdir -p $D; chmod 755 $D; tr -d '\r' <"$YER/server/pgdbm-yukselt.sh" >$D/y.sh; Y="bash $D/y.sh"
printf '127.0.0.1:*:*:deneme_yonetici:Deneme-1453\n' >$D/pgpass; chmod 600 $D/pgpass # /tmp is empty again after a restart
cd /; kotu=0
P() { runuser -u postgres -- psql -XqAt "$@"; }
e() { P -p $PORT "$@"; }                       # whoever is on the usual port
ol() { printf '%s\t%s\n' "$([ "$2" = "$3" ] && echo 'geçti' || { echo 'HATA '; })" "$1$([ "$2" = "$3" ] || echo ": beklenen '$3', gelen '$2'")"; [ "$2" = "$3" ] || kotu=$((kotu + 1)); }
d() { cat "$KOK/$IS/d/$1" 2>/dev/null; }
bekle() { local n; for ((n = 0; n < ${2:-600}; n++)); do case " $1 " in *" $(d durum) "*) return ;; esac; sleep 0.2; done; echo "zaman doldu: durum $(d durum)"; }
surum() { apt-cache madison "postgresql-$HEDEF" | awk '/apt\.postgresql\.org/{print $3; exit}'; }
hex() { printf '%s' "$1" | od -An -tx1 | tr -d ' \n'; }
basla() { # 0|1 prova -> waits until the outage may start
  IS=$($Y baslat $PORT "$(surum)" "$1" "$(hex test)" "$(hex deneme_yonetici)" 127.0.0.1 2>$D/hata | cut -f2); [ -n "$IS" ] || { cat $D/hata; exit 1; }
  bekle "kesinti_onayi hata"; [ "$(d durum)" = kesinti_onayi ] || { ol "hazırlık: $(d hata)" "$(d durum)" kesinti_onayi; echo "SONUÇ: hazırlık durdu, kalan senaryolar koşmadı"; exit 1; }; ol "hazırlık bitti, canlı sistem açık" "$(d durum) $(e -c 'select 1')" "kesinti_onayi 1"
}
eski_mi() { ol "$1: iş geri alındı" "$(d durum)" geri_alindi; ol "$1: $PORT portunda eski sürüm açık" "$(e -c 'show server_version' | cut -d. -f1)" $ESKI; ol "$1: eski kurallarla dışarıdan girilir" "$(istemci -c 'select 1')" 1
  ol "$1: veri yerinde" "$(e -d 'Türkçe Örnek' -c 'select count(*) from "ölçüm"."Yapı"')" 20000; ol "$1: açılışta geri alma birimi kalmadı" "$(ls /etc/systemd/system/pgdbm-yukselt-acilis.service 2>/dev/null)" ""; }
istemci() { PGPASSFILE=$D/pgpass psql -wXqAt -h 127.0.0.1 -p $PORT -U deneme_yonetici -d postgres "$@" 2>&1; } # like any client: address, port, user, password

hazirla() {
  pg_lsclusters -h | awk '{print $1,$2}' | grep -qx "$ESKI $AD" || { pg_createcluster $ESKI $AD -p $PORT --locale tr_TR.UTF-8 >/dev/null; pg_ctlcluster $ESKI $AD start; }
  tr -d '\r' <"$YER/tests/yukselt.sql" >$D/veri.sql; chmod 644 $D/veri.sql; P -p $PORT -d postgres -f $D/veri.sql >$D/veri.log 2>&1 || { tail -3 $D/veri.log; exit 1; }
  ol "istemci bağlanıyor" "$(istemci -c 'select 1')" 1
}
sifirla() { # the target of the scenario before is ours and may go; the old cluster stays as it is
  [ ! -d /etc/postgresql/$HEDEF/$AD ] || pg_dropcluster --stop $HEDEF $AD
}
temizle() {
  local j; for j in $HEDEF 17 $ESKI; do [ ! -d /etc/postgresql/$j/$AD ] || pg_dropcluster --stop $j $AD; done
  for j in "$KOK"/2*; do [ "$(cat "$j/d/ad" 2>/dev/null)" != $AD ] || rm -rf "$j"; done; rm -rf $D
}

# every kind of change on the target must be seen; without a change there must be no difference
s_fark() {
  basla 0; (
    sed '/^k=\${1:-}/,$d' $D/y.sh >$D/f.sh; set -- ; . $D/f.sh; set +e; is_ac "$IS"; SNAP=; mkdir -p "$J/t"; chown postgres: "$J/t"; R=$J/t.rapor
    genel_tasi "$J/t"; for x in postgres 'Türkçe Örnek'; do db_dok "$x" "$J/t"; db_yukle "$x" "$J/t"; done
    bak() { : >"$R"; genel_dogrula; db_dogrula 'Türkçe Örnek'; grep -c '^fark' "$R"; }
    ol "dokunulmamış hedefte fark yok" "$(bak)" 0
    dene_() { local n; y() { sql y "$db" -c "$1" >/dev/null; }; db=${4:-Türkçe Örnek}; y "$2"; n=$(bak); ol "$1 yakalandı" "$([ "${n:-0}" -gt 0 ] && echo evet)" evet; y "$3"; }
    dene_ "tek satırda tek değer" "update \"ölçüm\".bagli set tarih=tarih+1 where id=7" "update \"ölçüm\".bagli set tarih=tarih-1 where id=7"
    dene_ "silinen index" 'drop index "ölçüm"."yapı_geom"' 'create index "yapı_geom" on "ölçüm"."Yapı" using gist(geom)'
    dene_ "değişen yetki" 'revoke select on "ölçüm"."Yapı" from "okuyan grup"' 'grant select on "ölçüm"."Yapı" to "okuyan grup"'
    dene_ "değişen parola" "alter role \"şükrü\" password 'baska'" "$(grep -a 'ALTER ROLE "şükrü" WITH' "$J/t/genel.sql")"
    dene_ "ileri giden sequence" "select nextval('\"ölçüm\".\"sayaç\"')" "select setval('\"ölçüm\".\"sayaç\"', $(sql e 'Türkçe Örnek' -c 'select last_value from "ölçüm"."sayaç"'))"
    dene_ "large object içeriği" "select lo_put(770001, 5, '\\x01')" "select lo_put(770001, 5, substr(decode(repeat(md5('büyük'),1),'hex'),6,1))"
    dene_ "kapatılan RLS" 'alter table "ölçüm"."Yapı" disable row level security' 'alter table "ölçüm"."Yapı" enable row level security'
    dene_ "değişen fonksiyon gövdesi" "create or replace function \"ölçüm\".\"değişti\"() returns trigger language plpgsql security definer set search_path=\"ölçüm\" as 'begin return new; end'" "$(sql e 'Türkçe Örnek' -c "select pg_get_functiondef('\"ölçüm\".\"değişti\"'::regproc)")"
    dene_ "özel SRID tanımı" "update spatial_ref_sys set proj4text='+proj=longlat' where srid=990001" "update spatial_ref_sys set proj4text='$(sql e 'Türkçe Örnek' -c 'select proj4text from spatial_ref_sys where srid=990001')' where srid=990001"
    dene_ "değişen view" 'create or replace view "ölçüm"."yapı_özet" with (security_barrier) as select y.d, count(*) as adet, min(y."adı") as son from "ölçüm"."Yapı" y left join "ölçüm".bagli b on b.yapi=y.id group by y.d' "$(sql e 'Türkçe Örnek' -c "select 'create or replace view \"ölçüm\".\"yapı_özet\" with (security_barrier) as '||pg_get_viewdef('\"ölçüm\".\"yapı_özet\"'::regclass)")"
    ol "geri alınınca yine fark yok" "$(bak)" 0; exit $kotu
  ); kotu=$((kotu + $?)); $Y iptal "$IS" >/dev/null; ol "iptal: canlı sistem açık" "$(d durum) $(e -c 'select 1')" "iptal 1"
}
s_fark_durdurur() { # the same through the real steps: one row changes on the target during the outage
  basla 0; sed -i 's/^a_dogrula() {$/&\n  sql y "Türkçe Örnek" -c "update \\"ölçüm\\".bagli set tarih=tarih+1 where id=7"/' "$KOK/$IS/betik"; ol "betik bozuldu" "$(grep -c 'tarih=tarih+1' "$KOK/$IS/betik")" 1
  $Y kesinti "$IS"; bekle "gecis_onayi geri_alindi"; ol "neden yazıldı" "$(d hata | grep -c 'fark buldu')" 1; ol "raporda yalnız o tablo var" "$(grep '^fark' "$KOK/$IS/rapor" | cut -f4)" '"ölçüm".bagli'
  ol "geçiş artık istenemez" "$($Y gecis "$IS" "$(hostname)" 2>&1)" "İş bu adımda değil"; eski_mi "fark bulundu"; }
bitir() { $Y kesinti "$IS"; bekle "gecis_onayi geri_alindi"; $Y gecis "$IS" "$(hostname)"; bekle "dis_test geri_alindi"; $Y ac "$IS"; ol "$ESKI üstünden $HEDEF açık" "$(d durum) $(istemci -c 'show server_version' | cut -d. -f1)" "tamam $HEDEF"; }
s_eski_is() { # 14 -> 17 -> 18: the first job can not be taken back while the second one stands
  local ilk iki; local HEDEF=17; basla 0; bitir; ilk=$IS; HEDEF=18; basla 0; bitir; iki=$IS
  ol "eski iş geri alınamaz" "$($Y geri "$ilk" "$(hostname)" 2>&1 | grep -c 'yeniden değişti')" 1; IS=$ilk; ol "eski işe ve sunucuya dokunulmadı" "$(d durum) $(istemci -c 'show server_version' | cut -d. -f1)" "tamam 18"
  IS=$iki; $Y geri "$IS" "$(hostname)"; bekle geri_alindi; ol "önce yenisi geri alınır" "$(d durum) $(istemci -c 'show server_version' | cut -d. -f1)" "geri_alindi 17"
  IS=$ilk; $Y geri "$IS" "$(hostname)"; bekle geri_alindi; eski_mi "sonra eskisi"; pg_dropcluster --stop 17 $AD; }
s_kesinti_oldur() { basla 0; $Y kesinti "$IS"; until [[ "$(d adim)" =~ ^(yukle|analiz|dogrula)$ ]]; do sleep 0.05; done; echo "  öldürülen adım: $(d adim)"
  ol "kesintide dışarıdan girilemez" "$(istemci -c 'select 1' | grep -c refused)" 1; systemctl kill -s KILL pgdbm-yukselt-is; bekle geri_alindi; eski_mi "iş öldürüldü"; }
s_geri_once() { basla 0; $Y kesinti "$IS"; bekle "gecis_onayi geri_alindi"; ol "yanlış sunucu adıyla geri dönüş yok" "$($Y geri "$IS" baska 2>&1)" "Sunucu adı eşleşmiyor"; $Y geri "$IS" "$(hostname)"; bekle geri_alindi; eski_mi "geçişten önce"; }
s_disk_dolu() { # the new cluster gets a file system of its own that is too small
  basla 0; pg_ctlcluster $HEDEF $AD stop; local v=/var/lib/postgresql/$HEDEF/$AD; truncate -s 130M $D/kucuk.img; mkfs.ext4 -q $D/kucuk.img; mkdir -p $D/m; mount -o loop $D/kucuk.img $D/m
  cp -a $v/. $D/m/; umount $D/m; mount -o loop $D/kucuk.img $v; chown postgres: $v; chmod 700 $v; pg_ctlcluster $HEDEF $AD start
  $Y kesinti "$IS"; bekle "geri_alindi gecis_onayi"; ol "neden yazıldı" "$(d hata | grep -c 'disk doldu')" 1; eski_mi "disk doldu"; umount $v; }
s_servis_acilmaz() { basla 0; $Y kesinti "$IS"; bekle "gecis_onayi geri_alindi"; ol "doğrulama temiz" "$(d durum)" gecis_onayi
  echo 'shared_buffers = bozuk' >/etc/postgresql/$HEDEF/$AD/conf.d/zz.conf; $Y gecis "$IS" "$(hostname)"; bekle geri_alindi; eski_mi "yeni servis açılmadı"; }
s_test_hatasi() { basla 0; $Y kesinti "$IS"; bekle "gecis_onayi geri_alindi"; $Y gecis "$IS" "$(hostname)"; bekle "dis_test geri_alindi"
  local h; h=$(PGPASSWORD=Çiğdem-1923 psql -XqAt -h 127.0.0.1 -p $PORT -U şükrü -d postgres -c "select 'girdi'" 2>&1)
  ol "denemede yalnız uygulama girer" "$(istemci -c 'show server_version' | cut -d. -f1) $([[ $h == *pg_hba.conf* && $h != *girdi* ]] && echo reddedildi)" "$HEDEF reddedildi"
  $Y test_hatasi "$IS"; eski_mi "dış deneme başarısız"; }
s_sure_doldu() { basla 0; sed -i 's/^GECIS_DK=60/GECIS_DK=0.05/' "$KOK/$IS/betik"; sed -i 's/bekci "$(($(date +%s) + $1 \* 60))"/bekci 1/' "$KOK/$IS/betik"; $Y kesinti "$IS"; bekle geri_alindi; ol "neden yazıldı" "$(d hata | grep -c 'onay gelmedi')" 1; eski_mi "onay gelmedi"; }
s_acilis() { # what a reboot does: every process gone, timers gone, then the boot unit runs
  basla 0; $Y kesinti "$IS"; bekle "gecis_onayi geri_alindi"; $Y gecis "$IS" "$(hostname)"; bekle "dis_test geri_alindi"; systemctl stop pgdbm-yukselt-bekci.timer; pg_ctlcluster $HEDEF $AD stop -m immediate
  systemctl start pgdbm-yukselt-acilis; eski_mi "sunucu yeniden başladı"; }
s_tam() {
  local once; once=$(e -c "select rolpassword from pg_authid where rolname='deneme_yonetici'"); basla 1; $Y kesinti "$IS"; bekle "gecis_onayi geri_alindi"; ol "doğrulama temiz" "$(d durum) $(grep -c '^fark' "$KOK/$IS/rapor")" "gecis_onayi 0"
  ol "yanlış sunucu adıyla geçiş yok" "$($Y gecis "$IS" baska 2>&1)" "Sunucu adı eşleşmiyor"
  $Y gecis "$IS" "$(hostname)"; bekle "dis_test geri_alindi"; $Y ac "$IS"; ol "yükseltme bitti" "$(d durum)" tamam
  ol "istemci aynı adres, port, kullanıcı ve parolayla yeni sürümde" "$(istemci -c 'show server_version' | cut -d. -f1)" "$HEDEF"; ol "parola özeti aynı" "$(e -c "select rolpassword from pg_authid where rolname='deneme_yonetici'")" "$once"
  ol "Türkçe parola da çalışıyor" "$(PGPASSWORD=Çiğdem-1923 psql -XqAt -h 127.0.0.1 -p $PORT -U şükrü -d 'Türkçe Örnek' -c 'show search_path' 2>&1)" '"ölçüm", public'
  ol "eski cluster kapalı ve korumalı" "$(pg_lsclusters -h | awk '$1=="'$ESKI'" && $2=="'$AD'"{print $4}') $(cat /etc/postgresql/$ESKI/$AD/start.conf)" "down disabled"
  e -d 'Türkçe Örnek' -c 'insert into "ölçüm".bagli(yapi,tarih) values (1, date $$2030-01-01$$)'
  $Y geri "$IS" "$(hostname)"; bekle geri_alindi; eski_mi "geçişten sonra"; ol "geçişten sonra yazılan satır dökümde" "$(ls "$KOK/$IS/gecis-sonrasi" | grep -c .)" "$(($(e -c 'select count(*) from pg_database where datallowconn') + 1))"
}
s_geri_olur() { # the way back is itself killed halfway: before the switch, after it, and with nobody left to finish it
  basla 0; $Y kesinti "$IS"; bekle "gecis_onayi geri_alindi"; $Y geri "$IS" "$(hostname)" & bekle geri_aliniyor; systemctl kill -s KILL pgdbm-yukselt-is.service; wait $!
  ol "geçişten önce: ölüm günlükte" "$(grep -c 'yarıda kesildi' "$KOK/$IS/log")" 1; eski_mi "geçişten önce"
  basla 0; bitir; $Y geri "$IS" "$(hostname)"; bekle geri_aliniyor; systemctl kill -s KILL pgdbm-yukselt-is.service; bekle geri_alindi
  ol "geçişten sonra: ölüm günlükte" "$(grep -c 'yarıda kesildi' "$KOK/$IS/log")" 1; eski_mi "geçişten sonra"
  local n; n=$(find "$KOK/$IS/gecis-sonrasi" -type f | wc -l); ol "döküm duruyor" "$([ "$n" -gt 4 ] && [ -n "$(d gecis_sonrasi)" ] && [ -z "$(d dokum_yok)" ] && echo evet)" evet
  pg_ctlcluster $ESKI $AD stop; printf geri_aliniyor >"$KOK/$IS/d/durum"; ol "yarım iş söyleniyor" "$($Y durum "$IS" | grep -c '^d.yarim.1$')" 1
  $Y geri "$IS" "$(hostname)"; eski_mi "elle sürdürüldü"; ol "döküm yine duruyor" "$(find "$KOK/$IS/gecis-sonrasi" -type f | wc -l)" "$n"; }
s_kapali_db() { local t; e -c 'create database kapali allow_connections false'; t=$($Y bilgi $PORT); ol "kapalı veritabanı ön kontrolde durdurur" "$(grep -c "^bulgu.engel.Bağlantıya kapalı.*kapali" <<<"$t")" 1
  ol "engel varken iş başlamaz" "$($Y baslat $PORT "$(surum)" 0 "$(hex test)" "$(hex deneme_yonetici)" 127.0.0.1 2>&1 | grep -c '^Engel var: Bağlantıya kapalı')" 1; e -c 'drop database kapali'; }
s_dokumsuz_geri() { # the dump of what came after the switch can not be written: go back all the same, and say so
  basla 0; $Y kesinti "$IS"; bekle "gecis_onayi geri_alindi"; $Y gecis "$IS" "$(hostname)"; bekle "dis_test geri_alindi"; $Y ac "$IS"; mkdir "$KOK/$IS/gecis-sonrasi"; chattr +i "$KOK/$IS/gecis-sonrasi"
  $Y geri "$IS" "$(hostname)"; bekle geri_alindi; chattr -i "$KOK/$IS/gecis-sonrasi"; eski_mi "döküm alınamadı"; ol "verinin yeri söylendi" "$(d dokum_yok)" "/var/lib/postgresql/$HEDEF/$AD"; ol "yeni kümenin verisi duruyor" "$(ls "$(d dokum_yok)/PG_VERSION" | wc -l)" 1; }
s_sifre() { ol "günlüklerde parola ya da özeti yok" "$(grep -raEl 'Deneme-1453|Çiğdem-1923|SCRAM-SHA-256\$[0-9]' "$KOK"/*/log "$KOK"/*/rapor "$KOK"/*/d "$KOK"/*/cikti 2>/dev/null; journalctl -u pgdbm-yukselt-is --no-pager 2>/dev/null | grep -aE 'Deneme-1453|SCRAM-SHA-256\$[0-9]')" ""; }

for s in "$@"; do case $s in
  hazirla) hazirla ;; temizle) temizle ;; hepsi) for x in fark fark_durdurur kesinti_oldur geri_once disk_dolu servis_acilmaz test_hatasi sure_doldu acilis tam eski_is dokumsuz_geri geri_olur kapali_db sifre; do echo "== $x"; "s_$x"; sifirla; done ;;
  *) echo "== $s"; "s_$s"; sifirla ;; esac; done
[ $kotu = 0 ] && echo "SONUÇ: hepsi geçti" || { echo "SONUÇ: $kotu hata"; exit 1; }
