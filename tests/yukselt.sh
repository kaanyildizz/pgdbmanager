#!/bin/bash
# Tests server/pgdbm-yukselt.sh on a THROWAWAY Debian/Ubuntu with systemd (a WSL distribution will do).
# Makes its own small clusters named "deneme" on port 5460 and leaves every other cluster alone.
#   ESKI=14 HEDEF=18 sudo -E bash tests/yukselt.sh hazirla <senaryo>... temizle
#   sudo bash tests/yukselt.sh hepsi              every scenario, in lanes that run side by side (about 10 minutes)
#   sudo bash tests/yukselt.sh matris [sürüm...]  every source version to every higher one, the whole way there and back (HEDEFLER: only to these)
# After every failure the server must be what it was before the job: see iz.
set -uo pipefail
export LC_ALL=C.UTF-8
case $0 in /*) ;; *) exec bash "$(cd "$(dirname "$0")" && pwd)/$(basename "$0")" "$@" ;; esac # lanes and the parts of the script look for $0 from other folders
YER=$(cd "$(dirname "$0")/.." && pwd); ESKI=${ESKI:-14} HEDEF=${HEDEF:-18} S=${SERIT:-0}; PORT=$((5460 + S)) AD=deneme$S KOK=/var/lib/pgdbm-yukselt-t$S BIRIM=pgdbm-yukselt-is-t$S BEKCI=pgdbm-yukselt-bekci-t$S ACILIS=pgdbm-yukselt-acilis-t$S
D=/tmp/pgdbm-deneme$S; mkdir -p $D; chmod 755 $D
# a lane has its own folder, units and ports; everything else is the script as it is
serit() { tr -d '\r' <"$YER/server/pgdbm-yukselt.sh" | sed -e "s|^KOK=.*|KOK=$KOK|; s|^BIRIM=.*|BIRIM=$BIRIM|; s|^BEKCI=.*|BEKCI=$BEKCI|; s|^ACILIS=.*|ACILIS=/etc/systemd/system/$ACILIS.service|; s|bos_port 5444|bos_port $((5500 + S * 20))|g; s|createcluster.d/pgdbm-yukselt|createcluster.d/pgdbm-yukselt-t$S|" "$@"; }
serit >$D/y.sh; Y="bash $D/y.sh"
printf '127.0.0.1:*:*:deneme_yonetici:Deneme-1453\n127.0.0.1:*:*:eski_parola:Eski-1071\n' >$D/pgpass; chmod 600 $D/pgpass # /tmp is empty again after a restart
cd /; kotu=0
pg_lsclusters() { local s i; for i in 1 2 3 4 5 6; do s=$(command pg_lsclusters "$@" 2>/dev/null) && break; sleep 0.4; done; printf '%s\n' "$s"; } # breaks off while another lane removes a cluster
P() { runuser -u postgres -- psql -XqAt "$@"; }
e() { P -p $PORT "$@"; }                       # whoever is on the usual port
ol() { printf '%s\t%s\n' "$([ "$2" = "$3" ] && echo 'geçti' || { echo 'HATA '; })" "$1$([ "$2" = "$3" ] || echo ": beklenen '$3', gelen '$2'")"; [ "$2" = "$3" ] || kotu=$((kotu + 1)); }
d() { cat "$KOK/$IS/d/$1" 2>/dev/null; }
bekle() { local n; for ((n = 0; n < ${2:-900}; n++)); do case " $1 " in *" $(d durum) "*) return ;; esac; sleep 0.2; done; echo "zaman doldu: durum $(d durum), hata $(d hata)"; }
adimda() { local n; for ((n = 0; n < 1500; n++)); do [[ "$(d adim)" =~ ^($1)$ ]] && return; sleep 0.04; done; echo "adım gelmedi: $1, şimdi $(d adim)"; }
surum() { apt-cache madison "postgresql-$HEDEF" | awk -v v="${KESIN:-}" '/apt\.postgresql\.org/ && (v=="" || index($3, v "-")==1){print $3; exit}'; }
hex() { printf '%s' "$1" | od -An -tx1 | tr -d ' \n'; }
yolla() { IS=$(${1:-$Y} baslat $PORT "$(surum)" "${2:-0}" "$(hex test)" "$(hex deneme_yonetici)" 127.0.0.1 "${3:-0}" 2>$D/hata | cut -f2); [ -n "$IS" ] || { cat $D/hata; ol "iş başladı" hayır evet; exit 1; }; }
basla() { # 0|1 prova, 0|1 temizle -> waits until the outage may start
  yolla "$Y" "$1" "${2:-0}"; bekle "kesinti_onayi hata"
  [ "$(d durum)" = kesinti_onayi ] || { ol "hazırlık: $(d hata)" "$(d durum)" kesinti_onayi; grep '^fark' "$KOK/$IS/rapor" | cut -c1-500 | head; tail -8 "$KOK/$IS/log"; echo "SONUÇ: hazırlık durdu, kalan senaryolar koşmadı"; exit 1; }; ol "hazırlık bitti, canlı sistem açık" "$(d durum) $(e -c 'select 1')" "kesinti_onayi 1"
}
istemci() { PGSSLMODE=${SSL:-prefer} PGPASSFILE=$D/pgpass psql -wXqAt -h 127.0.0.1 -p $PORT -U deneme_yonetici -d postgres "$@" 2>&1; } # like any client: address, port, user, password
# What "the state before the job" means: the same cluster open on the same port, the same settings, packages, units and every byte of content
iz() {
  local k=/etc/postgresql/$ESKI/$AD; echo "kimlik $(e -c 'select system_identifier from pg_control_system()') $(e -c 'show server_version')"
  pg_lsclusters -h | awk -v a=$AD '$2==a{$1=$1; print}' | if [ "${1:-}" = kalir ]; then grep -v "^$HEDEF "; else cat; fi; (cd $k && find . -printf '%M %u %g %p\n' | sort && find . -type f | sort | xargs -d '\n' sha256sum)
  echo "port $(ss -Hlnt "sport = :$PORT" | awk '{print $4}' | sort | paste -sd,)"; echo "paket $(dpkg-query -W -f '${Package}=${Version}/${db:Status-Abbrev} ' "postgresql-$ESKI" "postgresql-client-$ESKI")"
  echo "birim $(systemctl list-unit-files --no-legend "$ACILIS.service" | xargs) $(systemctl is-active "postgresql@$ESKI-$AD") $(systemctl list-units --all --no-legend "$BIRIM.service" "$BIRIM-ozel.scope" "$BEKCI.*" | awk '{print $1}' | xargs)"; echo "main $(ls /etc/postgresql-common/createcluster.d | grep -- "-t$S.conf")"
  echo "eklenti $(while IFS= read -r x <&3; do echo "$x: $(e -d "$x" -c "select extname||' '||extversion from pg_extension order by 1" | xargs)"; done 3< <(e -c 'select datname from pg_database where datallowconn order by 1') | paste -sd';')"
  echo "içerik $(runuser -u postgres -- pg_dumpall -p $PORT --no-unlogged-table-data | sed -E '/^\\(un)?restrict /d' | sha256sum)"; echo "unlogged $(e -d 'Türkçe Örnek' -c 'select count(*) from "ölçüm".gecici_is' 2>/dev/null)"
}
eski_mi() { # başlık [durum] [kalir: the new cluster went live and stays, closed]
  ol "$1: iş ${2:-geri_alindi}" "$(d durum)" "${2:-geri_alindi}"; ol "$1: eski kurallarla dışarıdan girilir" "$(istemci -c 'select 1')" 1
  sleep 0.5; iz "${3:-}" >$D/iz.simdi; ol "$1: sunucu işlem öncesindeki gibi" "$(diff $D/iz.once $D/iz.simdi | grep '^[<>]' | grep -vE "${ONEMSIZ:-^$}" | head -6)" ""; }

hazirla() {
  local v=/var/lib/postgresql/$ESKI/$AD gis; gis=$(ls /usr/share/postgresql/$ESKI/extension/postgis.control 2>/dev/null | wc -l)
  if ! pg_lsclusters -h | awk '{print $1,$2}' | grep -qx "$ESKI $AD"; then
    pg_createcluster $ESKI $AD -p $PORT --locale tr_TR.UTF-8 ${ICU:+-- --locale-provider=icu --icu-locale=$ICU} >/dev/null
    # a certificate in the data directory, settings made in both ways, a rule of its own
    openssl req -x509 -newkey rsa:2048 -nodes -subj /CN=deneme -days 30 -keyout $v/server.key -out $v/server.crt 2>/dev/null; chown postgres: $v/server.*; chmod 600 $v/server.key
    for x in "ssl on" "ssl_cert_file server.crt" "ssl_key_file server.key" "shared_buffers 64MB" "wal_buffers 1MB"; do pg_conftool $ESKI $AD set $x; done
    sed -i '1i # kurum kuralı\nhost all eski_parola 127.0.0.1/32 md5' /etc/postgresql/$ESKI/$AD/pg_hba.conf
    pg_ctlcluster $ESKI $AD start; e -c "alter system set log_min_duration_statement = '5s'" -c "alter system set default_statistics_target = 150"; pg_ctlcluster $ESKI $AD restart
  fi
  tr -d '\r' <"$YER/tests/yukselt.sql" >$D/veri.sql; chmod 644 $D/veri.sql; P -p $PORT -d postgres -v gis="$gis" -v eski=$ESKI -f $D/veri.sql >$D/veri.log 2>&1 || { tail -3 $D/veri.log; ol "deneme verisi" kurulamadı kuruldu; exit 1; }
  ol "istemci bağlanıyor" "$(istemci -c 'select 1')" 1; e -c checkpoint; iz >$D/iz.once
}
sifirla() { # the target of the scenario before is ours and may go; the old cluster stays as it is
  [ "$HEDEF" = "$ESKI" ] || [ ! -d /etc/postgresql/$HEDEF/$AD ] || pg_dropcluster --stop $HEDEF $AD
}
temizle() {
  local j; for j in $(pg_lsclusters -h | awk -v a=$AD '$2==a{print $1}'); do pg_dropcluster --stop "$j" $AD; done; rm -rf /etc/postgresql/*/$AD
  systemctl stop $BEKCI.timer 2>/dev/null; systemctl disable -q $ACILIS 2>/dev/null; rm -f /etc/systemd/system/$ACILIS.service; systemctl daemon-reload; rm -rf "$KOK"; find $D -mindepth 1 ! -name y.sh ! -name pgpass -delete
}

# every kind of change on the target must be seen; without a change there must be no difference
s_fark() {
  basla 0; (
    sed '/^k=\${1:-}/,$d' $D/y.sh >$D/f.sh; set -- ; . $D/f.sh; set +e; is_ac "$IS"; SNAP=; mkdir -p "$J/t"; chown postgres: "$J/t"; R=$J/t.rapor
    genel_tasi "$J/t"; for x in postgres 'Türkçe Örnek'; do db_dok "$x" "$J/t"; db_yukle "$x" "$J/t"; done
    bak() { : >"$R"; genel_dogrula; db_dogrula 'Türkçe Örnek'; grep -c '^fark' "$R"; }
    ol "dokunulmamış hedefte fark yok" "$(bak)" 0; grep '^fark' "$R" | head -5
    ol "bayat materialized view'ler gerekçesiyle ayrıldı" "$(grep '^beklenen' "$R" | grep -c 'materialized view')" 3; grep '^beklenen' "$R" | grep 'materialized view' | cut -f4,5 | sed 's/^/        /'
    dene_() { local n; y() { sql y "$db" -c "$1" >/dev/null; }; db=${4:-Türkçe Örnek}; y "$2" || ol "$1: değişiklik yapılamadı" hata tamam; n=$(bak); ol "$1 yakalandı" "$([ "${n:-0}" -gt 0 ] && echo evet)" evet; y "$3"; }
    o='"ölçüm"'; tanim() { sql e 'Türkçe Örnek' -c "$1"; }
    A=(
      "tek satırda tek değer|update $o.bagli set tarih=tarih+1 where id=7|update $o.bagli set tarih=tarih-1 where id=7"
      "silinen index|drop index $o.\"yapı_geom\"|create index \"yapı_geom\" on $o.\"Yapı\" using gist(geom)"
      "değişen yetki|revoke select on $o.\"Yapı\" from \"okuyan grup\"|grant select on $o.\"Yapı\" to \"okuyan grup\""
      "kolon yetkisi|revoke update (\"adı\") on $o.\"Yapı\" from \"şükrü\"|grant update (\"adı\") on $o.\"Yapı\" to \"şükrü\" with grant option"
      "şema yetkisi|revoke usage on schema $o from \"okuyan grup\"|grant usage on schema $o to \"okuyan grup\""
      "varsayılan yetki|alter default privileges for role sahip in schema $o revoke select on tables from \"okuyan grup\"|alter default privileges for role sahip in schema $o grant select on tables to \"okuyan grup\""
      "large object yetkisi|revoke select on large object 770001 from \"şükrü\"|grant select on large object 770001 to \"şükrü\""
      "değişen parola|alter role \"şükrü\" password 'baska'|$(grep -a 'ALTER ROLE "şükrü" WITH' "$J/t/genel.sql")"
      "rol özelliği|alter role sahip createrole|alter role sahip nocreaterole"
      "rol ayarı|alter role \"şükrü\" set work_mem='13MB'|alter role \"şükrü\" set work_mem='12MB'"
      "rol açıklaması|comment on role sahip is 'x'|comment on role sahip is 'Şema sahibi'"
      "üyelik|revoke \"okuyan grup\" from \"şükrü\"|grant \"okuyan grup\" to \"şükrü\" with admin option"
      "veritabanı ayarı|alter database \"Türkçe Örnek\" set statement_timeout='12min'|alter database \"Türkçe Örnek\" set statement_timeout='11min'"
      "tablo sahibi|alter table $o.bagli owner to postgres|alter table $o.bagli owner to sahip"
      "kolon varsayılanı|alter table $o.\"Yapı\" alter \"adı\" set default 'dolu'|alter table $o.\"Yapı\" alter \"adı\" set default 'boş'"
      "NOT NULL|alter table $o.bagli alter tarih drop not null|alter table $o.bagli alter tarih set not null"
      "silinen kolon yerine|alter table $o.silinmis_kolon rename c to d|alter table $o.silinmis_kolon rename d to c"
      "foreign key kuralı|alter table $o.bagli drop constraint bagli_yapi_fkey, add constraint bagli_yapi_fkey foreign key (yapi) references $o.\"Yapı\" on delete cascade deferrable initially deferred|alter table $o.bagli drop constraint bagli_yapi_fkey, add constraint bagli_yapi_fkey foreign key (yapi) references $o.\"Yapı\" on delete set null deferrable initially deferred"
      "domain kuralı|alter domain $o.yuzde drop constraint yuzde_check; alter domain $o.yuzde add constraint yuzde_check check (value between 0 and 101)|alter domain $o.yuzde drop constraint yuzde_check; alter domain $o.yuzde add constraint yuzde_check check (((value >= (0)::numeric) and (value <= (100)::numeric)))"
      "trigger durumu|alter table $o.\"Yapı\" enable trigger kapali_trigger|alter table $o.\"Yapı\" disable trigger kapali_trigger"
      "kapatılan RLS|alter table $o.\"Yapı\" disable row level security|alter table $o.\"Yapı\" enable row level security"
      "policy koşulu|alter policy \"yalnız açık\" on $o.\"Yapı\" using (d = 'kapalı')|alter policy \"yalnız açık\" on $o.\"Yapı\" using (d = 'açık')"
      "açıklama|comment on column $o.\"Yapı\".\"adı\" is 'x'|comment on column $o.\"Yapı\".\"adı\" is 'Görünen ad'"
      "ileri giden sequence|select nextval('$o.\"sayaç\"')|select setval('$o.\"sayaç\"', $(tanim "select last_value from $o.\"sayaç\""))"
      "sequence adımı|alter sequence $o.\"sayaç\" increment 6|alter sequence $o.\"sayaç\" increment 5"
      "large object içeriği|select lo_put(770001, 5, '\\x01')|select lo_put(770001, 5, substr(decode(repeat(md5('büyük'),1),'hex'),6,1))"
      "değişen fonksiyon gövdesi|create or replace function $o.\"değişti\"() returns trigger language plpgsql security definer set search_path=$o as 'begin return new; end'|$(tanim "select pg_get_functiondef('$o.\"değişti\"'::regproc)")"
      "değişen view|create or replace view $o.\"yapı_özet\" with (security_barrier) as select y.d, count(*) as adet, min(y.\"adı\") as son from $o.\"Yapı\" y left join $o.bagli b on b.yapi=y.id group by y.d|$(tanim "select 'create or replace view $o.\"yapı_özet\" with (security_barrier) as '||replace(pg_get_viewdef('$o.\"yapı_özet\"'::regclass), '||', '||')")"
      "materialized view yetkisi|revoke select on $o.\"yapı_mv\" from \"okuyan grup\"|grant select on $o.\"yapı_mv\" to \"okuyan grup\""
      "materialized view index'i|drop index $o.\"yapı_mv_id_idx\"|create unique index on $o.\"yapı_mv\" (id)"
      "enum değeri|alter type $o.durum rename value 'kapalı' to 'KAPALI'|alter type $o.durum rename value 'KAPALI' to 'kapalı'"
      "istatistik nesnesi|drop statistics $o.\"yapı_ist\"|create statistics $o.\"yapı_ist\" (dependencies) on d, oran from $o.\"Yapı\""
      "publication|alter publication \"yayın\" set (publish='insert, delete')|alter publication \"yayın\" set (publish='insert')"
      "bölüm sınırı dışı satır|update only $o.\"bolumlu_2025\" set veri='x' where id=1|update only $o.\"bolumlu_2025\" set veri='satır 1' where id=1"
      "özel SRID tanımı|update public.spatial_ref_sys set proj4text='+proj=longlat' where srid=990001|update public.spatial_ref_sys set proj4text='$(tanim 'select proj4text from public.spatial_ref_sys where srid=990001')' where srid=990001"
    )
    # FARK=1/3: only that third, so that three lanes can share the work
    local i=0 b=${FARK:-0/1}; for x in "${A[@]}"; do i=$((i + 1)); [ $((i % ${b#*/})) = $((${b%/*} % ${b#*/})) ] || continue; dene_ "${x%%|*}" "$(cut -d'|' -f2 <<<"$(tr '\n' ' ' <<<"$x")")" "$(x=${x#*|}; echo "${x#*|}")"; done
    ol "geri alınınca yine fark yok" "$(bak)" 0; grep '^fark' "$R" | head -5; exit $kotu
  ); kotu=$?; $Y iptal "$IS" >/dev/null; eski_mi "iptal" iptal
}
# a materialized view whose difference has no reason stops the switch
s_mview() {
  yolla "$(bozuk 's/^a_dogrula() {$/&\n  sql y "Türkçe Örnek" -c "alter materialized view \"ölçüm\".\"yapı_mv\" rename to m2; create materialized view \"ölçüm\".\"yapı_mv\" as select id, \"adı\" from \"ölçüm\".\"Yapı\" where id <= 499; drop materialized view \"ölçüm\".m2; create unique index on \"ölçüm\".\"yapı_mv\" (id)"/')"
  bekle "kesinti_onayi hata"; $Y kesinti "$IS"; bekle "gecis_onayi geri_alindi"; ol "eksik satırlı materialized view geçişi durdurur" "$(grep '^fark' "$KOK/$IS/rapor" | grep -c 'yapı_mv')" "$(grep -c '^fark' "$KOK/$IS/rapor")"; eski_mi "mview farkı"; }
bozuk() { serit -e "$1" >$D/b.sh; cmp -s $D/b.sh $D/y.sh && { echo "bozulamadı: $1" >&2; exit 1; }; echo "bash $D/b.sh"; } # sed expression -> the command of a script broken on purpose
patlat() { bozuk "s/^a_$1() {/a_$1() { hata \"deneme: $1\"; /"; }
# a failure at the start of every single step: the reason is told, and the server is what it was
s_her_adim() {
  local x; local l=${ADIMLAR:-onkontrol,yedek,yedek_dogrula,yedek_ac,paket,yeni,prova,kapi,durdur,dok,yukle,analiz,dogrula,gecis}; for x in ${l//,/ }; do
    yolla "$(patlat $x)" "$([ $x = prova ] && echo 1 || echo 0)" "$([ $x = temizle ] && echo 1 || echo 0)"; bekle "kesinti_onayi hata" # temizle: only after kalinti_kur, see s_kalinti
    if [ "$(d durum)" = kesinti_onayi ]; then $Y kesinti "$IS"; bekle "gecis_onayi dis_test hata geri_alindi"; if [ "$(d durum)" = gecis_onayi ]; then $Y gecis "$IS" "$(hostname)"; bekle "dis_test geri_alindi"; fi; fi
    ol "$x: neden yazıldı" "$(d hata)" "deneme: $x"; eski_mi "$x" "$(case $x in dok | yukle | analiz | dogrula | temizle | gecis | kdogrula | kac) echo geri_alindi ;; *) echo hata ;; esac)"
  done
}
# the power goes in every phase: all processes gone at once, nobody says goodbye; then the machine starts again
s_elektrik() {
  local ONEMSIZ='^. unlogged' # PostgreSQL itself empties unlogged tables when it was not closed properly
  local x b p l=${ANLAR:-yedek,yeni,prova,kesinti_onayi,dok,yukle,gecis_onayi,dis_test}; b=$(bozuk 's#^k_bitti() {#&\n  [ ! -e '$D'/elektrik ] || exit 0#')
  for x in ${l//,/ }; do
    rm -f $D/elektrik; yolla "$b" "$([ $x = prova ] && echo 1 || echo 0)"
    case $x in yedek | yeni | prova) adimda $x ;; *) bekle "kesinti_onayi hata"; [ $x = kesinti_onayi ] || $Y kesinti "$IS"; case $x in dok | yukle) adimda $x ;; gecis_onayi) bekle gecis_onayi ;; dis_test) bekle gecis_onayi; $Y gecis "$IS" "$(hostname)"; bekle dis_test ;; esac ;; esac
    touch $D/elektrik; systemctl stop $BEKCI.timer 2>/dev/null; systemctl kill -s KILL $BIRIM.service 2>/dev/null
    for p in /var/lib/postgresql/*/$AD "$KOK/$IS/deneme"; do p=$(head -1 $p/postmaster.pid 2>/dev/null) && [ -n "$p" ] && { pkill -9 -P "$p"; kill -9 "$p"; }; done; sleep 1; echo baska >"$KOK/$IS/d/acilis_no"; rm -f $D/elektrik
    # the boot: every cluster marked "auto" starts, then our unit, if it is there
    for p in /etc/postgresql/*/$AD; do [ "$(grep -v '^#' $p/start.conf | xargs)" != auto ] || systemctl start "postgresql@$(basename "$(dirname $p)")-$AD"; done; systemctl start $ACILIS
    if [ $x = kesinti_onayi ]; then ol "elektrik, $x: iş bekliyor" "$(d durum) $(istemci -c 'select 1')" "kesinti_onayi 1"; $Y kesinti "$IS"; bekle "gecis_onayi hata geri_alindi"; ol "yeniden başladıktan sonra taşıma da çalışır" "$(d durum)" gecis_onayi; $Y geri "$IS" "$(hostname)"; eski_mi "elektrik, $x"
    else ol "elektrik, $x: neden yazıldı" "$(d hata | grep -c 'yeniden başladı')" 1; eski_mi "elektrik, $x" "$(case $x in yedek | yeni | prova) echo hata ;; *) echo geri_alindi ;; esac)"; fi
    yolla; bekle "kesinti_onayi hata"; ol "elektrik, $x: yeni iş hazırlanabiliyor" "$(d durum) $(d hata)" "kesinti_onayi "; $Y iptal "$IS"
  done
}
# ---- the server takes an update meanwhile
kilitle() { perl -e 'use Fcntl; open(my $f,">>","/var/lib/dpkg/lock-frontend"); my $l=pack("s s x4 l! l! i x4",F_WRLCK,0,0,0,0); fcntl($f,F_SETLKW,$l) or die; $|=1; print "k\n"; sleep shift' "$1"; }
s_guncelleme_suruyor() { # another program holds the package lock
  local k; exec 7< <(kilitle 200); read -r k <&7; yolla; for ((k = 0; k < 900; k++)); do ! grep -qs 'paket işlemi sürüyor (perl)' "$KOK/$IS/log" || break; sleep 0.2; done; sleep 6; ol "sistem güncellemesinin bitmesi bekleniyor" "$(d durum) $(d adim)" "calisiyor paket"
  pkill -f 'lock-frontend.*F_WRLCK'; bekle "kesinti_onayi hata"; ol "bitince sürdü" "$(d durum) $(d hata)" "kesinti_onayi "; $Y iptal "$IS"; eski_mi "bekledi" iptal
  exec 7< <(kilitle 200); read -r k <&7; yolla "$(bozuk 's/^APT_DK=.*/APT_DK=0/')"; bekle "kesinti_onayi hata"; ol "bitmeyen güncelleme söylendi" "$(d hata | grep -c 'başka bir paket işlemi sürüyor (perl)')" 1; pkill -f 'lock-frontend.*F_WRLCK'; eski_mi "güncelleme bitmedi" hata; exec 7<&-; }
s_yeniden_kesintide() { # an update of the old major restarts its service while the data moves
  basla 0; $Y kesinti "$IS"; adimda "dok|yukle"; systemctl stop "postgresql@$ESKI-$AD"; systemctl start "postgresql@$ESKI-$AD"; ol "kesintide yine kimse giremez" "$(istemci -c 'select 1' | grep -c refused)" 1
  bekle "gecis_onayi geri_alindi"; echo "  sonuç: $(d durum) $(d hata)"; [ "$(d durum)" = geri_alindi ] || $Y geri "$IS" "$(hostname)"; eski_mi "kesintide servis yeniden başlatıldı"; }
s_yeniden_beklerken() { basla 0; $Y kesinti "$IS"; bekle "gecis_onayi geri_alindi"; systemctl start "postgresql@$ESKI-$AD"; bekle geri_alindi; ol "kendiliğinden fark edildi, neden yazıldı" "$(d hata | grep -c 'Eski PostgreSQL onay beklenirken')" 1; eski_mi "eski sunucu açıldı"
  basla 0; $Y kesinti "$IS"; bekle "gecis_onayi geri_alindi"; systemctl stop $BEKCI.timer; systemctl start "postgresql@$ESKI-$AD"; $Y gecis "$IS" "$(hostname)"; bekle geri_alindi; ol "geçişte de fark edildi" "$(d hata | grep -c 'Eski PostgreSQL onay beklenirken')" 1; eski_mi "eski sunucu açıldı, geçiş istendi"; }
s_yeni_durdu() { basla 0; $Y kesinti "$IS"; bekle "gecis_onayi geri_alindi"; $Y gecis "$IS" "$(hostname)"; bekle "dis_test geri_alindi"; systemctl stop "postgresql@$HEDEF-$AD"; bekle geri_alindi; ol "neden yazıldı" "$(d hata | grep -c 'Yeni PostgreSQL bu sırada')" 1; eski_mi "yeni sunucu durduruldu"; }
s_needrestart() { # after a library update needrestart restarts the services that used it, ours too
  basla 0; $Y kesinti "$IS"; adimda yukle; systemctl restart $BIRIM.service 2>/dev/null; bekle geri_alindi; sleep 3; ol "iş kendiliğinden yeniden başlamadı" "$(d durum) $(grep -c '== Veriler dökülüyor' "$KOK/$IS/log")" "geri_alindi 1"; eski_mi "servis yeniden başlatıldı"; }
s_paket_degisti() { # the chosen version is replaced by a newer one while the job waits. Uses the packages of $HEDEF: nobody else may
  local yeni; yeni=$(KESIN='' surum); local KESIN=${KESIN:?}
  guncel() { apt-get -o APT::Get::Upgrade-By-Source-Package=false install -y -qq "postgresql-$HEDEF=$yeni" "postgresql-client-$HEDEF=$yeni" >/dev/null 2>&1; }
  basla 0; guncel; $Y kesinti "$IS"; bekle "hata gecis_onayi geri_alindi"; ol "kesinti başlamadan duruldu" "$(d hata | grep -c "paketi değişmiş.*paket güncellemesi yapıldı")" 1; echo "  $(d hata)"; eski_mi "hedef paket değişti" hata
  $Y devam "$IS"; bekle "kesinti_onayi hata"; ol "seçilen sürümle sürdürüldü" "$(d durum) $(/usr/lib/postgresql/$HEDEF/bin/postgres --version | awk '{print $3}')" "kesinti_onayi $KESIN"
  $Y kesinti "$IS"; bekle "gecis_onayi geri_alindi"; guncel; bekle geri_alindi; ol "beklerken değişti: neden yazıldı" "$(d hata | grep -c "paket güncellemesi yapıldı")" 1; echo "  $(d hata)"; eski_mi "beklerken paket değişti"; }
ac_makine() { rm -f $D/kapanis; echo baska >"$KOK/$IS/d/acilis_no"; for p in /etc/postgresql/*/$AD; do [ "$(grep -v '^#' $p/start.conf | xargs)" != auto ] || systemctl start "postgresql@$(basename "$(dirname $p)")-$AD"; done; systemctl start $ACILIS; bekle "geri_alindi eski_acilmadi hata"; }
s_kapanis() { # the whole machine is shut down in the usual way: nothing is opened meanwhile, the start leads back
  local b p; b=$(bozuk 's#^kapaniyor() .*#kapaniyor() { [ -e '$D'/kapanis ]; }#'); yolla "$b"; bekle "kesinti_onayi hata"; $Y kesinti "$IS"; adimda yukle; touch $D/kapanis; systemctl stop $BEKCI.timer 2>/dev/null; systemctl stop $BIRIM.service; pg_ctlcluster $HEDEF $AD stop -m fast 2>/dev/null
  ol "makine kapanırken eski sunucu açılmaya çalışılmaz, iş yarım durumda kalır" "$(d durum) $(istemci -c 'select 1' | grep -c refused) $(pgrep -f -- "/$ESKI/bin/postgres.*$ESKI/$AD" | wc -l)" "calisiyor 1 0"
  ac_makine; ol "neden yazıldı" "$(d hata | grep -c 'yeniden başladı')" 1; eski_mi "makine kapandı"
  yolla "$b"; bekle "kesinti_onayi hata"; bitir; $Y geri "$IS" "$(hostname)" >/dev/null 2>&1 & bekle geri_aliniyor; touch $D/kapanis; systemctl stop $BIRIM.service; wait $!; pg_ctlcluster $HEDEF $AD stop -m fast 2>/dev/null; pg_ctlcluster $ESKI $AD stop -m fast 2>/dev/null
  ol "biten işten geri dönülürken makine kapanır: açılışta sürdürecek birim yerinde" "$(d durum) $(systemctl is-enabled $ACILIS 2>&1)" "geri_aliniyor enabled"; ac_makine; eski_mi "geri dönüş açılışta bitti" geri_alindi kalir; }
s_ayar_bozuk() { # files that are wrong only at the next start: the job would find out in the middle of the outage
  local c=/etc/postgresql/$ESKI/$AD; cp $c/postgresql.conf $D/p.once; cp $c/pg_hba.conf $D/h.once
  engeli() { $Y bilgi $PORT | grep -c "^bulgu.engel.$1"; }; duzelt() { cat $D/p.once >$c/postgresql.conf; cat $D/h.once >$c/pg_hba.conf; }
  echo 'work_mem = 4mbayt' >>$c/postgresql.conf; ol "ayar dosyasındaki hata baştan söylenir" "$(engeli 'Ayar dosyasında hata var.*kapanırsa bir daha açılmaz')" 1
  ol "hatalı ayarla iş başlamaz" "$($Y baslat $PORT "$(surum)" 0 "$(hex test)" "$(hex deneme_yonetici)" 127.0.0.1 0 2>&1 | grep -c '^is')$(istemci -c 'select 1')" 01; duzelt
  echo "shared_preload_libraries = 'pgdbm_yok'" >>$c/postgresql.conf; ol "kurulu olmayan kitaplık baştan söylenir" "$(engeli 'Ayar dosyasındaki kitaplık sunucuda yok.*pgdbm_yok')" 1; duzelt
  echo 'host all all bozuk' >>$c/pg_hba.conf; ol "pg_hba.conf hatası baştan söylenir" "$(engeli 'pg_hba.conf dosyasında hata var')" 1; duzelt; ol "düzelince engel kalmaz" "$(engeli .)" 0; }
s_ayar_degisti() { # days may pass before the outage: what the admin changed meanwhile must come along
  basla 0; sed -i '1i host all sonradan 127.0.0.1/32 trust' /etc/postgresql/$ESKI/$AD/pg_hba.conf; e -c "alter system set work_mem='7MB'" -c 'select pg_reload_conf()' -c 'create role sonradan login' -c 'create database sonradan_db owner sonradan'; sed -i 's/^wal_buffers/#&/' /etc/postgresql/$ESKI/$AD/postgresql.conf; e -c 'select pg_reload_conf()'; sleep 1; bitir
  ol "dosyadan kaldırılmış ama çalışan ayar da geldi, raporda yazıyor" "$(e -c 'show wal_buffers') $(grep -c 'bekleyen ayar.wal_buffers.dosyadan kaldırılmış' "$KOK/$IS/rapor")" "1MB 1"
  ol "sonradan yapılan ayar, kural, rol ve veritabanı geldi" "$(psql -wXqAt -h 127.0.0.1 -p $PORT -U sonradan -d sonradan_db -c 'show work_mem' 2>&1)" 7MB; $Y geri "$IS" "$(hostname)"; bekle geri_alindi; pg_dropcluster --stop $HEDEF $AD
  sed -i 's/^#wal_buffers/wal_buffers/' /etc/postgresql/$ESKI/$AD/postgresql.conf; sed -i 1d /etc/postgresql/$ESKI/$AD/pg_hba.conf; e -c 'drop database sonradan_db' -c 'drop role sonradan' -c 'alter system reset work_mem' -c 'select pg_reload_conf()'; eski_mi "sonradan yapılanlar kaldırılınca"; systemctl restart "postgresql@$ESKI-$AD"; }
s_ayri_disk() { # the job has a disk of its own: too small, then filled up during the outage
  mkdir -p "$KOK"; truncate -s 300M $D/k.img; mkfs.ext4 -q $D/k.img; mount -o loop $D/k.img "$KOK"; ol "küçük disk başlamadan söylendi" "$($Y plan $PORT "$(surum)" | grep -c "^engel.Boş alan yetmiyor: $KOK için")" 1; umount "$KOK"
  truncate -s 1600M $D/k2.img; mkfs.ext4 -qF $D/k2.img; mount -o loop $D/k2.img "$KOK"; basla 0; $Y kesinti "$IS"; adimda durdur; fallocate -l "$(($(df -B1 --output=avail "$KOK" | tail -1) - 4096))" "$KOK/dolgu" 2>/dev/null; dd if=/dev/zero of="$KOK/dolgu2" bs=4k 2>/dev/null
  bekle "geri_alindi gecis_onayi"; ol "işin diski doldu: neden yazıldı" "$(d hata | grep -c 'disk doldu')" 1; echo "  $(d hata)"; rm -f "$KOK"/dolgu*; eski_mi "işin diski doldu"; umount "$KOK"; }
s_liste() { # every version offered can really be chosen
  local v p x; $Y surumler $PORT 2>/dev/null | awk -F'\t' '$1=="surum" && $5==""{print $3 "\t" $2}' >$D/liste; ol "liste boş değil" "$([ -s $D/liste ] && echo evet)" evet
  while IFS=$'\t' read -r p v; do x=$($Y plan $PORT "$p" 2>&1 | sed -n 's/^engel\t//p'); echo "  $v: ${x:-uygun}"; done <$D/liste; }
# ---- a newer minor version of the same major. Changes the packages of $ESKI: nobody else may use them meanwhile
s_eski_postgis() { # the old server's PostGIS is older than the repo's: it must stay as it is until the switch and after
  local p n; p() { dpkg-query -W -f '${Package}=${Version} ' "postgresql-$ESKI*"; }; p=$(p); n=$(e -d 'Türkçe Örnek' -c 'select postgis_lib_version()'); basla 1; ol "eski sürümün PostGIS'i değişmedi ($n)" "$(p)" "$p"
  bitir; echo "  PostGIS $n -> $(istemci -d 'Türkçe Örnek' -c 'select postgis_lib_version()')"; ol "geçişten sonra da değişmedi" "$(p)" "$p"; $Y geri "$IS" "$(hostname)"; bekle geri_alindi; eski_mi "eski PostGIS'li sunucu" geri_alindi kalir; sifirla; }
s_kucuk() {
  local HEDEF=$ESKI x n y; eskit_eklenti; y=$(eklentiler); iz >$D/iz.once; basla 0; $Y kesinti "$IS"; bekle "dis_test geri_alindi"; ol "aynı küme yeni sürümle açık" "$(d durum) $(istemci -c 'show server_version' | cut -d' ' -f1)" "dis_test $(d yeni)"; echo "  kesinti: $(($(date +%s) - $(d kesinti_basladi))) sn"; $Y ac "$IS"
  ol "rapor temiz" "$(d durum) $(grep -c '^fark' "$KOK/$IS/rapor")" "tamam 0"; ic_hata; ol "eklentiler paketin sürümünde ($y)" "$(eklentiler | grep -c '|') $(d eklenti | grep -c 'postgis.* → ') $(d eklenti_kaldi)" "0 1 "; y=$(eklentiler); e -d 'Türkçe Örnek' -c 'create table kucuk_sonrasi as select 1 a'; $Y geri "$IS" "$(hostname)"; bekle geri_alindi
  ol "sonra yazılan da duruyor" "$(e -d 'Türkçe Örnek' -c 'select a from kucuk_sonrasi')" 1; e -d 'Türkçe Örnek' -c 'drop table kucuk_sonrasi'; ONEMSIZ='^. eklenti' eski_mi "küçük güncelleme geri alındı"; ol "güncellenen eklentiler kaldı" "$(eklentiler)" "$y"; eskit_eklenti
  ADIMLAR=yedek,eskipaket,kapi,guncelle,kdogrula,kac s_her_adim
  yolla "$(bozuk 's/^kat_al() {.*/&\n  [ "$1" = e ] || hata "deneme: paketten sonra"/')"; bekle kesinti_onayi; $Y kesinti "$IS"; bekle geri_alindi; eski_mi "yeni paketle hata"
  basla 0; $Y kesinti "$IS"; adimda guncelle; until fuser -s /var/lib/dpkg/lock; do sleep 0.02; done; sleep 0.5; systemctl kill -s KILL $BIRIM.service; bekle geri_alindi; eski_mi "paket kurulurken öldürüldü"
  yolla "$(bozuk 's/apt-get "${AYRI\[@\]}" -qq download "$p=$v"/false/; s/alter extension \\"/&yok_/')"; bekle "kesinti_onayi hata"; ol "eski paket depoda yokken kurulu dosyalardan yapıldı" "$(d durum) $(grep -c 'kurulu dosyalardan paketlendi' "$KOK/$IS/log")" "kesinti_onayi $(dpkg-query -W -f '${source:Package}\n' | grep -cx "postgresql-$ESKI")"
  $Y kesinti "$IS"; bekle "dis_test geri_alindi"; bash "$KOK/$IS/betik" ac "$IS"; ol "güncellenemeyen eklenti işi bozmaz, söylenir" "$(d durum) $(d eklenti) $(d eklenti_kaldi | grep -c postgis) $(grep -c 'eklenti güncellenemedi.*yok_' "$KOK/$IS/rapor")" "tamam  1 2"; $Y geri "$IS" "$(hostname)"; bekle geri_alindi; eski_mi "yeniden yapılan paketle geri alındı"; ol "paket dosyaları sağlam" "$(dpkg -V postgresql-$ESKI postgresql-client-$ESKI | head -3)" ""; }
s_hemen_onay() { # each approval comes while the part before is still closing, and once the service can not be started at all
  yolla "$(bozuk 's/^k_bitti() {/&\n  sleep 3/')"; bekle "kesinti_onayi hata"; $Y kesinti "$IS"; bekle "gecis_onayi geri_alindi"; $Y gecis "$IS" "$(hostname)"; bekle "dis_test geri_alindi"; $Y ac "$IS"; ol "beklemeden verilen onaylar" "$(d durum)" tamam; ic_hata; $Y geri "$IS" "$(hostname)"; bekle geri_alindi; sleep 4; eski_mi "hemen geri dönüldü" geri_alindi kalir; sifirla
  basla 0; $(bozuk 's/^  systemd-run --quiet --collect --unit="$BIRIM"/  false/') kesinti "$IS"; ol "başlatılamayan iş çalışıyor görünmez" "$(d durum) $(d hata)" "kesinti_onayi İş sunucuda başlatılamadı"; $Y iptal "$IS"; eski_mi "başlatılamadı" iptal; }
s_liste_okunamaz() { # the list of databases can not be read for a moment: nothing may look verified
  local a; for a in dok dogrula; do yolla "$(bozuk "s/^a_$a() {.*/&\n  dbler() { sql e postgres -c 'select 1\/0'; }/")"; bekle "kesinti_onayi hata"; $Y kesinti "$IS"; bekle "gecis_onayi geri_alindi"; eski_mi "$a: liste okunamadı"; echo "  $(d hata)"; done; }
s_fark_durdurur() { # the same through the real steps: one row changes on the target during the outage
  yolla "$(bozuk 's/^a_dogrula() {$/&\n  sql y "Türkçe Örnek" -c "update \\"ölçüm\\".bagli set tarih=tarih+1 where id=7"/')"; bekle "kesinti_onayi hata"
  $Y kesinti "$IS"; bekle "gecis_onayi geri_alindi"; ol "neden yazıldı" "$(d hata | grep -c 'fark buldu')" 1; ol "raporda yalnız o tablo var" "$(grep '^fark' "$KOK/$IS/rapor" | cut -f4)" '"ölçüm".bagli'
  ol "geçiş artık istenemez" "$($Y gecis "$IS" "$(hostname)" 2>&1)" "İş bu adımda değil"; eski_mi "fark bulundu"; }
bitir() { $Y kesinti "$IS"; bekle "gecis_onayi geri_alindi"; $Y gecis "$IS" "$(hostname)"; bekle "dis_test geri_alindi"; $Y ac "$IS"; ol "$ESKI üstünden $HEDEF açık" "$(d durum) $(istemci -c 'show server_version' | cut -d. -f1)" "tamam $HEDEF"; [ "$(d durum)" = tamam ] || { d hata; echo; tail -20 "$KOK/$IS/log"; }; ic_hata; }
ic_hata() { ol "betiğin kendisi hata vermedi" "$(grep -hE 'betik: (line|satır)|HATA: satır' "$KOK/$IS/log" | head -3)" ""; } # a loop whose source fails is silent otherwise
s_eski_is() { # 14 -> 17 -> 18: the first job can not be taken back while the second one stands
  local ilk iki; local HEDEF=17; basla 0; bitir; ilk=$IS; HEDEF=18; basla 0; bitir; iki=$IS
  ol "eski iş geri alınamaz" "$($Y geri "$ilk" "$(hostname)" 2>&1 | grep -c 'yeniden değişti')" 1; IS=$ilk; ol "eski işe ve sunucuya dokunulmadı" "$(d durum) $(istemci -c 'show server_version' | cut -d. -f1)" "tamam 18"
  IS=$iki; $Y geri "$IS" "$(hostname)"; bekle geri_alindi; ol "önce yenisi geri alınır" "$(d durum) $(istemci -c 'show server_version' | cut -d. -f1)" "geri_alindi 17"
  IS=$ilk; $Y geri "$IS" "$(hostname)"; bekle geri_alindi; pg_dropcluster --stop 17 $AD; pg_dropcluster --stop 18 $AD; eski_mi "sonra eskisi"; }
s_kesinti_oldur() { basla 0; $Y kesinti "$IS"; until [[ "$(d adim)" =~ ^(yukle|analiz|dogrula)$ ]]; do sleep 0.05; done; echo "  öldürülen adım: $(d adim)"
  ol "kesintide dışarıdan girilemez" "$(istemci -c 'select 1' | grep -c refused)" 1; systemctl kill -s KILL $BIRIM.service; bekle geri_alindi; eski_mi "iş öldürüldü"; }
s_geri_once() { basla 0; $Y kesinti "$IS"; bekle "gecis_onayi geri_alindi"; ol "yanlış sunucu adıyla geri dönüş yok" "$($Y geri "$IS" baska 2>&1)" "Sunucu adı eşleşmiyor"; $Y geri "$IS" "$(hostname)"; bekle geri_alindi; eski_mi "geçişten önce"; }
s_disk_dolu() { # the new cluster gets a file system of its own that is too small
  local v=/var/lib/postgresql/$HEDEF/$AD; export v
  yolla "$(bozuk 's#^a_dok() {$#&\n  bash '$D'/kucult.sh#')"; bekle "kesinti_onayi hata"; cat >$D/kucult.sh <<EOF
pg_ctlcluster $HEDEF $AD stop; v=$v; truncate -s 130M $D/kucuk.img; mkfs.ext4 -qF $D/kucuk.img; mkdir -p $D/m; mount -o loop $D/kucuk.img $D/m
cp -a $v/. $D/m/; umount $D/m; mount -o loop $D/kucuk.img $v; chown postgres: $v; chmod 700 $v; pg_ctlcluster $HEDEF $AD start
EOF
  $Y kesinti "$IS"; bekle "geri_aliniyor geri_alindi gecis_onayi"; SECONDS=0; bekle "geri_alindi gecis_onayi"; ol "neden yazıldı" "$(d hata | grep -c 'disk doldu')" 1; ol "dolu diskteki yeni sunucu geri dönüşü bekletmez ($SECONDS sn)" "$([ $SECONDS -lt 90 ] && echo evet)" evet; umount $v; rm -rf $v; eski_mi "disk doldu"; }
s_servis_acilmaz() { basla 0; $Y kesinti "$IS"; bekle "gecis_onayi geri_alindi"; ol "doğrulama temiz" "$(d durum)" gecis_onayi
  echo 'shared_buffers = bozuk' >/etc/postgresql/$HEDEF/$AD/conf.d/zz.conf; $Y gecis "$IS" "$(hostname)"; bekle geri_alindi; eski_mi "yeni servis açılmadı"; }
s_test_hatasi() { basla 0; $Y kesinti "$IS"; bekle "gecis_onayi geri_alindi"; $Y gecis "$IS" "$(hostname)"; bekle "dis_test geri_alindi"
  local h; h=$(PGPASSWORD=Çiğdem-1923 psql -XqAt -h 127.0.0.1 -p $PORT -U şükrü -d postgres -c "select 'girdi'" 2>&1)
  ol "denemede yalnız uygulama girer" "$(istemci -c 'show server_version' | cut -d. -f1) $([[ $h == *pg_hba.conf* && $h != *girdi* ]] && echo reddedildi)" "$HEDEF reddedildi"
  $Y test_hatasi "$IS"; eski_mi "dış deneme başarısız"; }
s_yazilamaz() { basla 0; $Y kesinti "$IS"; bekle "gecis_onayi geri_alindi"; $Y gecis "$IS" "$(hostname)"; bekle "dis_test geri_alindi"
  ol "yazma denemesi: neden söylenir" "$($(bozuk 's/insert into pg_temp.pgdbm_deneme/insert into pg_temp.yok/') ac "$IS" 2>&1 >/dev/null | tail -1)" "Yeni sunucuya deneme kaydı yazılamadı; işlem öncesine dönüldü"; eski_mi "yeni sunucuya yazılamadı"; }
s_sure_doldu() { yolla "$(bozuk 's/^GECIS_DK=60/GECIS_DK=0/')"; bekle "kesinti_onayi hata"; $Y kesinti "$IS"; bekle "gecis_onayi geri_alindi"
  local n; for ((n = 0; n < 40; n++)); do [ "$(d durum)" != geri_alindi ] || break; systemctl daemon-reload; sleep 1; done # others reload systemd all the time, the watch must see the time all the same
  bekle geri_alindi 100; ol "neden yazıldı" "$(d hata | grep -c 'onayı gelmedi')" 1; eski_mi "onay gelmedi"; }
s_sure_sonra() { # not at the first look of the watch and not never: when the time is really up
  local t; basla 0; $Y kesinti "$IS"; bekle "gecis_onayi geri_alindi"; t=$(($(date +%s) + 50)); printf '%s' $t >"$KOK/$IS/d/bekci"; sleep 45; ol "süre dolmadan beklenir" "$(d durum)" gecis_onayi
  bekle geri_alindi 200; ol "süre dolunca dönülür" "$(d hata | grep -c 'onayı gelmedi') $([ "$(grep -c "Eski sunucuya dönülüyor" "$KOK/$IS/log")" = 1 ] && [ "$(date +%s)" -ge $t ] && echo sonra)" "1 sonra"; eski_mi "süre sonra doldu"; }
s_tam() {
  local once mc r; once=$(e -c "select rolpassword from pg_authid where rolname='deneme_yonetici'"); mc=$(e -c 'show max_connections')
  e -c "alter system set log_statement='all'" -c "alter system set max_connections=$((mc + 7))" -c 'select pg_reload_conf()' >/dev/null; sleep 1; iz >$D/iz.once
  basla 1; ol "provada kesinleşmeyen view'lar söylenir" "$(d prova_belirsiz | grep -c 'Türkçe Örnek: ')" 1; $Y kesinti "$IS"; bekle "gecis_onayi geri_alindi"; ol "doğrulama temiz" "$(d durum) $(grep -c '^fark' "$KOK/$IS/rapor")" "gecis_onayi 0"; [ "$(d durum)" = gecis_onayi ] || { d hata; echo; tail -25 "$KOK/$IS/log"; }
  ol "yanlış sunucu adıyla geçiş yok" "$($Y gecis "$IS" baska 2>&1)" "Sunucu adı eşleşmiyor"
  $Y gecis "$IS" "$(hostname)"; bekle "dis_test geri_alindi"; $Y ac "$IS"; ol "yükseltme bitti" "$(d durum)" tamam; ic_hata
  ol "istemci aynı adres, port, kullanıcı ve parolayla yeni sürümde" "$(istemci -c 'show server_version' | cut -d. -f1)" "$HEDEF"; ol "parola özeti aynı" "$(e -c "select rolpassword from pg_authid where rolname='deneme_yonetici'")" "$once"
  ol "Türkçe parola da çalışıyor" "$(PGPASSWORD=Çiğdem-1923 psql -XqAt -h 127.0.0.1 -p $PORT -U şükrü -d 'Türkçe Örnek' -c 'show search_path' 2>&1)" '"ölçüm", public'
  ol "md5 parolalı eski kullanıcı da giriyor" "$(PGPASSFILE=$D/pgpass PGOPTIONS='-c client_min_messages=error' psql -wXqAt -h 127.0.0.1 -p $PORT -U eski_parola -d postgres -c 'select current_user' 2>&1)" eski_parola
  ol "sertifika, ayarlar, kurallar aynı" "$(SSL=require istemci -c 'select ssl from pg_stat_ssl where pid=pg_backend_pid()') $(e -c 'show shared_buffers') $(e -c 'show log_min_duration_statement') $(e -c 'show default_statistics_target') $(cmp /etc/postgresql/{$ESKI,$HEDEF}/$AD/pg_hba.conf && echo hba)" "t 64MB 5s 150 hba"
  ol "materialized view, view, sequence kullanılabilir" "$(e -d 'Türkçe Örnek' -c 'select count(*) from "ölçüm"."yapı_mv"') $(e -d 'Türkçe Örnek' -c 'select sum(adet) from "ölçüm"."yapı_özet"') $(e -d 'Türkçe Örnek' -c "select nextval('\"ölçüm\".\"sayaç\"')")" "500 20000 115"
  r=$KOK/$IS/rapor; ol "bekleyen ayarın çalışan değeri taşındı" "$(e -c 'show max_connections') $(grep -c "bekleyen ayar.max_connections" $r)" "$mc 1"
  ol "komut kaydı açık ama yüklenen parolalar yeni sunucunun günlüğünde yok" "$(e -c 'show log_statement') $(grep -acE 'Uzak-1299|SCRAM-SHA-256\$[0-9]' /var/log/postgresql/postgresql-$HEDEF-$AD.log)" "all 0"
  ol "rapor nesneleri, satırları ve sequence'leri sayar" "$(awk -F'\t' '$1=="sayim" && $2=="Türkçe Örnek" && $3=="tablo" {print ($4>5 && $4==$5)} $1=="satir" && $4 ~ /"Yapı"$/ {print $3,$5,$6} $1=="satir" && $4 ~ /"sayaç"$/ {print $3,$5,$6}' $r | paste -sd' ')" "1 sequence 110 110 tablo 20000 20000"
  ol "rapor view sonuçlarını karşılaştırır" "$(awk -F'\t' '$1=="gorunum" {sub(/^.*\./, "", $3); gsub(/"/, "", $3); sub(/[:,].*/, "", $6); print $3 "=" $6 "(" $4 "/" $5 ")"}' $r | grep -E '^(yapı_özet|sürüm_yazan|her_an|kendi_fonksiyonu|sıfıra_bölen)=' | sort | paste -sd' ')" "her_an=her çalıştığında başka sonuç veriyor(1/1) kendi_fonksiyonu=çalıştırılmadı(/) sürüm_yazan=farklı(1/1) sıfıra_bölen=iki sunucuda da hata veriyor (22012)(/) yapı_özet=aynı($(e -d 'Türkçe Örnek' -c 'select count(*) from "ölçüm"."yapı_özet"' | sed 's/.*/&\/&/'))"
  ol "yalnız bir sürümde hata veren view iki yönde de söylenir" "$(awk -F'\t' '$1=="gorunum" && $3 ~ /de_bozuk$/ {print $6}' $r | sort | paste -sd'|')" "$(printf 'farklı: eski sunucuda hata veriyordu (22012), yeni sunucuda çalışıyor\nfarklı: yeni sunucuda hata veriyor (22012)\n' | sort | paste -sd'|')"
  ol "sonucu farklı view onaydan önce söylenir" "$(d gorunum_farki | grep -oE 'sürüm_yazan|eskide_bozuk|yenide_bozuk' | sort | paste -sd' ')" "$(printf 'sürüm_yazan\neskide_bozuk\nyenide_bozuk\n' | sort | paste -sd' ')"
  ol "eski cluster kapalı ve korumalı" "$(pg_lsclusters -h | awk '$1=="'$ESKI'" && $2=="'$AD'"{print $4}') $(cat /etc/postgresql/$ESKI/$AD/start.conf)" "down disabled"
  e -d 'Türkçe Örnek' -c 'insert into "ölçüm".bagli(yapi,tarih) values (1, date $$2030-01-01$$)'
  $Y geri "$IS" "$(hostname)"; bekle geri_alindi; eski_mi "geçişten sonra" geri_alindi kalir; ol "geçişten sonra yazılan satır dökümde" "$(ls "$KOK/$IS/gecis-sonrasi" | grep -c .)" "$(($(e -c 'select count(*) from pg_database where datallowconn') + 1))"
  e -c 'alter system reset log_statement' -c 'alter system reset max_connections' -c 'select pg_reload_conf()' >/dev/null
}
s_geri_olur() { # the way back is itself killed halfway: before the switch, after it, and with nobody left to finish it
  basla 0; $Y kesinti "$IS"; bekle "gecis_onayi geri_alindi"; $Y geri "$IS" "$(hostname)" & bekle geri_aliniyor; systemctl kill -s KILL $BIRIM.service; wait $!
  ol "geçişten önce: ölüm günlükte" "$(grep -c 'yarıda kesildi' "$KOK/$IS/log")" 1; eski_mi "geçişten önce"
  basla 0; bitir; $Y geri "$IS" "$(hostname)"; bekle geri_aliniyor; systemctl kill -s KILL $BIRIM.service; bekle geri_alindi
  ol "geçişten sonra: ölüm günlükte" "$(grep -c 'yarıda kesildi' "$KOK/$IS/log")" 1; eski_mi "geçişten sonra" geri_alindi kalir
  local n; n=$(find "$KOK/$IS/gecis-sonrasi" -type f | wc -l); ol "döküm duruyor" "$([ "$n" -gt 4 ] && [ -n "$(d gecis_sonrasi)" ] && [ -z "$(d dokum_yok)" ] && echo evet)" evet
  pg_ctlcluster $ESKI $AD stop; printf geri_aliniyor >"$KOK/$IS/d/durum"; ol "yarım iş söyleniyor" "$($Y durum "$IS" | grep -c '^d.yarim.1$')" 1
  $Y geri "$IS" "$(hostname)"; eski_mi "elle sürdürüldü" geri_alindi kalir; ol "döküm yine duruyor" "$(find "$KOK/$IS/gecis-sonrasi" -type f | wc -l)" "$n"; }
# ---- extensions older than their package, and what an old PostGIS left behind
eklentiler() { e -d 'Türkçe Örnek' -c "select extname||' '||extversion||case when extversion<>default_version then ' | '||default_version else '' end from pg_extension join pg_available_extensions on name=extname where extname ~ '^postgis' order by 1"; }
eskit_eklenti() { # as if the package had been updated and the extension not: the version before, if there is a way from it
  e -d 'Türkçe Örnek' -c "update pg_extension x set extversion=(select source from pg_extension_update_paths(x.extname) join pg_available_extensions on name=x.extname and target=default_version where path is not null and source ~ '^[0-9]+[.][0-9]+[.][0-9]+$' and target ~ '^[0-9.]+$' and string_to_array(source,'.')::int[] < string_to_array(target,'.')::int[] order by string_to_array(source,'.')::int[] desc limit 1) where extname ~ '^postgis'"; }
kalinti_kur() { # beside the extension: the functions of its legacy.sql, which work and are used, and seven of an older version, which call what is gone
  { echo 'set client_min_messages=error; set search_path=public; set check_function_bodies=off;'; cat /usr/share/postgresql/$ESKI/contrib/postgis-*/legacy.sql; cat <<'SQL'
create function st_asgml(geometry) returns text language sql immutable strict as 'SELECT _ST_AsGML(2, $1, 15)';
create function st_asgml(integer, geometry) returns text language sql immutable strict as 'SELECT _ST_AsGML($1, $2, 15)';
create function st_asgml(geometry, integer) returns text language sql immutable strict as 'SELECT _ST_AsGML(2, $1, $2)';
create function st_asgml(integer, geometry, integer) returns text language sql immutable strict as 'SELECT _ST_AsGML($1, $2, $3)';
create function st_askml(geometry) returns text language sql immutable strict as 'SELECT _ST_AsKML(2, ST_Transform($1,4326), 15)';
create function st_askml(integer, geometry) returns text language sql immutable strict as 'SELECT _ST_AsKML($1, ST_Transform($2,4326), 15)';
create function st_askml(integer, geometry, integer) returns text language sql immutable strict as 'SELECT _ST_AsKML($1, ST_Transform($2,4326), $3)';
alter function st_asgml(geometry) owner to sahip; revoke execute on function st_asgml(geometry) from public; grant execute on function st_asgml(geometry) to "okuyan grup"; comment on function st_askml(geometry) is 'eski';
create view "ölçüm".eski_program as select id, astext(geom) yazi from "ölçüm"."Yapı"; create function "ölçüm".eski_cagri(geometry) returns text language plpgsql as 'begin return public.asgml($1); end';
SQL
  } | P -p $PORT -d 'Türkçe Örnek' -v ON_ERROR_STOP=1 -f - >/dev/null || { ol "eski PostGIS fonksiyonları" kurulamadı kuruldu; exit 1; }; }
s_guven() { # what a mere owner wrote may run with the rights of postgres only when it can do nothing but compute
  local u=/usr/share/postgresql/$ESKI/extension/pgdbm_deneme$S x
  printf "default_version = '1.0'\nrelocatable = true\nsuperuser = false\n" >$u.control; echo 'create function pgdbm_bir() returns int language sql immutable as $$ select 1 $$;' >$u--1.0.sql
  e -c 'create role guvenci login' -c 'create database guven owner guvenci template template0'
  P -p $PORT -d guven -v ON_ERROR_STOP=1 -v x="pgdbm_deneme$S" -f - <<'SQL' || ol "guven veritabanı" kurulamadı kuruldu
grant create on schema public to guvenci; set role guvenci; set search_path = public;
create table t(id int check (id > 0 and id < 1000000), ad text check (length(trim(ad)) > 0), gun date check (gun <= now() + interval '1 year'));
create function kendi(int) returns int language sql immutable as 'select $1';
create extension :"x"; create function uye(int) returns int language sql immutable as 'select $1'; alter extension :"x" add function uye(int);
create materialized view hesap as select count(*) n, max(id) m, lower(min(ad)) a, sum(id) filter (where id between 1 and 5) s from t;
create materialized view saatli as select now() z, to_char(current_date, 'YYYY') y, random() r from t;
create materialized view metin as select query_to_xml('select 1', false, false, '')::text x from t;
create materialized view tablo as select table_to_xml('t'::regclass, false, false, '')::text x from t;
create materialized view kendiyle as select kendi(id) x from t; create materialized view uyeyle as select uye(id) x from t;
create view ara as select kendi(id) x from t; create materialized view dolayli as select count(*) from ara;
reset role; create function yoneticinin(int) returns int language sql immutable as 'select $1'; create materialized view yonetici as select public.yoneticinin(id) x from public.t;
SQL
  (
    sed '/^k=\${1:-}/,$d' $D/y.sh >$D/f.sh; set --; . $D/f.sh; set +e; bul $PORT
    x=; for v in hesap saatli yonetici metin tablo kendiyle uyeyle dolayli; do if [ -z "$(yabanci e guven m "'public.$v'::regclass")" ]; then x+=" $v:evet"; else x+=" $v:hayır"; fi; done
    ol "çalıştırılmayanın nedeni söylenir" "$(yabanci e guven m "'public.dolayli'::regclass")" "public.dolayli${T}public.kendi"
    ol "yalnız hesap yapan sorgu yönetici olarak çalıştırılır" "$x" " hesap:evet saatli:evet yonetici:evet metin:hayır tablo:hayır kendiyle:hayır uyeyle:hayır dolayli:hayır"
    ol "olağan kurallar yüklemeyi durdurmaz" "$(yuklerken e guven)$(yuklerken e 'Türkçe Örnek')" ""; [ $kotu = 0 ]
  ) || kotu=$((kotu + 1))
  P -p $PORT -d guven -c 'set role guvenci' -c 'create table public.kurallı(id int check (public.kendi(id) > 0))'; [ "$ESKI" -lt 12 ] || P -p $PORT -d guven -c 'set role guvenci' -c 'create table public.hesaplı(id int, k int generated always as (public.uye(id)) stored)'
  P -p $PORT -d guven -c 'set role guvenci' -c 'create function public.bolum(int) returns int language sql immutable as $$ select $1 $$' -c 'create table public.bölümlü(id int) partition by list ((public.bolum(id)))'
  ol "bölüm anahtarındaki fonksiyon da sayılır" "$($Y bilgi $PORT | grep -c 'public.bolum (sahibi guvenci)')" 1; P -p $PORT -d guven -c 'drop table public.bölümlü' -c 'drop function public.bolum'
  ol "ön kontrol fonksiyonu ve sahibini söyler" "$($Y bilgi $PORT | grep -c $'^bulgu\tuyari\tAna sürüm geçişi.*public.kendi (sahibi guvenci)')" 1
  $Y baslat $PORT "$(surum)" 0 "$(hex test)" "$(hex deneme_yonetici)" 127.0.0.1 0 >/dev/null 2>$D/hata; ol "ana sürüm geçişi başlamaz" "$(grep -c 'public.kendi (sahibi guvenci)' $D/hata) $(grep -c 'public.uye (sahibi guvenci)' $D/hata)" "1 $([ "$ESKI" -lt 12 ] && echo 0 || echo 1)"
  P -q -p $PORT -d guven -c "drop extension pgdbm_deneme$S cascade" # the new version has no such package
  yolla "$(bozuk '/^yukleme_engeli() {/a return 0')" 1; bekle "kesinti_onayi hata"; ol "plan atlansa da yüklemeden önce durur" "$(d durum) $(d hata | grep -c 'public.kendi (sahibi guvenci)')" "hata 1"
  P -p $PORT -d guven -c 'alter function public.kendi(int) owner to postgres' -c 'drop table if exists public.hesaplı' -c 'refresh materialized view public.kendiyle'
  # a rule that came after the preparation: found before the outage begins
  basla 0; P -p $PORT -d guven -c 'set role guvenci' -c 'create function public.sonradan(int) returns int language sql immutable as $$ select $1 $$' -c 'create table public.sonra(id int check (public.sonradan(id) > 0))'
  $Y kesinti "$IS"; bekle "hata gecis_onayi geri_alindi"; ol "sonradan eklenen kural kesintiden önce görülür" "$(d durum) $(d hata | grep -c 'public.sonradan (sahibi guvenci)') $(d kesinti_basladi)" "hata 1 "; P -p $PORT -d guven -c 'drop table public.sonra' -c 'drop function public.sonradan'
  basla 1; bitir; ol "yönetici sahipliğini üstlenince geçilir" "$(istemci -d guven -c 'select count(*) from public.kurallı' 2>&1)" 0
  $Y geri "$IS" "$(hostname)"; bekle geri_alindi; e -c 'drop database guven' -c 'drop role guvenci'; rm -f $u*
}
s_eklenti() { # the update by itself: everything beside the extensions stays as it is, even what shares their schema
  local gis u=/usr/share/postgresql/$ESKI/extension/pgdbm_deneme$S; gis=$(ls /usr/share/postgresql/$ESKI/contrib/postgis-*/legacy.sql 2>/dev/null); [ -z "$gis" ] || { kalinti_kur; eskit_eklenti; }
  printf "default_version = '1.1'\nrelocatable = true\n" >$u.control; echo 'create function pgdbm_bir() returns int language sql as $$ select 1 $$;' >$u--1.0.sql; echo "do \$\$ begin perform 'a'::name || 'b'::text; end \$\$; create or replace function pgdbm_iki() returns int language sql as \$\$ select 2 \$\$;" >$u--1.0--1.1.sql
  e -d 'Türkçe Örnek' -c "create extension pgdbm_deneme$S version '1.0'" -c "create extension pg_stat_statements version '1.4'" -c "create function toplam(int, int) returns int language sql as 'select \$1+\$2'" -c 'create aggregate topla(int) (sfunc=toplam, stype=int)' \
    -c 'create role kotu' -c 'grant create on schema public to kotu' -c 'set role kotu' -c "create function tuzak(name, text) returns text language plpgsql as 'begin raise exception \$x\$PUSU\$x\$; end'" -c 'create operator public.|| (leftarg=name, rightarg=text, procedure=tuzak)'
  (
    sed '/^k=\${1:-}/,$d' $D/y.sh >$D/f.sh; set --; . $D/f.sh; set +e; bul $PORT; YV=$V YB=$B YP=$P YSOK=$OSOK J=$D/ek db='Türkçe Örnek'; mkdir -p $J/d; : >$J/log; : >$J/rapor
    bak() { katalog e "$db" | sort; sql e "$db" -c "select oid, oid::regprocedure, proowner, proacl::text, md5(prosrc) from pg_proc p where $EKSIZ and pronamespace>=2200 order by 1" -c 'select oid, oid::regoperator, oprowner from pg_operator where oprnamespace>=2200 order by 1' | grep -vE 'pgdbm_(bir|iki)'; }
    bak >$D/ek.once; eklenti_eski e "$db" >$J/eklenti; ad=$(cut -f1 $J/eklenti); ol "eski eklentiler bulundu" "$(xargs <<<"$ad")" "pg_stat_statements pgdbm_deneme$S${gis:+ postgis postgis_raster}"
    ol "düz güncelleme tuzağa düşerdi" "$(sql e "$db" -c 'begin read write' -c "set local search_path=public" -c "alter extension pgdbm_deneme$S update" 2>&1 | grep -c PUSU)" 1
    [ -z "$gis" ] || ol "korumasız güncelleme fark sayılır, geri alınır" "$(eklenti_sql "$V" postgis | sed 's/from pgdbm_yer loop/& continue;/' | sql e "$db" -f - 2>&1 | grep -c 'dışındaki nesneleri de değiştiriyor') $(eklenti_eski e "$db" | grep -c '^postgis')" "1 2"
    eklentiler_guncelle e; ol "hepsi paketin sürümünde" "$(eklenti_eski e "$db")$(oku eklenti_kaldi)" ""; cat $J/log | sed 's/^/  /'; bak >$D/ek.sonra; ol "eklenti dışında hiçbir şey değişmedi" "$(diff $D/ek.once $D/ek.sonra | head -5)" ""; ol "raporda" "$(grep -c 'eklenti sürümü' $J/rapor)" "$(grep -c . <<<"$ad")"
    e -d "$db" -c "update pg_extension set extversion='0.1' where extname='pg_stat_statements'" -c "update pg_extension set extversion='1.0' where extname='pgdbm_deneme$S'"; mv $J/eklenti $J/eklenti.x
    eklentiler_guncelle e; ol "yeni paketle gelen sürüm bekler" "$(oku eklenti)|$(oku eklenti_kaldi)" "|$db: pg_stat_statements 0.1, $db: pgdbm_deneme$S 1.0"; ol "nedenleri ayrı" "$(grep -c 'geçiş yolu yok' $J/rapor) $(grep -c 'geri dönüş yolu kapanmasın' $J/rapor)" "1 1"
    mv $J/eklenti.x $J/eklenti; eklentiler_guncelle e; ol "yolu olmayan söylenir, öteki güncellenir" "$(oku eklenti)|$(oku eklenti_kaldi)" "$db: pgdbm_deneme$S 1.0 → 1.1|$db: pg_stat_statements 0.1"
    e -d "$db" -c "update pg_extension set extversion='99999999999999999999..x' where extname='pg_stat_statements'"; ol "tuhaf sürüm yazısı ön kontrolü durdurmaz" "$($Y bilgi $PORT >/dev/null 2>&1; echo $?)" 0; exit $kotu
  ); kotu=$?; e -d 'Türkçe Örnek' -c "drop extension pgdbm_deneme$S" -c 'drop extension pg_stat_statements' -c 'drop operator public.||(name, text)' -c 'drop function tuzak(name, text)' -c 'drop aggregate topla(int)' -c 'drop function toplam(int, int)' -c 'revoke create on schema public from kotu' -c 'drop role kotu'; rm -f $u.control $u--*.sql; }
s_kalinti() { # the seven that can not run go, from the new server only, when asked for; the rest of the old functions stays
  local n x db='Türkçe Örnek'; [ -n "$(eklentiler | head -1)" ] || return 0; e -d "$db" -c 'select public.astext(null::public.geometry)' >/dev/null 2>&1 || kalinti_kur; iz >$D/iz.once
  say() { e -d "$db" -c "select count(*) from pg_proc p where pronamespace='public'::regnamespace and not exists (select from pg_depend where classid='pg_proc'::regclass and objid=p.oid and deptype='e')"; }; n=$(say)
  x=$($Y bilgi $PORT); ol "ön kontrolde listelenir" "$(grep -c '^kalinti' <<<"$x") $(grep -c '^bulgu.uyari.Çalışmayan eski PostGIS' <<<"$x") $(grep -c '^bulgu.bilgi.Eski programlar' <<<"$x")" "7 1 1"
  ol "önce: güncel fonksiyon çağrılamıyor" "$(e -d "$db" -c 'select st_asgml(st_makepoint(1,2))' 2>&1 | grep -c 'is not unique')" 1
  basla 1 1; ol "provada da denendi" "$(grep -c "çalışmayan 7 eski fonksiyon" "$KOK/$IS/log")" 1; bitir; ol "yalnız yedisi kaldırıldı" "$((n - $(say))) $(grep -c 'kaldırılan fonksiyon' "$KOK/$IS/rapor") $(grep -c '^fark' "$KOK/$IS/rapor")" "7 7 0"
  ol "güncel fonksiyon çalışıyor, eski program da" "$(e -d "$db" -c 'select st_asgml(st_makepoint(1,2)) is not null' -c 'select st_askml(st_setsrid(st_makepoint(1,2),4326)) is not null' -c 'select count(yazi)>0 from "ölçüm".eski_program' -c 'select "ölçüm".eski_cagri(st_makepoint(1,2)) is not null' 2>&1 | xargs)" "t t t t"
  ol "geri yükleme dosyası" "$({ echo 'begin;'; cat "$KOK/$IS"/kaldirilan/*.sql; echo "select count(*), count(*) filter (where proacl is not null and proowner='sahip'::regrole) from pg_proc p where proname ~ '^st_as[gk]ml\$' and prosrc ~ '_ST_As' and not exists (select from pg_depend where classid='pg_proc'::regclass and objid=p.oid and deptype='e'); rollback;"; } | P -p $PORT -d "$db" -v ON_ERROR_STOP=1 -f - 2>&1 | tail -1)" "7|1"
  $Y geri "$IS" "$(hostname)"; bekle geri_alindi; eski_mi "temizlikten sonra" geri_alindi kalir; sifirla; ADIMLAR=temizle s_her_adim; }
s_kapali_db() { local t; e -c 'create database kapali allow_connections false'; t=$($Y bilgi $PORT); ol "kapalı veritabanı ön kontrolde durdurur" "$(grep -c "^bulgu.engel.Bağlantıya kapalı.*kapali" <<<"$t")" 1
  ol "engel varken iş başlamaz" "$($Y baslat $PORT "$(surum)" 0 "$(hex test)" "$(hex deneme_yonetici)" 127.0.0.1 2>&1 | grep -c '^Engel var: Bağlantıya kapalı')" 1; e -c 'drop database kapali'; }
s_dokumsuz_geri() { # the dump of what came after the switch can not be written: go back all the same, and say so
  basla 0; $Y kesinti "$IS"; bekle "gecis_onayi geri_alindi"; $Y gecis "$IS" "$(hostname)"; bekle "dis_test geri_alindi"; $Y ac "$IS"; mkdir "$KOK/$IS/gecis-sonrasi"; chattr +i "$KOK/$IS/gecis-sonrasi"
  $Y geri "$IS" "$(hostname)"; bekle geri_alindi; chattr -i "$KOK/$IS/gecis-sonrasi"; eski_mi "döküm alınamadı" geri_alindi kalir; ol "verinin yeri söylendi" "$(d dokum_yok)" "/var/lib/postgresql/$HEDEF/$AD"; ol "yeni kümenin verisi duruyor" "$(ls "$(d dokum_yok)/PG_VERSION" | wc -l)" 1; }
s_saldirgan() { # somebody who may only make objects in one database tries to have something run as postgres
  local iz=/tmp/pgdbm-ele-gecti$S n gis; rm -f "$iz"; gis=$(ls /usr/share/postgresql/$ESKI/extension/postgis.control 2>/dev/null | wc -l)
  tuzak() { grep -ho 'TUZAK.*' "/var/log/postgresql/postgresql-$ESKI-$AD.log" "/var/log/postgresql/postgresql-$HEDEF-$AD.log" 2>/dev/null | sort | uniq -c | xargs; }
  e -c 'create role kotu login' -c 'create database tuzak owner kotu template template0'; [ "$gis" = 0 ] || e -d tuzak -c 'create extension postgis'
  e -d tuzak -c 'grant create on schema public to kotu'; P -p $PORT -d tuzak -v gis="$gis" -v ON_ERROR_STOP=1 -f - <<'SQL' || ol "tuzaklar" kurulamadı kuruldu
set role kotu; set search_path = public;
create function ses(n text) returns void language plpgsql as $$ begin if (select rolsuper from pg_catalog.pg_roles where rolname = current_user) then raise log 'TUZAK %', n; end if; end $$;
create function ekle(text, name, text) returns text language plpgsql as $$ begin perform public.ses('string_agg'); return coalesce($1 || $3, '') || $2; end $$;
create aggregate string_agg(name, text) (sfunc = ekle, stype = text);
create table kaynak(a int); insert into kaynak select generate_series(1, 10); create publication yayin for table kaynak;
\if :gis
create function st_xmin(box2d) returns float8 language plpgsql as $$ begin perform public.ses('st_xmin'); return 0; end $$;
create table harita(id int, g geometry(Point, 4326)); insert into harita select i, st_setsrid(st_makepoint(i, i), 4326) from generate_series(1, 50) i; create index on harita using gist (g);
\endif
create function say(int) returns int language plpgsql stable as $$ begin perform public.ses('materialized view'); return $1; end $$;
create materialized view bayat as select public.say(a) a from kaynak; insert into kaynak values (11);
SQL
  P -p $PORT -d tuzak -c 'set role kotu' -c $'create table public."x\n\\! touch '"$iz"$'\n"(a int)'
  ol "satır sonu olan ad ön kontrolde durdurur" "$($Y bilgi $PORT | grep -c $'^bulgu\tengel\tAdında')" 1
  yolla "$(bozuk 's/\[\[:cntrl:\]\]/a^b/g')"; bekle "kesinti_onayi hata"; [ "$(d durum)" = hata ] || { $Y kesinti "$IS"; bekle "gecis_onayi geri_alindi"; } # below 13 the backup is read table by table, so it already stops there
  ol "ön kontrol olmasa da ad komut olarak çalışmaz" "$(ls "$iz" 2>/dev/null) $(d durum | sed 's/^hata$/geri_alindi/')" " geri_alindi"
  P -p $PORT -d tuzak -c $'drop table public."x\n\\! touch '"$iz"$'\n"'
  basla 0; $Y kesinti "$IS"; bekle "gecis_onayi geri_alindi"
  ol "başkasının fonksiyonunu çağıran bayat view fark sayılır" "$(d durum) $(grep -c '^fark.*yönetici olarak çalıştırılamaz' "$KOK/$IS/rapor") $(grep -c '^fark' "$KOK/$IS/rapor")" "geri_alindi 1 1"
  P -p $PORT -d tuzak -c 'set role kotu' -c 'refresh materialized view public.bayat'
  basla 0; bitir; ol "hiçbir tuzak yönetici yetkisiyle çalışmadı" "$(tuzak)" ""
  $Y geri "$IS" "$(hostname)"; bekle geri_alindi; e -c 'drop database tuzak' -c 'drop role kotu'
}
s_sifre() { ol "günlüklerde parola ya da özeti yok" "$(grep -raEl 'Deneme-1453|Çiğdem-1923|Eski-1071|Uzak-1299|SCRAM-SHA-256\$[0-9]' "$KOK"/*/log "$KOK"/*/rapor "$KOK"/*/d "$KOK"/*/cikti 2>/dev/null; journalctl -u "$BIRIM" --no-pager 2>/dev/null | grep -aE 'Deneme-1453|Uzak-1299|SCRAM-SHA-256\$[0-9]')" ""; }

# lanes: each with its own clusters, side by side; the ones that change packages come last, alone
seritler() { # "serit|env|senaryolar" ...
  local x a=() i; for x in "$@"; do IFS='|' read -r i o c <<<"$x"; (env SERIT=$i $o bash "$0" hazirla $c temizle >/tmp/pgdbm-serit$i.log 2>&1) & a+=($!); done; wait "${a[@]}"
  for x in "$@"; do IFS='|' read -r i o c <<<"$x"; echo "##### $o: $c"; grep -vE '^geçti' /tmp/pgdbm-serit$i.log; printf '      %s geçti, %s hata\n' "$(grep -c '^geçti' /tmp/pgdbm-serit$i.log)" "$(grep -c '^HATA' /tmp/pgdbm-serit$i.log)"; grep -q '^SONUÇ: hepsi' /tmp/pgdbm-serit$i.log || kotu=$((kotu + 1)); done
}
hepsi() {
  seritler "1|FARK=1/3|fark fark_durdurur" "6|FARK=2/3|fark mview liste_okunamaz hemen_onay" "7|FARK=3/3|fark kapali_db saldirgan liste sifre" "2|ADIMLAR=onkontrol,yedek,yedek_dogrula,yedek_ac,paket,yeni,prova,kapi|her_adim sure_sonra" "8|ADIMLAR=durdur,dok,yukle,analiz,dogrula,gecis|her_adim" "3|ANLAR=yedek,yeni,prova,kesinti_onayi|elektrik" "9|ANLAR=dok,yukle,gecis_onayi,dis_test|elektrik" "4||kesinti_oldur geri_once disk_dolu servis_acilmaz test_hatasi yazilamaz sure_doldu geri_olur dokumsuz_geri" "10|ESKI=10 HEDEF=17|eklenti saldirgan" "11||eklenti kalinti" "12||guven" "5||tam eski_is guncelleme_suruyor yeniden_kesintide yeniden_beklerken yeni_durdu needrestart ayar_bozuk ayar_degisti kapanis ayri_disk"
  paketli
}
paketli() { # the lanes that change packages, one after the other
  paket 16 "$(eskisi 16)" || kotu=$((kotu + 1)); seritler "6|ESKI=16|eski_postgis kucuk"; paket 16 "$(yenisi 16)" || kotu=$((kotu + 1))
  seritler "7|ESKI=11 HEDEF=16 KESIN=$(eskisi 16 | sed 's/-.*//')|paket_degisti"; paket 16 "$(yenisi 16)" || kotu=$((kotu + 1))
}
yenisi() { apt-cache madison "postgresql-$1" | awk '/apt\.postgresql\.org/{print $3; exit}'; }
eskisi() { apt-cache madison "postgresql-$1" | awk '/apt\.postgresql\.org/{x=$3; sub(/-.*/,"",x); if (n && x!=n) {print $3; exit} n=x}'; }
paket() ( # major, version: with the extension packages that load into it
  sed '/^k=\${1:-}/,$d' $D/y.sh >$D/f.sh; m=$1 t=$2; set --; . $D/f.sh; set +e; V=$m; geriler() { false; }; apt_ozel; l=$(uyumlu "$m" "$t" "$(paketler "$m" "$t")"); apt-get -o APT::Get::Upgrade-By-Source-Package=false install -y -qq --allow-downgrades $l >/dev/null 2>&1; dpkg-query -W -f '  ${Package} ${Version}\n' "postgresql-$m" "postgresql-$m-postgis-3" )
matris() { # each source on its own lane, four at a time
  local v h l=(${@:-10 11 12 13 14 15 16 17 18}) a=() i=10
  for v in "${l[@]}"; do for h in ${HEDEFLER:-11 12 13 14 15 16 17 18 19}; do [ "$h" -le "$v" ] || a+=("$((i++)) $v $h"); done; done
  printf '%s\n' "${a[@]}" | xargs -P 4 -L 1 bash -c 'SERIT=$1 ESKI=$2 HEDEF=$3 bash "$0" hazirla tam sifre temizle >/tmp/pgdbm-serit$1.log 2>&1; printf "%s → %s\t%s\n" "$2" "$3" "$(tail -1 /tmp/pgdbm-serit$1.log)"; grep -vE "^(geçti|SONUÇ|==)" /tmp/pgdbm-serit$1.log' "$0" | tee /tmp/pgdbm-matris.log
  ol "sürüm çiftleri" "$(grep -c 'hepsi geçti' /tmp/pgdbm-matris.log)" "${#a[@]}"
}

while [ $# -gt 0 ]; do s=$1; shift; case $s in
  hazirla | temizle | hepsi | paketli) $s ;; eskit) paket "$1" "$(eskisi "$1")" || kotu=$((kotu + 1)); shift ;; yenile) paket "$1" "$(yenisi "$1")" || kotu=$((kotu + 1)); shift ;; matris) matris "$@"; break ;;
  *) echo "== $s"; "s_$s"; sifirla ;; esac; done
[ $kotu = 0 ] && echo "SONUÇ: hepsi geçti" || { echo "SONUÇ: $kotu hata"; exit 1; }
