#!/bin/bash
# pgdbm-yukselt: moves a PostgreSQL + PostGIS cluster to a newer version on this server.
# Runs as root on Debian/Ubuntu (postgresql-common, apt.postgresql.org).
#
# Rules this file keeps:
#  - the old data directory is never deleted, moved or written over; no pg_upgrade --link/--swap
#  - nothing is installed before a backup was taken AND opened
#  - one unexplained difference stops the switch; there is no "go on anyway"
#  - from the moment writes stop until access is open again, every failure, a lost app and a
#    reboot lead back to the old cluster by themselves (bitti, bekci, acilis)
#  - while the data moves the old cluster runs with its own config untouched, on a private socket
#
# By hand, if the app is gone:   bash /var/lib/pgdbm-yukselt/<is>/betik geri <is> <sunucu adı>
set -Eeuo pipefail
export LC_ALL=C.UTF-8 PATH=/usr/sbin:/usr/bin:/sbin:/bin DEBIAN_FRONTEND=noninteractive
export NEEDRESTART_MODE=l NEEDRESTART_SUSPEND=1 # apt must not restart services by itself
umask 077
BETIK=$(readlink -f "$0")
cd /

KOK=/var/lib/pgdbm-yukselt
BIRIM=pgdbm-yukselt-is
BEKCI=pgdbm-yukselt-bekci
ACILIS=/etc/systemd/system/pgdbm-yukselt-acilis.service
GECIS_DK=60 # minutes the switch may wait for its approval while the outage runs
TEST_DK=10  # minutes the app has to test the new cluster from outside
T=$'\t'

son() { printf '%s\n' "$*" >&2; exit 1; }
tek() { tr '\t\n\r' '   ' | sed 's/ *$//'; }
bulgu() { printf 'bulgu\t%s\t%s\t%s\n' "$1" "$2" "$(tek <<<"$3")"; }
kunye() { printf 'kunye\t%s\t%s\n' "$1" "$(tek <<<"$2")"; }
maske() { sed -uE "s/(password[ =]+)'[^']*'/\1'***'/Ig; s/(password=)[^ ']+/\1***/Ig; s/(SCRAM-SHA-256\\$|md5)[^ ']{20,}/\1***/g"; }

# ---------------------------------------------------------------- job state: one small file per key
is_ac() {
  [[ ${1:-} =~ ^[0-9]{8}-[0-9]{6}$ ]] || son "Geçersiz iş numarası"
  IS=$1 J=$KOK/$1
  [ -d "$J/d" ] || son "İş bulunamadı: $IS"
  V=$(oku v) AD=$(oku ad) VERI=$(oku veri) P=$(oku port) YV=$(oku yv) YP=$(oku yp) PV=$(oku pv)
  B=/usr/lib/postgresql/$V/bin YB=/usr/lib/postgresql/$YV/bin
  OSOK=$(oku osok) YSOK=/var/run/postgresql
  N=$(($(nproc) / 2)); [ "$N" -ge 1 ] || N=1; [ "$N" -le 8 ] || N=8
}
yaz() { printf '%s' "$2" | tek >"$J/d/.$1" 2>/dev/null && mv -f "$J/d/.$1" "$J/d/$1" 2>/dev/null || true; }
oku() { cat "$J/d/$1" 2>/dev/null || true; }
log() { printf '%s %s\n' "$(date +%T)" "$*" | maske >>"$J/log" 2>/dev/null || true; }
gunluk() { while IFS= read -r s; do log "  $s"; done; }

# adim <ad> <başlık> <fonksiyon>: a finished step is not run again
adim() {
  if grep -qs "${T}$1${T}tamam" "$J/adimlar"; then return 0; fi
  printf '%s\t%s\tbasla\t%s\n' "$(date +%s)" "$1" "$2" >>"$J/adimlar"
  yaz adim "$1"; yaz hata ""; log "== $2"
  "$3"
  printf '%s\t%s\ttamam\t%s\n' "$(date +%s)" "$1" "$2" >>"$J/adimlar"
}
hata() { yaz hata "$*"; log "HATA: $*"; exit 1; }
# calis <what failed, in words> <command>: output to the log, first error line to the user
calis() {
  local m=$1 k=0; shift; "$@" >"$J/cikti" 2>&1 </dev/null || k=$?
  if [ "$k" != 0 ] && grep -qE 'could not extend file|No space left' "$J/cikti"; then m="Sunucuda disk doldu. $m"; fi
  gunluk <"$J/cikti"; [ "$k" = 0 ] || hata "$m: $(grep -m1 -iE 'error|hata|fatal|panic|E:' "$J/cikti" | maske | cut -c1-400 || true)"
}
yakala() { local k=$?; [ -n "$(oku hata)" ] || yaz hata "$(oku adim) adımında komut başarısız oldu (satır $1, kod $k). Ayrıntı günlükte."; log "HATA: satır $1, kod $k"; }

# long work runs under systemd: it goes on when ssh drops or the app closes
kos() {
  yaz hata ""; yaz durum calisiyor
  systemctl reset-failed "$BIRIM.service" 2>/dev/null || true
  systemd-run --quiet --collect --unit="$BIRIM" -p TimeoutStopSec=300 -p "ExecStopPost=/bin/bash $J/betik bitti $IS" /bin/bash "$J/betik" "$@"
}
bekci_kur() { # dakika
  bekci_kapat
  systemd-run --quiet --collect --unit="$BEKCI" --on-active="$1m" /bin/bash "$J/betik" bekci "$IS"
  yaz bekci "$(($(date +%s) + $1 * 60))"
}
bekci_kapat() { systemctl stop "$BEKCI.timer" 2>/dev/null || true; yaz bekci ""; }
acilis_kur() { # a reboot during the outage must also lead back
  cat >"$ACILIS" <<EOF
[Unit]
Description=pgdbmanager: yarım kalan yükseltmeyi geri al
After=postgresql.service network.target
[Service]
Type=oneshot
ExecStart=/bin/bash $J/betik acilis $IS
[Install]
WantedBy=multi-user.target
EOF
  chmod 644 "$ACILIS"; systemctl daemon-reload; systemctl enable --quiet "$(basename "$ACILIS")"
}
acilis_kaldir() { [ -e "$ACILIS" ] || return 0; systemctl disable --quiet "$(basename "$ACILIS")" 2>/dev/null || true; rm -f "$ACILIS"; systemctl daemon-reload; }

# ---------------------------------------------------------------- talking to the clusters
pg() { runuser -u postgres -- env -i PATH="$PATH" LC_ALL=C.UTF-8 HOME=/var/lib/postgresql PGCLIENTENCODING=UTF8 PGAPPNAME=pgdbm-yukselt PGCONNECT_TIMEOUT=10 PGOPTIONS="${PGO:-}" "$@"; }
# sql <e|y> <db> <psql args>: e = old cluster, y = new cluster
sql() {
  local t=$1 d=$2; shift 2
  if [ "$t" = e ]; then pg "$B/psql" -XqAt -F "$T" -v ON_ERROR_STOP=1 -h "$OSOK" -p "$P" -d "dbname='${d//\'/\\\'}'" "$@"
  else pg "$YB/psql" -XqAt -F "$T" -v ON_ERROR_STOP=1 -h "$YSOK" -p "$YP" -d "dbname='${d//\'/\\\'}'" "$@"; fi
}
dbler() { sql "$1" postgres -c "select datname from pg_database where datallowconn order by datname collate \"C\""; }

bul() { # port -> V AD VERI of the running cluster on it
  local s; s=$(pg_lsclusters -h 2>/dev/null | awk -v p="$1" '$3==p && $4 ~ /^online/ {print $1,$2,$6}')
  [ "$(grep -c . <<<"$s")" = 1 ] || return 1
  read -r V AD VERI <<<"$s"; P=$1 B=/usr/lib/postgresql/$V/bin
  OSOK=$(pg_conftool -s "$V" "$AD" show unix_socket_directories 2>/dev/null | cut -d, -f1 | tr -d ' ' || true); OSOK=${OSOK:-/var/run/postgresql}
}
bos_port() { # first port from $1 that nobody listens on and no cluster has in its config
  local p=$1 dolu; dolu=$(ss -Hlnt | awk '{sub(/.*:/,"",$4); print $4}'; pg_lsclusters -h | awk '{print $3}')
  while grep -qx "$p" <<<"$dolu"; do p=$((p + 1)); done; echo "$p"
}

# ---------------------------------------------------------------- packages
KAYNAK=$(grep -rlsE '^[^#]*apt\.postgresql\.org' /etc/apt/sources.list /etc/apt/sources.list.d/ | head -1 || true)
apt_ozel() { # a private copy of the package lists: the server's own lists are not touched
  A=$(mktemp -d /tmp/pgdbm-apt.XXXXXX); trap 'rm -rf "$A"' EXIT; chmod 755 "$A"
  mkdir -p "$A/lists" "$A/cache/archives/partial"; cp -a /var/lib/apt/lists/. "$A/lists/" 2>/dev/null || true
  mkdir -p "$A/lists/partial"; chown _apt "$A/lists/partial" 2>/dev/null || true; chmod -R go+rX "$A"
  APT=(-o "Dir::State::lists=$A/lists" -o "Dir::Cache=$A/cache" -o Debug::NoLocking=1)
  apt-get "${APT[@]}" -o "Dir::Etc::sourcelist=$KAYNAK" -o Dir::Etc::sourceparts=- -o APT::Get::List-Cleanup=0 -qq update >&2
}
# same packages as the old major has, named for the new one, server and client pinned to $2
paketler() { # yeni major, tam paket sürümü
  local p h s
  while read -r p; do
    h=$(sed -E "s/-$V(-|\$)/-$1\1/" <<<"$p")
    case $h in
      "postgresql-$1" | "postgresql-client-$1") echo "$h=$2" ;;
      *) s=$(apt-cache "${APT[@]}" madison "$h" | awk 'NR==1{print $3}'); if [ -n "$s" ]; then echo "$h=$s"; else echo "YOK $h"; fi ;;
    esac
  done < <(dpkg-query -W -f '${db:Status-Abbrev}\t${Package}\n' "postgresql-$V*" "postgresql-client-$V" 2>/dev/null | awk '$1=="ii"{print $2}')
}
# names in the dynamic symbol table of a 64 bit ELF file: u = wanted from others, d = given to others
sembol() {
  perl -e 'my($w)=@ARGV; binmode STDIN; local $/; my $b=<STDIN>; exit 1 unless substr($b,0,6) eq "\x7fELF\x02\x01";
    my $o=unpack("Q<",substr($b,40,8)); my($z,$n)=unpack("vv",substr($b,58,4)); my @s=map{[unpack("VVQ<Q<Q<Q<V",substr($b,$o+$_*$z,48))]}0..$n-1;
    for my $d (grep{$_->[1]==11}@s){my $t=$s[$d->[6]]; for(my $i=0;$i<$d->[5];$i+=24){my($m,$x,$y,$h)=unpack("VCCv",substr($b,$d->[4]+$i,8)); next unless $m; print unpack("Z*",substr($b,$t->[4]+$m,512)),"\n" if ($h==0)==($w eq "u")}}' "$1" | sort -u
}
# apt lets an extension built for 18.7 go with server 18.6, and then it does not load. An extension of the
# repo can only ask for what the newest server there gives; what the chosen server lacks of that must not be asked.
# Takes the package list, gives it back with the newest extension packages that do load.
uyumlu() { # major, sunucu paketi, liste
  local son w=$A/deb x p v e t; son=$(apt-cache "${APT[@]}" madison "postgresql-$1" | awk '/apt\.postgresql\.org/ && !n++{print $3}')
  if [ "$(yukari "$son")" = "$(yukari "$2")" ]; then echo "$3"; return; fi
  mkdir -p "$w"; chmod 777 "$w"; al() { (cd "$w" && rm -f "$1"_*.deb && apt-get "${APT[@]}" -qq download "$1=$2" >/dev/null 2>&1 && mv "$1"_*.deb "$3"); }
  al "postgresql-$1" "$2" sec.deb && al "postgresql-$1" "$son" son.deb || { echo "ENGEL Paketler indirilemedi"; return; }
  for x in sec son; do dpkg-deb --fsys-tarfile "$w/$x.deb" | tar -xO "./usr/lib/postgresql/$1/bin/postgres" | sembol d >"$w/$x.sym"; done
  comm -13 "$w/sec.sym" "$w/son.sym" >"$w/eksik"
  while read -r x; do
    p=${x%%=*}; case $p in "postgresql-$1" | "postgresql-client-$1" | YOK*) echo "$x"; continue ;; esac
    e=1
    while read -r v; do
      al "$p" "$v" x.deb || continue; rm -rf "$w/x"; dpkg-deb -x "$w/x.deb" "$w/x"; t=
      while IFS= read -r so; do t+=$(comm -12 <(sembol u <"$so") "$w/eksik"); done < <(find "$w/x/usr/lib/postgresql" -name '*.so' 2>/dev/null)
      if [ -z "$t" ]; then echo "$p=$v"; e=0; break; fi
    done < <(apt-cache "${APT[@]}" madison "$p" | awk '{print $3}')
    [ "$e" = 0 ] || echo "ENGEL Depodaki $p paketleri PostgreSQL $(yukari "$son") için derlenmiş, $(yukari "$2") ile açılmıyor. $(yukari "$son") sürümünü seç."
  done <<<"$3"
}
# dener: prints "engel ..." / "ortak ..." / "yeni ..." for the given package list, changes nothing
dene() {
  local c yok; yok=$(sed -n 's/^ENGEL //p' <<<"$1"); if [ -n "$yok" ]; then echo "engel${T}$(tek <<<"$yok")"; return; fi
  yok=$(grep '^YOK' <<<"$1" || true)
  if [ -n "$yok" ]; then echo "engel${T}Depoda paketi yok: $(sed 's/^YOK //' <<<"$yok" | xargs)"; return; fi
  if ! c=$(apt-get "${APT[@]}" -s --allow-downgrades install $1 2>&1); then echo "engel${T}Paketler birlikte kurulamıyor: $(grep -E 'Depends|E:' <<<"$c" | head -3 | tek)"; return; fi
  awk -v v="$V" -v n="$(sed -nE 's/^postgresql-([0-9]+)=.*/\1/p' <<<"$1" | head -1)" -v t="$T" '
    $1=="Remv" {print "engel" t "Kurulum şu paketi kaldırıyor: " $2; next}
    $1=="Inst" && $3 ~ /^\[/ { if ($2 ~ "-" n "(-|$)") {gsub(/[\[\]]/,"",$3); sub(/^\(/,"",$4); print "yeni" t $2 " " $3 " → " $4; next}
                               if ($2 ~ "-" v "(-|$)") print "engel" t "Kurulum eski sürümün paketini değiştiriyor: " $2
                               else {gsub(/[\[\]]/,"",$3); sub(/^\(/,"",$4); print "ortak" t $2 " " $3 " → " $4}; next}
    $1=="Inst" {sub(/^\(/,"",$3); print "yeni" t $2 " " $3}' <<<"$c"
}
# 18.6-1.pgdg24.04+2 -> 18.6 ; 3.7.0+dfsg-3 -> 3.7.0
yukari() { sed -E 's/^[0-9]+://; s/[-+~].*//' <<<"$1"; }

# ---------------------------------------------------------------- pre-check: changes nothing
k_bilgi() {
  local port=${1:-5432} PGO='-c default_transaction_read_only=on' x
  [[ $port =~ ^[0-9]{2,5}$ ]] || son "Geçersiz port"
  . /etc/os-release
  kunye sunucu "$(hostname)"; kunye dagitim "$PRETTY_NAME"; kunye mimari "$(uname -m)"; kunye port "$port"
  [ "$(id -u)" = 0 ] || son "Betik root yetkisiyle çalışmalı"
  if ! command -v apt-get >/dev/null; then bulgu engel "Desteklenmeyen dağıtım" "$PRETTY_NAME: bu sürüm yalnız Debian ve Ubuntu'da çalışır."; return; fi
  [ "$(ps -p 1 -o comm= | xargs)" = systemd ] || bulgu engel "systemd yok" "Uzun işler ve otomatik geri dönüş systemd ile yürür."
  x=$(systemd-detect-virt -c 2>/dev/null || true); case $x in none | wsl | '') ;; *) bulgu engel "Konteyner içinde" "PostgreSQL bir $x konteynerinde çalışıyor; bu sürümde desteklenmiyor." ;; esac
  if pgrep -f 'patroni|repmgrd|pg_autoctl' >/dev/null; then bulgu engel "Yüksek erişilebilirlik kurulu" "Patroni, repmgr ya da pg_auto_failover çalışıyor; bu sürümde desteklenmiyor."; fi
  if ! command -v pg_lsclusters >/dev/null || ! bul "$port"; then
    bulgu engel "Cluster bulunamadı" "Bu sunucuda $port portunda çalışan, paketle kurulmuş bir PostgreSQL yok. Docker içindeki ya da elle derlenmiş kurulum desteklenmiyor."; return
  fi
  if ! sql e postgres -c 'select 1' >/dev/null 2>&1; then bulgu engel "Yerel bağlantı kurulamadı" "postgres kullanıcısı sunucunun içinden parolasız (peer) bağlanamıyor. pg_hba.conf'ta 'local all postgres peer' satırı gerekir."; return; fi
  kunye cluster "$V/$AD"; kunye veri_dizini "$VERI"; kunye ayar_dizini "/etc/postgresql/$V/$AD"; kunye servis "postgresql@$V-$AD"
  kunye surum "$(sql e postgres -c "select split_part(current_setting('server_version'),' ',1)")"
  kunye kimlik "$(sql e postgres -c 'select system_identifier from pg_control_system()')"
  [ "$V" -ge 12 ] || bulgu engel "Sürüm çok eski" "Bu sürüm PostgreSQL 12 ve üzerinden yükseltir."
  [ -n "$KAYNAK" ] || bulgu engel "Resmi paket deposu tanımlı değil" "Yönetici bir kez şunu çalıştırmalı: sudo apt install -y postgresql-common && sudo /usr/share/postgresql-common/pgdg/apt.postgresql.org.sh"

  local d PGIS=
  while IFS= read -r d; do
    printf 'db\t%s\t%s\n' "$(tek <<<"$d")" "$(sql e "$d" -c "select pg_database_size(oid), pg_encoding_to_char(encoding), datcollate,
      (select count(*) from pg_class c join pg_namespace n on n.oid=c.relnamespace where relkind in ('r','p') and nspname !~ '^pg_' and nspname<>'information_schema'),
      (select count(*) from pg_largeobject_metadata),
      (select coalesce(string_agg(extname||' '||extversion, ', ' order by extname),'') from pg_extension where extname<>'plpgsql') from pg_database where datname=current_database()")"
    x=$(sql e "$d" -c "select extversion from pg_extension where extname='postgis'"); PGIS=${x:-$PGIS}
    if [ -n "$x" ] && [ "${x%%.*}" -lt 3 ]; then bulgu engel "PostGIS 2 kullanılıyor" "$d: PostGIS $x. Bu sürüm PostGIS 3 ve üzerini taşır."; fi
    if [ "$(sql e "$d" -c "select count(*) from pg_extension where extname='postgis_topology'")" = 1 ] && [ "$(sql e "$d" -c 'select count(*) from topology.topology')" != 0 ]; then
      bulgu engel "Topology verisi var" "$d: PostGIS topology şemaları ek dönüşüm ister; bu sürümde desteklenmiyor."; fi
    x=$(sql e "$d" -c "select string_agg(indexrelid::regclass::text, ', ') from pg_index where not indisvalid"); [ -z "$x" ] || bulgu uyari "Geçersiz index" "$d: $x. Bunlar taşınmaz; gerekliyse önce REINDEX yap."
    x=$(sql e "$d" -c "select string_agg(srvname, ', ') from pg_foreign_server"); [ -z "$x" ] || bulgu bilgi "Uzak sunucu tanımı" "$d: $x. Tanımlar taşınır, uzaktaki veri taşınmaz."
    x=$(sql e "$d" -c "select string_agg(pubname, ', ') from pg_publication"); [ -z "$x" ] || bulgu uyari "Yayın (publication) var" "$d: $x. Tanım taşınır; aboneler yeni sunucuya yeniden bağlanmalı."
  done < <(dbler e)
  kunye postgis "$PGIS"

  s() { sql e postgres -c "$1"; }
  [ "$(s 'select pg_is_in_recovery()')" = f ] || bulgu engel "Bu bir kopya (replica)" "Yükseltme ana sunucuda yapılır."
  [ "$(s "select count(*) from pg_stat_replication where application_name<>'pg_basebackup'")" = 0 ] || bulgu engel "Bağlı kopya sunucu var" "Bu sunucuya bağlı replica var; bu sürümde desteklenmiyor."
  [ "$(s 'select count(*) from pg_subscription')" = 0 ] || bulgu engel "Abonelik (subscription) var" "Bu sunucu başka bir sunucudan veri alıyor; bu sürümde desteklenmiyor."
  [ "$(s 'select count(*) from pg_prepared_xacts')" = 0 ] || bulgu engel "Hazırlanmış işlem var" "Bekleyen PREPARE TRANSACTION işlemleri önce sonuçlandırılmalı."
  x=$(s "select string_agg(datname, ', ') from pg_database where not datallowconn and datname<>'template0'"); [ -z "$x" ] || bulgu engel "Bağlantıya kapalı veritabanı var" "$x. İçi okunamadığı için taşınamaz; önce bağlantıya açılmalı (ALTER DATABASE … ALLOW_CONNECTIONS true) ya da silinmeli."
  x=$(s "select string_agg(spcname, ', ') from pg_tablespace where spcname !~ '^pg_'"); [ -z "$x" ] || bulgu engel "Ayrı tablespace var" "$x. Bu sürümde desteklenmiyor."
  x=$(s "select string_agg(slot_name, ', ') from pg_replication_slots"); [ -z "$x" ] || bulgu uyari "Replication slot var" "$x. Slotlar taşınmaz, kullanan sistem yeniden kurulmalı."
  x=$(s "select string_agg(l, ', ') from regexp_split_to_table(current_setting('shared_preload_libraries'), '\s*,\s*') l where l not in ('','pg_stat_statements','auto_explain','pg_prewarm','passwordcheck')"); [ -z "$x" ] || bulgu engel "Arka planda çalışan eklenti" "$x. Kendi başına yazabilen eklentiler bu sürümde desteklenmiyor."
  [ "$(s 'select rolname from pg_roles where oid=10')" = postgres ] || bulgu engel "Kurucu kullanıcı postgres değil" "Bu sürümde desteklenmiyor."
  if [ "$V" -ge 15 ]; then [ "$(s "select datlocprovider from pg_database where datname='template0'")" = c ] || bulgu engel "ICU ile kurulmuş cluster" "Bu sürüm yalnız libc sıralamasıyla kurulmuş cluster'ı taşır."; fi
  x=$(s "select string_agg(distinct regexp_replace(sourcefile,'.*/',''), ', ') from pg_file_settings where name='port' and sourcefile !~ '/postgresql\.conf$'"); [ -z "$x" ] || bulgu engel "Port ayarı başka dosyada" "$x içinde. Port yalnız postgresql.conf'ta olmalı."
  [ "$(s "select current_setting('max_wal_senders')::int > 0 and current_setting('wal_level') <> 'minimal'")" = t ] || bulgu engel "Canlı yedek alınamıyor" "max_wal_senders ve wal_level ayarları pg_basebackup için yetmiyor."
  if ! pg "$B/psql" -XqAt -h "$OSOK" -p "$P" -d 'dbname=postgres replication=1' -c IDENTIFY_SYSTEM >/dev/null 2>&1; then bulgu engel "Canlı yedek izni yok" "pg_hba.conf'ta 'local replication postgres peer' satırı gerekir."; fi
  x=$(s "select count(*) from pg_authid where rolpassword like 'md5%'"); [ "$x" = 0 ] || bulgu uyari "Eski tip parola" "$x kullanıcının parolası md5 ile saklı. Çalışmaya devam eder, ama PostgreSQL 18'den beri kullanımdan kalkıyor."
  [ "$(s "select current_setting('archive_mode')")" = off ] || bulgu uyari "WAL arşivi açık" "Arşiv ayarı yeni sunucuya taşınmaz: aynı klasöre yazarsa eski arşivi bozar. Geçişten sonra yeni bir klasörle açılmalı."
  kunye rol_sayisi "$(s "select count(*) from pg_roles where rolname !~ '^pg_'")"
  kunye veri_boyutu "$(du -sb "$VERI" | cut -f1)"; kunye bos_alan "$(df -B1 --output=avail "$KOK" 2>/dev/null | tail -1 || df -B1 --output=avail /var/lib | tail -1)"
}

# versions that can really be installed here: official repo of this server + official version list
k_surumler() {
  local port=${1:-5432} m v t simdi l; [[ $port =~ ^[0-9]{2,5}$ ]] || son "Geçersiz port"
  bul "$port" || son "Bu portta çalışan cluster yok"; [ -n "$KAYNAK" ] || son "Resmi paket deposu tanımlı değil"
  apt_ozel; simdi=$(sql e postgres -c "select split_part(current_setting('server_version'),' ',1)")
  if /usr/lib/apt/apt-helper download-file https://www.postgresql.org/versions.json "$A/v.json" >/dev/null 2>&1; then printf 'resmi\t%s\n' "$(tek <"$A/v.json")"; fi
  # each version is tried on its own; a few at a time, so the list comes fast on a big list too
  while read -r m; do
    while read -r t; do
      v=$(yukari "$t"); [[ $v =~ ^[0-9]+\.[0-9]+$ ]] || continue
      [ "$(printf '%s\n%s\n' "$simdi" "$v" | sort -V | tail -1)" = "$v" ] && [ "$v" != "$simdi" ] || continue
      while [ "$(jobs -rp | wc -l)" -ge "$(nproc)" ]; do wait -n || true; done
      surum_dene "$m" "$t" "$v" >"$A/s.$v" &
    done < <(apt-cache "${APT[@]}" madison "postgresql-$m" | awk '/apt\.postgresql\.org/ {u=$3; sub(/-.*/,"",u); if (!(u in g)) {g[u]=1; print $3}}')
  done < <(apt-cache "${APT[@]}" pkgnames postgresql- | sed -nE 's/^postgresql-([0-9]+)$/\1/p' | awk -v v="$V" '$1>=v' | sort -rn)
  wait
  cat "$A"/s.* 2>/dev/null | sort -t"$T" -k2,2Vr
}
surum_dene() {
  local l; if [ "$1" = "$V" ]; then printf 'surum\t%s\t%s\t\tkucuk\n' "$3" "$2"; return; fi
  l=$(paketler "$1" "$2"); printf 'surum\t%s\t%s\t%s\t%s\n' "$3" "$2" "$(yukari "$(sed -n 's/.*-postgis-[0-9]*=//p' <<<"$l" | head -1)")" "$(dene "$l" | awk -F'\t' '$1=="engel" && !n++{print $2}')"
}

# what exactly will happen for one chosen version
k_plan() {
  local port=$1 t=$2 m l; [[ $port =~ ^[0-9]{2,5}$ && $t =~ ^[0-9]+\.[0-9]+-[0-9A-Za-z.+~]+$ ]] || son "Geçersiz sürüm"
  bul "$port" || son "Bu portta çalışan cluster yok"; m=${t%%.*}; [ "$m" -gt "$V" ] || son "Hedef sürüm mevcut sürümden büyük olmalı"
  apt_ozel; l=$(uyumlu "$m" "$t" "$(paketler "$m" "$t")"); dene "$l"
  if [ -n "$(pg_lsclusters -h | awk -v m="$m" -v a="$AD" '$1==m && $2!=a')" ] && [ "$(dpkg-query -W -f '${Version}' "postgresql-$m" 2>/dev/null)" != "$t" ]; then
    echo "engel${T}Bu sunucuda başka bir PostgreSQL $m cluster'ı var; paket değişince o da yeniden başlar."; fi
  if [ -n "$(pg_lsclusters -h | awk -v m="$m" -v a="$AD" '$1==m && $2==a')" ]; then hedef_bosalt_mi "$m" || echo "engel${T}Bu sunucuda $m/$AD cluster'ı zaten var. Gerekmiyorsa yönetici şunu çalıştırır: sudo pg_dropcluster $m $AD"; fi
  # backup + opened copy of it + dump + new cluster + 10%: each counted at the full size of the data
  local veri gerek bos; veri=$(du -sb "$VERI" | cut -f1); gerek=$((veri * 44 / 10 + 536870912)); bos=$(df -B1 --output=avail /var/lib | tail -1)
  printf 'disk\t%s\t%s\n' "$gerek" "$bos"; [ "$bos" -ge "$gerek" ] || echo "engel${T}Boş alan yetmiyor: $((gerek / 1048576)) MB gerekli, $((bos / 1048576)) MB var."
  printf 'port\t%s\n' "$(bos_port 5444)"
}
# a cluster left by an unfinished job of ours may be made again; one that ever went live may not
hedef_bosalt_mi() { local i; i=$(cat "/etc/postgresql/$1/$AD/pgdbm-yukselt" 2>/dev/null) && [ -d "$KOK/$i" ] && [ ! -e "$KOK/$i/d/acildi" ]; }

baska_is_yok() { # [is]: no other job may be on its way
  local e; for e in "$KOK"/*/d/durum; do [ "$e" != "$KOK/${1:-}/d/durum" ] || continue
    case $(cat "$e" 2>/dev/null) in calisiyor | kesinti_onayi | gecis_onayi | dis_test | geri_aliniyor) son "Bu sunucuda bitmemiş bir yükseltme var" ;; esac; done
}

# ---------------------------------------------------------------- start
k_baslat() { # port, paket sürümü, prova 0|1, kim (hex), test rolü (hex), test adresi
  local port=$1 t=$2 prova=$3 kim rol ip=$6 e
  [[ $prova =~ ^[01]$ && $4 =~ ^([0-9a-f]{2})*$ && $5 =~ ^([0-9a-f]{2})+$ && $ip =~ ^[0-9a-fA-F.:]+$ ]] || son "Geçersiz istek"
  kim=$(printf "$(sed 's/../\\x&/g' <<<"$4")"); rol=$(printf "$(sed 's/../\\x&/g' <<<"$5")"); [[ $rol != *[\"$'\n']* ]] || son "Geçersiz kullanıcı adı"
  mkdir -p "$KOK"; chmod 711 "$KOK"
  exec 9>"$KOK/kilit"; flock -n 9 || son "Bu sunucuda başka bir yükseltme başlatılıyor"
  baska_is_yok
  e=$(k_bilgi "$port" | awk -F'\t' '$1=="bulgu" && $2=="engel"{print $3}'); [ -z "$e" ] || son "Engel var: $(tek <<<"$e")"
  e=$(k_plan "$port" "$t" | awk -F'\t' '$1=="engel"{print $2}'); [ -z "$e" ] || son "Engel var: $(tek <<<"$e")"
  bul "$port"
  IS=$(date +%Y%m%d-%H%M%S) J=$KOK/$IS; mkdir -p "$J/d"; chmod 711 "$J"
  cat "$BETIK" >"$J/betik"; chmod 700 "$J/betik"
  fallocate -l 64M "$J/pay" 2>/dev/null || true # given back first when the disk is full
  yaz v "$V"; yaz ad "$AD"; yaz veri "$VERI"; yaz port "$P"; yaz osok "$OSOK"; yaz pv "$t"; yaz yv "${t%%.*}"; yaz yp ""; yaz prova "$prova"; yaz kim "$kim"; yaz test_rol "$rol"; yaz test_ip "$ip"
  yaz basladi "$(date +%s)"; yaz sunucu "$(hostname)"; yaz eski "$(sql e postgres -c "select split_part(current_setting('server_version'),' ',1)")"; yaz yeni "$(yukari "$t")"
  : >"$J/log"; : >"$J/adimlar"; : >"$J/rapor"
  cat >"$J/GERI-DONUS.txt" <<EOF
pgdbmanager açılmıyorsa eski PostgreSQL'e dönmek için bu sunucuda şunu çalıştır:

  sudo bash $J/betik geri $IS $(hostname)

Eski veri dizini: $VERI (hiç silinmez)
Eski veri dizini de açılmıyorsa: $J/yedek/veri fiziksel yedektir. Yazmalar durmadan önce alındı;
sonrasında yazılanlar $J/dump içindeki dökümde vardır (taşıma adımına gelindiyse).
EOF
  kos hazirla "$IS"; echo "is${T}$IS"
}

k_devam() { # is: go on after a failure in the preparation; the backup must still be of today
  is_ac "$1"; [ "$(oku durum)" = hata ] && [ -z "$(oku kesinti_basladi)" ] || son "Bu iş sürdürülemez"
  [ $(($(date +%s) - $(oku basladi))) -lt 86400 ] || son "İşin yedeği bir günden eski; yeni bir iş başlat"
  exec 9>"$KOK/kilit"; flock -n 9 || son "Bu sunucuda başka bir yükseltme başlatılıyor"
  baska_is_yok "$IS"
  cat "$BETIK" >"$J/betik"; yaz bitti ""; kos hazirla "$IS"
}

# ---------------------------------------------------------------- phase 1: online, nobody is disturbed
k_hazirla() {
  adim onkontrol "Ön kontrol" a_onkontrol
  adim yedek "Tam yedek alınıyor" a_yedek
  adim yedek_dogrula "Yedek dosyaları doğrulanıyor" a_yedek_dogrula
  adim yedek_ac "Yedek geçici kopyada açılıyor" a_yedek_ac
  adim paket "PostgreSQL $(oku yeni) kuruluyor" a_paket
  adim yeni "Yeni cluster hazırlanıyor" a_yeni
  if [ "$(oku prova)" = 1 ]; then adim prova "Prova: canlı sistem açıkken taşıma ve doğrulama" a_prova; fi
  yaz durum kesinti_onayi; log "Hazır. Kesinti onayı bekleniyor."
}
a_onkontrol() {
  local e; e=$(k_bilgi "$P" | awk -F'\t' '$1=="bulgu" && $2=="engel"{print $3}'); [ -z "$e" ] || hata "Engel var: $(tek <<<"$e")"
  systemctl show -p ActiveEnterTimestampMonotonic --value "postgresql@$V-$AD" >"$J/d/eski_acilis"
}
a_yedek() {
  rm -rf "$J/yedek"; install -d -o postgres -g postgres -m 700 "$J/yedek"
  calis "Yedek alınamadı" pg "$B/pg_basebackup" -h "$OSOK" -p "$P" -D "$J/yedek/veri" -Fp -X stream -c fast
  tar -C / -czf "$J/yedek/ayar.tar.gz" --ignore-failed-read "etc/postgresql/$V/$AD" etc/postgresql-common $(find /etc/systemd/system -maxdepth 1 -name 'postgresql*' | sed 's|^/||') \
    $(sql e postgres -c "select substr(setting,2) from pg_settings where name in ('ssl_cert_file','ssl_key_file','ssl_ca_file','ssl_crl_file') and setting like '/%'") 2>&1 | gunluk
  dpkg-query -W -f '${Package}\t${Version}\n' '*postgresql*' '*postgis*' 'libgeos*' 'libproj*' 'libgdal*' 'gdal*' 2>/dev/null | awk '$2' >"$J/yedek/paketler.txt"
  (cd "$J/yedek" && sha256sum ayar.tar.gz paketler.txt veri/backup_manifest >MANIFEST.sha256)
  yaz yedek_boyut "$(du -sb "$J/yedek" | cut -f1)"; log "Yedek: $J/yedek ($(du -sh "$J/yedek" | cut -f1))"
}
a_yedek_dogrula() {
  (cd "$J/yedek" && sha256sum --quiet -c MANIFEST.sha256)
  if [ -x "$B/pg_verifybackup" ]; then calis "Yedek bozuk" pg "$B/pg_verifybackup" "$J/yedek/veri"; else log "pg_verifybackup bu sürümde yok; açma denemesi yapılacak"; fi
}
a_yedek_ac() { # a copy is opened, the backup itself stays as it was taken
  local k=$J/deneme p d a b; deneme_kapat; rm -rf "$k"
  cp -a --reflink=auto "$J/yedek/veri" "$k"; p=$(bos_port 5444)
  install -d -o postgres -g postgres -m 700 "$k/soket"
  : >"$k/postgresql.auto.conf"; printf 'local all postgres peer\n' >"$k/pgdbm_hba.conf"
  # nothing that reaches outside: no archiving, no preload libraries, no subscriptions, no network
  cat >"$k/postgresql.conf" <<EOF
port = $p
listen_addresses = ''
unix_socket_directories = '$k/soket'
hba_file = '$k/pgdbm_hba.conf'
archive_mode = off
shared_preload_libraries = ''
max_logical_replication_workers = 0
autovacuum = off
shared_buffers = 128MB
max_connections = $(sql e postgres -c 'show max_connections')
max_locks_per_transaction = $(sql e postgres -c 'show max_locks_per_transaction')
EOF
  chown postgres: "$k"/{postgresql.conf,postgresql.auto.conf,pgdbm_hba.conf}
  pg "$B/pg_ctl" -D "$k" -l "$k/log" -w -t 600 start >/dev/null || { tail -5 "$k/log" | gunluk; hata "Yedek açılamadı. Kurulum başlatılmadı."; }
  while IFS= read -r d; do
    a=$(pg "$B/psql" -XqAt -h "$k/soket" -p "$p" -d "dbname='${d//\'/\\\'}'" -c "select count(*), coalesce(sum(relnatts),0) from pg_class where relkind in ('r','p','v','m','S') and relpersistence='p'")
    log "$d açıldı: $a (nesne|kolon)"
  done < <(dbler e)
  b=$(pg "$B/psql" -XqAt -h "$k/soket" -p "$p" -d postgres -c 'select count(*) from pg_database where datallowconn'); a=$(dbler e | grep -c .)
  deneme_kapat; rm -rf "$k"; [ "$a" = "$b" ] || hata "Yedekte $b veritabanı var, sunucuda $a."
}
deneme_kapat() { [ ! -e "$J/deneme/postmaster.pid" ] || pg "$B/pg_ctl" -D "$J/deneme" -m immediate -w stop >/dev/null 2>&1 || true; }

a_paket() {
  local l e f=/etc/postgresql-common/createcluster.d/pgdbm-yukselt.conf
  calis "Paket listesi güncellenemedi" apt-get -qq update; A=$(mktemp -d /tmp/pgdbm-apt.XXXXXX); chmod 755 "$A"; APT=(); l=$(uyumlu "$YV" "$PV" "$(paketler "$YV" "$PV")"); rm -rf "$A"; e=$(dene "$l"); sed 's/\t/: /' <<<"$e" | gunluk
  e=$(awk -F'\t' '$1=="engel"{print $2}' <<<"$e"); [ -z "$e" ] || hata "$(tek <<<"$e")"
  # the package must not make its own "main" cluster
  grep -qs '^include_dir' /etc/postgresql-common/createcluster.conf || hata "postgresql-common çok eski: createcluster.d desteklenmiyor"
  mkdir -p "$(dirname "$f")"; chmod 755 "$(dirname "$f")"; echo 'create_main_cluster = false' >"$f"; chmod 644 "$f"
  if ! apt-get install -y -qq --no-remove --allow-downgrades $l >"$J/apt.log" 2>&1; then rm -f "$f"; tail -15 "$J/apt.log" | gunluk; hata "Paket kurulumu başarısız"; fi
  rm -f "$f"; [ "$("$YB/postgres" --version | awk '{print $3}')" = "$(oku yeni)" ] || hata "Kurulan sürüm istenen sürüm değil"
  [ "$(systemctl show -p ActiveEnterTimestampMonotonic --value "postgresql@$V-$AD")" = "$(cat "$J/d/eski_acilis")" ] || log "UYARI: eski PostgreSQL paket kurulumu sırasında yeniden başladı"
  log "Kuruldu: $("$YB/postgres" --version)"
}

a_yeni() {
  yeni_ac
  local x d; rm -f "$J/eklentiler"
  # extensions, settings and access rules are checked now, long before the outage
  while IFS= read -r d; do
    x=$(comm -23 <(sql e "$d" -c 'select extname from pg_extension' | sort) <(sql y postgres -c 'select name from pg_available_extensions' | sort) | xargs)
    [ -z "$x" ] || hata "$d: hedef sürümde bulunmayan eklenti: $x"
    sql e "$d" -c 'select quote_ident(extname) from pg_extension' >>"$J/eklentiler"
  done < <(dbler e)
  sql y postgres -c 'drop database if exists pgdbm_ref' 2>/dev/null; sql y postgres -c 'create database pgdbm_ref template template0'
  while IFS= read -r x; do calis "$x eklentisi PostgreSQL $(oku yeni) ile açılmıyor" sql y pgdbm_ref -c "create extension if not exists $x cascade"; done < <(sort -u "$J/eklentiler")
  sql y postgres -c 'drop database pgdbm_ref'
  cp "$(sql e postgres -c 'show hba_file')" "$J/hba.asil"; cp "$(sql e postgres -c 'show ident_file')" "$J/ident.asil"
  cp "$J/hba.asil" "$(yayar pg_hba.conf)"; cp "$J/ident.asil" "$(yayar pg_ident.conf)"; chown postgres: "$(yayar pg_hba.conf)" "$(yayar pg_ident.conf)"
  x=$(sql y postgres -c "select string_agg('satır '||line_number||': '||error, '; ') from pg_hba_file_rules where error is not null"); kisitli_hba
  [ -z "$x" ] || hata "pg_hba.conf hedef sürümde geçersiz: $x"
}
yayar() { echo "/etc/postgresql/$YV/$AD/$1"; }
kisitli_hba() { # only postgres from inside; $1 = also the app's login from its address, for the test
  { echo 'local all postgres peer'; if [ "${1:-}" = test ]; then echo "host all \"$(oku test_rol)\" $(oku test_ip)/$([[ $(oku test_ip) == *:* ]] && echo 128 || echo 32) md5"; fi; } >"$(yayar pg_hba.conf)"
  chown postgres: "$(yayar pg_hba.conf)"; chmod 640 "$(yayar pg_hba.conf)"
}
yeni_ac() { # an empty new cluster, local only, with the old locale and the old settings that still exist
  local enc col cty x k
  k=/etc/postgresql/${YV:?}/${AD:?}
  if [ -e "$k/postgresql.conf" ]; then hedef_bosalt_mi "$YV" || hata "$YV/$AD cluster'ı bu işe ait değil"; pg_dropcluster --stop "$YV" "$AD"; fi
  [ ! -e "$k/pgdbm-yukselt" ] || rm -rf "$k" # pg_dropcluster leaves the files it does not know, and an old setting must not come back
  YP=$(bos_port 5444); yaz yp "$YP"
  IFS=$T read -r enc col cty < <(sql e postgres -c "select pg_encoding_to_char(encoding), datcollate, datctype from pg_database where datname='template0'")
  k=(); for x in messages monetary numeric time; do k+=("--lc-$x=$(sql e postgres -c "show lc_$x")"); done
  pg_createcluster "$YV" "$AD" -p "$YP" --start-conf=manual -e "$enc" --lc-collate="$col" --lc-ctype="$cty" "${k[@]}" >"$J/createcluster.log" 2>&1 || { tail -5 "$J/createcluster.log" | gunluk; hata "Yeni cluster oluşturulamadı"; }
  echo "$IS" >"$(yayar pgdbm-yukselt)"; kisitli_hba
  pg_conftool "$YV" "$AD" set listen_addresses localhost; calis "Yeni sunucu açılamadı" pg_ctlcluster "$YV" "$AD" start
  # settings written in the old config files; what the new version does not know is reported, not copied
  sql e postgres -c "select distinct on (name) name, setting from pg_file_settings where error is null and name not in
    ('port','listen_addresses','data_directory','hba_file','ident_file','external_pid_file','cluster_name','unix_socket_directories','stats_temp_directory','archive_mode','archive_command','archive_library','restore_command','primary_conninfo','primary_slot_name')
    order by name, seqno desc" >"$J/eski-ayarlar"
  sql y postgres -c 'select name from pg_settings' | sort >"$J/yeni-adlar"
  : >"$J/ayar-raporu"
  while IFS=$T read -r x k; do
    if grep -qx "${x,,}" <(tr 'A-Z' 'a-z' <"$J/yeni-adlar") || [[ $x == *.* ]]; then echo "$x = '${k//\'/\'\'}'"; else echo "$x = $k" >>"$J/ayar-raporu"; fi
  done <"$J/eski-ayarlar" >"$(yayar conf.d/pgdbm-eski-ayarlar.conf)"
  chown postgres: "$(yayar conf.d/pgdbm-eski-ayarlar.conf)"; chmod 644 "$(yayar conf.d/pgdbm-eski-ayarlar.conf)"
  [ ! -s "$J/ayar-raporu" ] || log "Yeni sürümde olmayan ayarlar taşınmadı: $(tek <"$J/ayar-raporu")"
  pg_ctlcluster "$YV" "$AD" restart || { tail -5 "/var/log/postgresql/postgresql-$YV-$AD.log" | gunluk; hata "Yeni cluster eski ayarlarla açılmadı"; }
  sql y postgres -c 'select 1' >/dev/null
}

# ---------------------------------------------------------------- moving one database
sikistir() { [ "$YV" -ge 16 ] && echo --compress=lz4 || echo --compress=1; }
kaynak_db() { echo "dbname='${1//\'/\\\'}'"; }
klasor() { printf '%s' "$1" | od -An -tx1 | tr -d ' \n'; } # any database name as a safe folder name
genel_tasi() { # roles with their password hashes, memberships, settings
  pg "$YB/pg_dumpall" -h "$OSOK" -p "$P" --globals-only >"$1/genel.sql"
  # the only line that may fail is known: the founding role is already there
  sed '/^CREATE ROLE postgres;$/d' "$1/genel.sql" | sql y postgres -f - 2>&1 >/dev/null | gunluk
}
db_dok() { # db, klasör
  rm -rf "$2/$(klasor "$1")"
  calis "$1 veritabanı dökülemedi" pg "$YB/pg_dump" -h "$OSOK" -p "$P" -d "$(kaynak_db "$1")" -Fd -j "$N" "$(sikistir)" --create --no-subscriptions ${SNAP:+--snapshot="$SNAP"} -f "$2/$(klasor "$1")"
}
db_yukle() { # --clean --create makes postgres and template1 anew too, so what was put in them comes along
  local m=postgres; [ "$1" != postgres ] || m=template1
  calis "$1 veritabanı yeni sürüme yüklenemedi" pg "$YB/pg_restore" -h "$YSOK" -p "$YP" -d "$m" --clean --if-exists --create --exit-on-error -j "$N" "$2/$(klasor "$1")"
}

# ---------------------------------------------------------------- comparing: facts that mean the same in every version
KATALOG=$(cat <<'SQL'
set search_path = pg_catalog; set datestyle='ISO, YMD'; set quote_all_identifiers = off;
with ns as (select oid, nspname, nspowner, nspacl from pg_namespace n where nspname !~ '^pg_' and nspname <> 'information_schema'),
e as (select classid, objid from pg_depend where deptype = 'e' and refclassid = 'pg_extension'::regclass),
c as (select c.*, format('%I.%I', nspname, relname) ad from pg_class c join ns on ns.oid = relnamespace
      where relkind in ('r','p','v','m','S','f') and not exists (select from e where classid='pg_class'::regclass and objid=c.oid)),
p as (select p.*, format('%I.%I(%s)', nspname, proname, pg_get_function_identity_arguments(p.oid)) ad from pg_proc p join ns on ns.oid=pronamespace
      where not exists (select from e where classid='pg_proc'::regclass and objid=p.oid)),
t as (select t.*, format('%I.%I', nspname, typname) ad from pg_type t join ns on ns.oid=typnamespace
      where typtype in ('e','d','c','r') and not exists (select from e where classid='pg_type'::regclass and objid=t.oid) and (typtype<>'c' or exists (select from pg_class x where x.oid=typrelid and x.relkind='c'))),
acl(tur, ad, acl) as (
  select 'yetki:'||case relkind when 'S' then 'sequence' else 'tablo' end, ad, coalesce(relacl, acldefault(case relkind when 'S' then 's'::"char" else 'r'::"char" end, relowner)) from c
  union all select 'yetki:kolon', c.ad||'.'||quote_ident(attname), attacl from c join pg_attribute a on attrelid=c.oid where attacl is not null
  union all select 'yetki:fonksiyon', ad, coalesce(proacl, acldefault('f', proowner)) from p
  union all select 'yetki:tip', ad, coalesce(typacl, acldefault('T', typowner)) from t
  union all select 'yetki:şema', nspname::text, coalesce(nspacl, acldefault('n', nspowner)) from ns
  union all select 'yetki:sunucu', srvname::text, coalesce(srvacl, acldefault('S', srvowner)) from pg_foreign_server
  union all select 'yetki:varsayılan', coalesce(nspname::text,'*')||'/'||defaclobjtype::text||'/'||pg_get_userbyid(defaclrole), defaclacl from pg_default_acl left join pg_namespace n on n.oid=defaclnamespace)
select tur, ad, coalesce(string_agg(format('%s→%s:%s%s', pg_get_userbyid(grantor), case grantee when 0 then 'PUBLIC' else pg_get_userbyid(grantee) end, privilege_type, case when is_grantable then '*' else '' end), ' ' order by pg_get_userbyid(grantor), grantee=0, pg_get_userbyid(grantee), privilege_type), '-')
  from acl left join lateral (select * from aclexplode(acl) x where privilege_type <> 'MAINTAIN') y on true group by 1,2
union all select 'şema', nspname::text, pg_get_userbyid(nspowner) from ns
union all select case relkind when 'S' then 'sequence' when 'v' then 'view' when 'm' then 'materialized view' when 'f' then 'foreign table' else 'tablo' end, ad,
  concat_ws(' ', relkind, relpersistence, 'sahip='||pg_get_userbyid(relowner), 'rls='||relrowsecurity||'/'||relforcerowsecurity, 'ayar='||coalesce(array_to_string(reloptions,','),''), 'kimlik='||relreplident::text, 'dolu='||relispopulated, 'bölüm='||relispartition, 'üst='||coalesce((select string_agg(inhparent::regclass::text, ',' order by inhseqno) from pg_inherits where inhrelid=c.oid),'')) from c
union all select 'kolon', c.ad||'.'||quote_ident(attname), concat_ws(' ', row_number() over (partition by c.oid order by attnum), format_type(atttypid, atttypmod), 'null='||not attnotnull, 'varsayılan='||atthasdef, 'kimlik='||attidentity::text, 'üretilmiş='||attgenerated::text, 'saklama='||attstorage::text, 'sıralama='||coalesce((select collname::text from pg_collation where oid=attcollation and attcollation<>100),''), 'istatistik='||coalesce(nullif(attstattarget,-1)::text,''), 'ayar='||coalesce((select string_agg(o, ',' order by o) from unnest(attoptions) o where o !~ '^pg_'),''))
  from c join pg_attribute a on attrelid=c.oid and attnum>0 and not attisdropped
union all select 'constraint', c.ad||'.'||quote_ident(conname), concat_ws(' ', contype, 'geçerli='||convalidated, condeferrable, condeferred, 'kolon='||coalesce((select string_agg(attname::text, ',' order by o) from unnest(conkey) with ordinality k(n,o) join pg_attribute on attrelid=conrelid and attnum=n),''),
  'hedef='||case when confrelid<>0 then confrelid::regclass::text else '' end, 'hedef kolon='||coalesce((select string_agg(attname::text, ',' order by o) from unnest(confkey) with ordinality k(n,o) join pg_attribute on attrelid=confrelid and attnum=n),''), confupdtype, confdeltype, confmatchtype) from c join pg_constraint on conrelid=c.oid where contype <> 'n'
union all select 'index', c.ad||'.'||quote_ident(i.relname), concat_ws(' ', am.amname, 'tekil='||indisunique, 'pk='||indisprimary, 'kural='||indisexclusion, 'cluster='||indisclustered, 'kimlik='||indisreplident, 'ifade='||(indexprs is not null), 'koşul='||(indpred is not null), 'ayar='||coalesce(array_to_string(i.reloptions,','),''),
  'kolon='||(select string_agg(coalesce(a.attname::text,'(ifade)')||' '||coalesce((select opcname::text from pg_opclass where oid=indclass[k-1]),'')||' '||coalesce(indoption[k-1],0), ',' order by k) from generate_series(1,indnatts) k left join pg_attribute a on a.attrelid=indrelid and a.attnum=indkey[k-1] and indkey[k-1]<>0))
  from c join pg_index x on indrelid=c.oid join pg_class i on i.oid=indexrelid join pg_am am on am.oid=i.relam where indisvalid
union all select 'sequence ayarı', ad, concat_ws(' ', format_type(seqtypid,null), seqstart, seqincrement, seqmax, seqmin, seqcache, seqcycle, 'kolon='||coalesce((select refobjid::regclass||'.'||refobjsubid from pg_depend d where d.classid='pg_class'::regclass and d.objid=c.oid and d.deptype in ('a','i') and refobjsubid>0 limit 1)::text,'')) from c join pg_sequence on seqrelid=c.oid where false
union all select 'sequence ayarı', ad, concat_ws(' ', format_type(seqtypid,null), seqstart, seqincrement, seqmax, seqmin, seqcache, seqcycle) from c join pg_sequence on seqrelid=c.oid
union all select 'fonksiyon', ad, concat_ws(' ', prokind, 'dönen='||coalesce(pg_get_function_result(p.oid),''), l.lanname, provolatile, proparallel, 'strict='||proisstrict, 'definer='||prosecdef, 'leakproof='||proleakproof, procost, prorows, 'sahip='||pg_get_userbyid(proowner), 'ayar='||coalesce(array_to_string(proconfig,','),''), 'gövde='||md5(prosrc), coalesce(probin,'')) from p join pg_language l on l.oid=prolang
union all select 'trigger', c.ad||'.'||quote_ident(tgname), concat_ws(' ', tgfoid::regprocedure, tgtype, tgenabled, tgdeferrable, tginitdeferred, 'koşul='||(tgqual is not null), 'kolon='||array_length(tgattr::int2[],1)) from c join pg_trigger on tgrelid=c.oid where not tgisinternal
union all select 'policy', c.ad||'.'||quote_ident(polname), concat_ws(' ', polcmd, polpermissive, (select string_agg(case r when 0 then 'PUBLIC' else pg_get_userbyid(r) end, ',' order by 1) from unnest(polroles) r), polqual is not null, polwithcheck is not null) from c join pg_policy on polrelid=c.oid
union all select 'rule', c.ad||'.'||quote_ident(rulename), concat_ws(' ', ev_type, ev_enabled, is_instead) from c join pg_rewrite on ev_class=c.oid where rulename<>'_RETURN'
union all select 'tip', ad, concat_ws(' ', typtype, 'sahip='||pg_get_userbyid(typowner), typnotnull, case when typbasetype<>0 then format_type(typbasetype,typtypmod) end, (select string_agg(enumlabel, ',' order by enumsortorder) from pg_enum where enumtypid=t.oid), (select string_agg(attname||' '||format_type(atttypid,atttypmod), ',' order by attnum) from pg_attribute where attrelid=typrelid and typrelid<>0 and attnum>0 and not attisdropped)) from t
union all select 'eklenti', extname::text, extnamespace::regnamespace::text from pg_extension
union all select 'uzak sunucu', srvname::text, concat_ws(' ', pg_get_userbyid(srvowner), md5(coalesce(array_to_string(srvoptions,','),''))) from pg_foreign_server
union all select 'kullanıcı eşlemesi', s.srvname||'/'||case umuser when 0 then 'PUBLIC' else pg_get_userbyid(umuser) end, left(md5(coalesce(array_to_string(umoptions,','),'')),8) from pg_user_mapping u join pg_foreign_server s on s.oid=umserver
union all select 'publication', pubname::text, concat_ws(' ', pg_get_userbyid(pubowner), puballtables, pubinsert, pubupdate, pubdelete, pubtruncate, (select string_agg(prrelid::regclass::text, ',' order by prrelid::regclass::text) from pg_publication_rel where prpubid=p.oid)) from pg_publication p
union all select 'event trigger', evtname::text, concat_ws(' ', evtevent, evtfoid::regprocedure, evtenabled, pg_get_userbyid(evtowner)) from pg_event_trigger v where not exists (select from e where classid='pg_event_trigger'::regclass and objid=v.oid)
union all select 'yorum', c.ad||coalesce('.'||(select quote_ident(attname) from pg_attribute where attrelid=c.oid and attnum=objsubid and objsubid>0),''), md5(description) from c join pg_description d on classoid='pg_class'::regclass and objoid=c.oid
union all select 'yorum:fonksiyon', ad, md5(description) from p join pg_description on classoid='pg_proc'::regclass and objoid=p.oid
union all select 'sayı', x, n::text from (
  select 'operator' x, count(*) n from pg_operator o join ns on ns.oid=oprnamespace where not exists (select from e where classid='pg_operator'::regclass and objid=o.oid)
  union all select 'cast', count(*) from pg_cast k where k.oid>=16384 and not exists (select from e where classid='pg_cast'::regclass and objid=k.oid)
  union all select 'collation', count(*) from pg_collation k join ns on ns.oid=collnamespace
  union all select 'text search', count(*) from pg_ts_config k join ns on ns.oid=cfgnamespace
  union all select 'istatistik nesnesi', count(*) from pg_statistic_ext k join ns on ns.oid=stxnamespace) q;
SQL
)
GENEL=$(cat <<'SQL'
set search_path = pg_catalog;
select 'rol', rolname::text, concat_ws(' ', 'super='||rolsuper, 'inherit='||rolinherit, 'createrole='||rolcreaterole, 'createdb='||rolcreatedb, 'login='||rolcanlogin, 'repl='||rolreplication, 'bypassrls='||rolbypassrls, 'limit='||rolconnlimit, 'bitiş='||coalesce((rolvaliduntil at time zone 'UTC')::text,''), 'parola='||case when rolpassword is null then 'yok' else left(md5(rolpassword),8) end) from pg_authid where rolname !~ '^pg_'
union all select 'üyelik', r.rolname||' → '||m.rolname, 'admin='||bool_or(admin_option) from pg_auth_members a join pg_authid r on r.oid=roleid join pg_authid m on m.oid=member where m.rolname !~ '^pg_' group by 1,2
union all select 'rol/veritabanı ayarı', coalesce(rolname::text,'*')||'@'||coalesce(datname::text,'*'), array_to_string(array(select unnest(setconfig) order by 1),' ') from pg_db_role_setting left join pg_authid r on r.oid=setrole left join pg_database d on d.oid=setdatabase
union all select 'veritabanı', datname::text, concat_ws(' ', pg_get_userbyid(datdba), pg_encoding_to_char(encoding), datcollate, datctype, 'şablon='||datistemplate, 'limit='||datconnlimit,
  (select string_agg(format('%s:%s%s', case grantee when 0 then 'PUBLIC' else pg_get_userbyid(grantee) end, privilege_type, case when is_grantable then '*' else '' end), ' ' order by grantee=0, pg_get_userbyid(grantee), privilege_type) from aclexplode(coalesce(datacl, acldefault('d', datdba))))) from pg_database where datname<>'template0';
SQL
)
# Writes one query per table: exact row count and a sum of md5 over all rows, in any order.
# Floats go through their binary form; date, bytea and money texts are pinned by the session settings.
OZET_URET=$(cat <<'SQL'
set search_path = pg_catalog;
with k as (select c.oid, relkind, format('%I.%I', nspname, relname) ad, pg_total_relation_size(c.oid) boy,
    (select extcondition[array_position(extconfig, c.oid)] from pg_extension where c.oid = any(extconfig) limit 1) kosul,
    exists (select from pg_depend where classid='pg_class'::regclass and objid=c.oid and deptype='e') ek
  from pg_class c join pg_namespace n on n.oid=relnamespace where nspname !~ '^pg_' and nspname<>'information_schema' and (relkind='r' or relkind='m' and relispopulated)),
s as (select k.*, 'ROW('||coalesce((select string_agg(case when atttypid=700 then format('encode(float4send(%I),''hex'')',attname) when atttypid=701 then format('encode(float8send(%I),''hex'')',attname)
      when atttypid in (1021,1022) then format('encode(array_send(%I),''hex'')',attname) else quote_ident(attname) end, ',' order by attnum) from pg_attribute where attrelid=k.oid and attnum>0 and not attisdropped),'')||')::text' satir from k where not ek or kosul is not null)
select boy||E'\t'||format('select %L, %L, count(*), coalesce(sum((''x''||left(h,16))::bit(64)::bigint::numeric),0)||''/''||coalesce(sum((''x''||right(h,16))::bit(64)::bigint::numeric),0) from (select md5(%s) h from only %s %s) s;',
  case relkind when 'm' then 'matview' else 'satır' end, ad, satir, ad, translate(coalesce(kosul,''), E'\n\r', '  ')) from s order by boy desc;
SQL
)
OZET_BAS="set search_path=pg_catalog; set timezone='UTC'; set datestyle='ISO, YMD'; set intervalstyle='postgres'; set bytea_output='hex'; set extra_float_digits=1; set lc_monetary='C'; set row_security=off; set statement_timeout=0; set max_parallel_workers_per_gather=4;"

# karsilastir <db> <eski çıktı> <yeni çıktı> : key = first two fields, rest = value
karsilastir() {
  awk -F'\t' -v OFS='\t' -v db="$1" '
    { a=$1 OFS $2; v=$3; for(i=4;i<=NF;i++) v=v " / " $i }
    FNR==NR { e[a]=v; next } { y[a]=v }
    END { for(a in e) if(!(a in y)) print tur(a), db, a, "yeni sunucuda yok"; else if(e[a]!=y[a]) print tur(a), db, a, "eski: " e[a] "  |  yeni: " y[a]
          for(a in y) if(!(a in e)) print "fark", db, a, "eski sunucuda yok" }
    function tur(a) { return (a ~ /^matview\t/ && (a in y)) ? "beklenen" : "fark" }' "$2" "$3"
}
db_dogrula() { # db: writes to $R; $SNAP set = compare against that snapshot of the live system
  local d=$1 w=$J/dogrula/$(klasor "$1") i t enc ps
  rm -rf "$w"; install -d -o postgres -g postgres -m 700 "$J/dogrula" "$w"
  local bas=""; [ -z "${SNAP:-}" ] || bas="begin isolation level repeatable read read only; set transaction snapshot '$SNAP';"
  # 1. catalogs
  sql e "$d" -c "$KATALOG" >"$w/kat.e0" & ps=($!); sql y "$d" -c "$KATALOG" >"$w/kat.y0" & ps+=($!)
  pg "$YB/pg_dump" -h "$OSOK" -p "$P" -d "$(kaynak_db "$d")" -s --no-subscriptions >"$w/sema.e" & ps+=($!)
  for i in "${ps[@]}"; do wait "$i" || hata "$d: katalog okunamadı"; done
  sort "$w/kat.e0" >"$w/kat.e"; sort "$w/kat.y0" >"$w/kat.y"; karsilastir "$d" "$w/kat.e" "$w/kat.y" >>"$R"
  # 2. the old schema, made anew in an empty database of the new version, must dump the same text as
  #    the target. Both texts come from one version, so its own way of writing views does not matter.
  enc=$(sql y "$d" -c "select pg_encoding_to_char(encoding) from pg_database where datname=current_database()")
  sql y postgres -c 'drop database if exists pgdbm_ref' 2>/dev/null; sql y postgres -c "create database pgdbm_ref template template0 encoding '$enc' lc_collate 'C' lc_ctype 'C'"
  { echo 'set synchronous_commit=off;'; cat "$w/sema.e"; } | sql y pgdbm_ref -f - 2>&1 >/dev/null | gunluk # thrown away below, need not reach the disk
  pg "$YB/pg_dump" -h "$YSOK" -p "$YP" -d dbname=pgdbm_ref -s --no-subscriptions >"$w/sema.r0" & ps=($!)
  pg "$YB/pg_dump" -h "$YSOK" -p "$YP" -d "$(kaynak_db "$d")" -s --no-subscriptions >"$w/sema.y0" & ps+=($!)
  for i in "${ps[@]}"; do wait "$i" || hata "$d: şema dökülemedi"; done
  for t in r y; do sed -E '/^\\(un)?restrict /d' "$w/sema.${t}0" >"$w/sema.$t"; done
  sql y postgres -c 'drop database pgdbm_ref'
  if ! diff "$w/sema.r" "$w/sema.y" >"$w/sema.fark"; then grep -m40 '^[<>]' "$w/sema.fark" | maske | while IFS= read -r t; do printf 'fark\t%s\tşema metni\t%s\t%s\n' "$d" "$([ "${t:0:1}" = '<' ] && echo eski || echo yeni)" "$(tek <<<"${t:2}")"; done >>"$R"; fi
  # 3. data: every table, every row, both sides at the same time
  sql e "$d" -c "$OZET_URET" >"$w/sorgu"
  if [ -z "${SNAP:-}" ]; then sql e "$d" -c "set search_path=pg_catalog; select E'1\t'||format('select ''sequence değeri'', %L, last_value, is_called from %I.%I;', format('%I.%I',nspname,relname), nspname, relname) from pg_class c join pg_namespace n on n.oid=relnamespace where relkind='S' and nspname !~ '^pg_' order by 1" >>"$w/sorgu"; fi
  echo "1${T}select 'large object', 'hepsi', count(*), coalesce(sum(('x'||left(h,16))::bit(64)::bigint::numeric),0) from (select md5(oid||':'||pg_get_userbyid(lomowner)||':'||md5(lo_get(oid))) h from pg_largeobject_metadata) s;" >>"$w/sorgu"
  mekansal "$d" | sed "s/^/1000000$T/" >>"$w/sorgu"
  # the biggest first, each to the worker with the least to do so far: all end at about the same time
  awk -F'\t' -v n="$N" -v w="$w" '{k=0; for(i=1;i<n;i++) if(y[i]<y[k]) k=i; y[k]+=$1+100000; sub(/^[0-9]+\t/,""); print > (w "/pay." k)}' "$w/sorgu"
  ps=(); for t in e y; do for ((i = 0; i < N; i++)); do
    { [ "$t" = y ] || echo "$bas"; echo "$OZET_BAS"; [ ! -f "$w/pay.$i" ] || cat "$w/pay.$i"; } >"$w/is.$t.$i"
    sql "$t" "$d" -f - <"$w/is.$t.$i" >"$w/oz.$t.$i" 2>"$w/oz.$t.$i.hata" & ps+=($!)
  done; done
  for i in "${ps[@]}"; do wait "$i" || { cat "$w"/oz.*.hata | grep -m5 . | gunluk || true; hata "$d: veri özeti alınamadı"; }; done
  cat "$w"/oz.e.? >"$w/oz.e"; cat "$w"/oz.y.? >"$w/oz.y"; karsilastir "$d" "$w/oz.e" "$w/oz.y" >>"$R"
  awk -F'\t' -v OFS='\t' -v db="$d" '$1=="satır"{n++; s+=$3} $1=="mekânsal sorgu"{m++} $1=="sequence değeri"{q++} END{printf "ozet\t%s\t%d\t%.0f\t%d\t%d\n", db, n, s, q, m}' "$w/oz.y" >>"$R"
  # 4. what is meant to differ, with its reason
  comm -13 <(sql e "$d" -c 'select extname,extversion from pg_extension' | sort) <(sql y "$d" -c 'select extname,extversion from pg_extension' | sort) | while IFS=$T read -r i t; do
    printf 'beklenen\t%s\teklenti sürümü\t%s\teski: %s  |  yeni: %s (yeni sürümün paketiyle geldi)\n' "$d" "$i" "$(sql e "$d" -c "select extversion from pg_extension where extname='$i'")" "$t"; done >>"$R"
}
mekansal() { # one index search per indexed geometry column: the lower left quarter of its extent
  local s; s=$(sql e "$1" -c "select quote_ident(nspname) from pg_extension join pg_namespace n on n.oid=extnamespace where extname='postgis'"); [ -n "$s" ] || return 0
  sql e "$1" -c "set search_path=pg_catalog; select format('set enable_seqscan=off; select ''mekânsal sorgu'', %L, count(*), coalesce(sum($s.st_npoints(%2\$I)),0) from only %3\$s t, (select $s.st_xmin(b) x, $s.st_ymin(b) y, ($s.st_xmin(b)+$s.st_xmax(b))/2 x2, ($s.st_ymin(b)+$s.st_ymax(b))/2 y2 from (select $s.st_extent(%2\$I) b from only %3\$s) q) k where t.%2\$I operator($s.&&) $s.st_setsrid($s.st_makebox2d($s.st_makepoint(k.x,k.y),$s.st_makepoint(k.x2,k.y2)),(select $s.st_srid(%2\$I) from only %3\$s where %2\$I is not null limit 1)); reset enable_seqscan;', c.oid::regclass||'.'||attname, attname, c.oid::regclass)
    from pg_index join pg_class c on c.oid=indrelid join pg_class i on i.oid=indexrelid join pg_am am on am.oid=i.relam join pg_attribute a on attrelid=c.oid and attnum=indkey[0] join pg_type y on y.oid=atttypid
    where amname='gist' and typname='geometry' and indisvalid and c.relkind='r' and c.relpersistence='p' order by c.reltuples desc limit 50"
}
genel_dogrula() {
  install -d -o postgres -g postgres -m 700 "$J/dogrula"
  sql e postgres -c "$GENEL" | sort >"$J/dogrula/genel.e"; sql y postgres -c "$GENEL" | sort >"$J/dogrula/genel.y"; karsilastir '(sunucu)' "$J/dogrula/genel.e" "$J/dogrula/genel.y" >>"$R"
  printf 'beklenen\t(sunucu)\tPostgreSQL sürümü\t-\teski: %s  |  yeni: %s\n' "$(oku eski)" "$(oku yeni)" >>"$R"
  [ "$V" -ge 17 ] || [ "$YV" -lt 17 ] || printf 'beklenen\t(sunucu)\tMAINTAIN yetkisi\t-\tPostgreSQL 17 ile gelen yeni yetki; tabloda tüm yetkileri olanlara o da verilir\n' >>"$R"
  # pg_attribute docs: options that start with pg_ are the server's own and can not be set via DDL
  printf 'beklenen\t(sunucu)\tiç kolon damgası\tpg_attver\tsunucunun kendi tuttuğu kayıt; kullanıcı ayarı değildir, her sunucuda farklıdır\n' >>"$R"
  while IFS= read -r x; do printf 'beklenen\t(sunucu)\tkaldırılan ayar\t%s\tyeni sürümde yok, taşınmadı\n' "$x"; done <"$J/ayar-raporu" >>"$R"
}
fark_var() { grep -q '^fark' "$R"; }

a_prova() { # each database against one snapshot of it, while the live system keeps writing
  local d t0 k=$J/prova; t0=$(date +%s); rm -rf "$k"; install -d -o postgres -g postgres -m 700 "$k"; R=$J/prova.rapor; : >"$R"
  [ -z "$(oku prova_basladi)" ] || yeni_ac; yaz prova_basladi "$t0" # a try cut short leaves half a target
  genel_tasi "$k"
  while IFS= read -r d <&3; do
    log "Prova: $d"
    coproc TUT { sql e "$d"; }
    local tut=$TUT_PID; echo 'begin isolation level repeatable read read only; select pg_export_snapshot();' >&"${TUT[1]}"; read -r SNAP <&"${TUT[0]}"
    db_dok "$d" "$k"; log "  döküldü, yükleniyor"; db_yukle "$d" "$k"; log "  yüklendi, karşılaştırılıyor"; db_dogrula "$d"
    echo '\q' >&"${TUT[1]}"; wait "$tut" || true; SNAP=
  done 3< <(dbler e)
  genel_dogrula; pg "$YB/vacuumdb" -h "$YSOK" -p "$YP" --all --analyze-only -j "$N" -q 2>&1 | gunluk
  yaz tahmin "$(($(date +%s) - t0 + 30))"; rm -rf "$k"
  if fark_var; then cp "$R" "$J/rapor"; hata "Prova fark buldu: $(grep -c '^fark' "$R") madde. Canlı sisteme dokunulmadı."; fi
  log "Prova temiz, $(($(date +%s) - t0)) saniye sürdü. Gerçek taşıma boş bir cluster'la başlayacak."
  yeni_ac
}

# ---------------------------------------------------------------- phase 2: the outage
k_kesinti() { # is: the user said yes to the outage
  is_ac "$1"; [ "$(oku durum)" = kesinti_onayi ] || son "İş bu adımda değil"
  acilis_kur; yaz kesinti_basladi "$(date +%s)"; kos tasi "$IS"
}
k_tasi() {
  adim durdur "Erişim kapatılıyor" a_durdur
  adim dok "Veriler dökülüyor" a_dok
  adim yukle "Veriler yeni sürüme yükleniyor" a_yukle
  adim analiz "İstatistikler toplanıyor" a_analiz
  adim dogrula "Birebir doğrulama" a_dogrula
  bekci_kur "$GECIS_DK"; yaz durum gecis_onayi; log "Doğrulama temiz. Geçiş onayı bekleniyor."
}
ozel_ac() { # the old cluster with its own config, but reachable only through a folder of ours
  install -d -o postgres -g postgres -m 700 "$J/soket"; printf 'local all postgres peer\n' >"$J/ozel_hba.conf"; chown postgres: "$J/ozel_hba.conf"
  : >"$J/ozel.log"; chown postgres: "$J/ozel.log"
  pg "$B/pg_ctl" -D "$VERI" -l "$J/ozel.log" -w -t 300 -o "-c config_file=/etc/postgresql/$V/$AD/postgresql.conf -c listen_addresses= -c unix_socket_directories=$J/soket -c hba_file=$J/ozel_hba.conf -c external_pid_file= -c autovacuum=off -c default_transaction_read_only=on -c max_logical_replication_workers=0 -c logging_collector=off" start >/dev/null
  OSOK=$J/soket
}
ozel_kapat() { [ ! -S "$J/soket/.s.PGSQL.$P" ] || pg "$B/pg_ctl" -D "$VERI" -m fast -w -t 300 stop >/dev/null || true; OSOK=$(oku osok); }
xid() { sql e postgres -c 'select txid_snapshot_xmax(txid_current_snapshot())'; }
denetim() { "$B/pg_controldata" "$VERI" | sed -nE 's/^(Database cluster state|Latest checkpoint location): *//p' | xargs; }
a_durdur() {
  [ "$(sql e postgres -c 'select count(*) from pg_prepared_xacts')" = 0 ] || hata "Hazırlanmış işlem var"
  pg_ctlcluster "$V" "$AD" stop -m fast; ozel_ac; yaz xid "$(xid)"; log "Eski sunucu dışarıya kapandı; yalnız bu iş erişebiliyor."
}
a_dok() {
  local d; rm -rf "$J/dump"; install -d -o postgres -g postgres -m 700 "$J/dump"
  genel_tasi "$J/dump"
  while IFS= read -r d <&3; do log "Döküm: $d"; db_dok "$d" "$J/dump"; done 3< <(dbler e)
  yaz dump_boyut "$(du -sb "$J/dump" | cut -f1)"
}
a_yukle() { local d; while IFS= read -r d <&3; do log "Yükleme: $d"; db_yukle "$d" "$J/dump"; done 3< <(dbler e); }
a_analiz() { pg "$YB/vacuumdb" -h "$YSOK" -p "$YP" --all --analyze-only -j "$N" -q 2>&1 | gunluk; }
a_dogrula() {
  local d; R=$J/rapor; : >"$R"; genel_dogrula
  while IFS= read -r d <&3; do log "Doğrulama: $d"; db_dogrula "$d"; done 3< <(dbler e)
  [ "$(xid)" = "$(oku xid)" ] || printf 'fark\t(sunucu)\tyazma\t-\ttaşıma sırasında eski sunucuya yazılmış\n' >>"$R"
  ozel_kapat; yaz denetim "$(denetim)"
  ! fark_var || hata "Doğrulama $(grep -c '^fark' "$R") fark buldu. Geçiş yapılmadı, eski sunucu geri açılıyor."
}

# ---------------------------------------------------------------- phase 3: the switch
adi_dogru() { [ "$1" = "$(hostname)" ] || son "Sunucu adı eşleşmiyor"; }
k_gecis() { # is, sunucu adı
  is_ac "$1"; adi_dogru "$2"; [ "$(oku durum)" = gecis_onayi ] || son "İş bu adımda değil"
  bekci_kapat; kos gecir "$IS"
}
k_gecir() { adim gecis "Yeni sürüm $P portuna alınıyor" a_gecis; bekci_kur "$TEST_DK"; yaz durum dis_test; log "Yeni sunucu $P portunda. Uygulamanın dışarıdan denemesi bekleniyor."; }
a_gecis() {
  local e=/etc/postgresql/$V/$AD dinle
  [ "$(denetim)" = "$(oku denetim)" ] || hata "Eski cluster bekleme sırasında çalıştırılmış; veriler artık aynı olmayabilir"
  dinle=$(pg "$B/postgres" -D "$VERI" -c config_file="$e/postgresql.conf" -C listen_addresses 2>/dev/null | tail -1)
  pg_ctlcluster "$YV" "$AD" stop -m fast
  cp -a "$e/postgresql.conf" "$e/postgresql.conf.pgdbm-asil"; cp -a "$e/start.conf" "$e/start.conf.pgdbm-asil"
  pg_conftool "$V" "$AD" set port "$(bos_port $((YP + 1)))"; echo disabled >"$e/start.conf"
  kisitli_hba test; pg_conftool "$YV" "$AD" set port "$P"; pg_conftool "$YV" "$AD" set listen_addresses "$dinle"; echo auto >"$(yayar start.conf)"
  systemctl daemon-reload; pg_ctlcluster "$YV" "$AD" start || hata "Yeni cluster $P portunda açılmadı"
  YP=$P; sql y postgres -c 'select 1' >/dev/null
}
k_ac() { # is: the app's own test from outside passed
  is_ac "$1"; [ "$(oku durum)" = dis_test ] || son "İş bu adımda değil"; YP=$P
  cp "$J/hba.asil" "$(yayar pg_hba.conf)"; cp "$J/ident.asil" "$(yayar pg_ident.conf)"; chown postgres: "$(yayar pg_hba.conf)" "$(yayar pg_ident.conf)"
  pg_ctlcluster "$YV" "$AD" reload; yaz acildi "$(date +%s)"; bekci_kapat; acilis_kaldir; rm -f "$J/pay"
  yaz bitti "$(date +%s)"; yaz durum tamam; log "Erişim açıldı. Yükseltme tamamlandı."
}

# ---------------------------------------------------------------- the way back, from any point
geri_al() { # neden
  rm -f "$J/pay"; yaz durum geri_aliniyor; log "Eski sunucuya dönülüyor: $1"; bekci_kapat
  local e=/etc/postgresql/$V/$AD x y s=0
  # written after the switch and not dumped: it is still in the new cluster's folder, say where
  if [ -n "$(oku acildi)" ] && [ -z "$(oku gecis_sonrasi)" ]; then yaz dokum_yok "/var/lib/postgresql/$YV/$AD"; log "Geçişten sonra yazılanların dökümü alınamadı; veriler /var/lib/postgresql/$YV/$AD içinde duruyor."; fi
  deneme_kapat; ozel_kapat
  if [ -d "/etc/postgresql/$YV/$AD" ] && [ "$(cat "$(yayar pgdbm-yukselt)" 2>/dev/null)" = "$IS" ]; then
    pg_ctlcluster "$YV" "$AD" stop -m fast 2>/dev/null || true
    echo disabled >"$(yayar start.conf)" || true
    [ "$(pg_conftool -s "$YV" "$AD" show port)" != "$P" ] || pg_conftool "$YV" "$AD" set port "$(oku yp)" || true
  fi
  # renames only: works on a full disk
  for x in postgresql.conf start.conf; do [ ! -e "$e/$x.pgdbm-asil" ] || mv -f "$e/$x.pgdbm-asil" "$e/$x"; done
  systemctl daemon-reload || true
  pg_lsclusters -h | awk -v v="$V" -v a="$AD" '$1==v && $2==a && $4 ~ /^online/{f=1} END{exit !f}' || pg_ctlcluster "$V" "$AD" start || true
  # not just anyone on the port: the very cluster we came from
  x=$("$B/pg_controldata" "$VERI" | sed -n 's/^Database system identifier: *//p' || true)
  until y=$(sql e postgres -c 'select system_identifier from pg_control_system()' 2>/dev/null) && [ -n "$y" ] && [ "$y" = "${x:-$y}" ]; do s=$((s + 1)); [ "$s" -lt 60 ] || { yaz durum eski_acilmadi; yaz hata "Eski cluster açılamadı. Fiziksel yedek: $J/yedek/veri. Yol: $J/GERI-DONUS.txt"; log "Eski cluster açılamadı"; return 1; }; sleep 2; done
  acilis_kaldir; yaz bitti "$(date +%s)"; yaz durum geri_alindi; log "Eski sunucu $P portunda açık."
}
acik_mi() { case $(systemctl show -p ActiveState --value "$1.service") in active | activating | deactivating | reloading) ;; *) return 1 ;; esac; }
geri_suruyor() { acik_mi "$BIRIM" || acik_mi "$BEKCI" || acik_mi "$(basename "$ACILIS" .service)"; }
# neden [hata]: under systemd as well, so a dropped session or a killed process can not leave it half done (see bitti)
geri_basla() {
  yaz geri_neden "$1"; yaz geri_hata "${2:-}"
  if kos geri_yap "$IS"; then while acik_mi "$BIRIM"; do sleep 0.2; done; else geri_al "$1"; fi
  [ "$(oku durum)" = geri_alindi ] || son "$(oku hata)"
}
k_geri_yap() { yaz hata "$(oku geri_hata)"; geri_al "$(oku geri_neden)"; }
k_geri() { # is, sunucu adı
  is_ac "$1"; adi_dogru "$2"; local s; s=$(oku durum)
  [ "$s" != geri_alindi ] || son "İş zaten geri alındı"
  [ "$s" != geri_aliniyor ] || ! geri_suruyor || son "Eski sunucuya zaten dönülüyor"
  [ -d "/etc/postgresql/$V/$AD" ] || son "Eski cluster bu sunucuda yok"; baska_is_yok "$IS"
  # begun before and not finished: go on from there; a dump taken then is kept, not taken again
  case $s in geri_aliniyor | eski_acilmadi) geri_basla "yarım kalan geri dönüş sürdürülüyor"; return ;; esac
  # a job that is done can be taken back only while its own new cluster is still the one on the usual port
  [ -z "$(oku acildi)" ] || [ "$(pg_lsclusters -h | awk -v v="$YV" -v a="$AD" '$1==v && $2==a{print $3}')" = "$P" ] || son "Bu yükseltmeden sonra sunucu yeniden değişti; $P portunda artık $YV/$AD yok. Bu iş geri alınamaz."
  if [ "$s" = calisiyor ]; then yaz istek geri; systemctl stop "$BIRIM.service" || true; [ "$(oku durum)" = geri_alindi ] || geri_basla "kullanıcı istedi"; return; fi
  if [ -n "$(oku acildi)" ]; then kos geri_dok "$IS"; else geri_basla "kullanıcı istedi"; fi
}
k_geri_dok() { # after access was open: first keep what was written to the new cluster since
  local d k=$J/gecis-sonrasi; YP=$P; yaz istek geri; log "Geçişten sonra yazılanlar dökülüyor"
  kisitli_hba; pg_ctlcluster "$YV" "$AD" reload; sleep 1
  sql y postgres -c "select pg_terminate_backend(pid) from pg_stat_activity where backend_type='client backend' and pid<>pg_backend_pid()" >/dev/null
  rm -rf "$k"; install -d -o postgres -g postgres -m 700 "$k"; pg "$YB/pg_dumpall" -h "$YSOK" -p "$P" --globals-only >"$k/genel.sql"
  while IFS= read -r d <&3; do pg "$YB/pg_dump" -h "$YSOK" -p "$P" -d "$(kaynak_db "$d")" -Fd -j "$N" --create -f "$k/$(klasor "$d")" 2>&1 | gunluk; done 3< <(dbler y)
  yaz gecis_sonrasi "$k"; geri_al "kullanıcı istedi"
}
# called by systemd whenever the job's process ends, however it ends
k_bitti() {
  is_ac "$1"
  if [ "$(oku durum)" = geri_aliniyor ]; then log "Geri dönüş yarıda kesildi, sürdürülüyor"; x=$(oku geri_neden); geri_al "${x:-kullanıcı istedi}"; exit 0; fi
  [ "$(oku durum)" = calisiyor ] || exit 0
  printf '%s\t%s\thata\t%s\n' "$(date +%s)" "$(oku adim)" "$(oku hata)" >>"$J/adimlar" || true
  [ -n "$(oku hata)" ] || yaz hata "$([ "$(oku istek)" = geri ] && echo 'Kullanıcı durdurdu' || echo 'İş beklenmedik biçimde kesildi')"
  deneme_kapat
  if [ -n "$(oku kesinti_basladi)" ] || [ -n "$(oku acildi)" ]; then geri_al "$(oku hata)"; else yaz bitti "$(date +%s)"; yaz durum hata; rm -f "$J/pay"; log "Durdu. Canlı sisteme dokunulmadı."; fi
}
k_bekci() { is_ac "$1"; case $(oku durum) in gecis_onayi) yaz hata "$GECIS_DK dakika içinde onay gelmedi" ;; dis_test) yaz hata "Uygulama $TEST_DK dakika içinde deneme sonucu göndermedi" ;; *) exit 0 ;; esac; geri_basla "$(oku hata)" "$(oku hata)"; }
k_acilis() { is_ac "$1"; case $(oku durum) in calisiyor | gecis_onayi | dis_test | geri_aliniyor) yaz hata "Sunucu yükseltme sırasında yeniden başladı"; geri_al "$(oku hata)" ;; *) acilis_kaldir ;; esac; }
k_iptal() { # before the outage: just stop, nothing to undo on the live side
  is_ac "$1"; case $(oku durum) in kesinti_onayi) yaz bitti "$(date +%s)"; yaz durum iptal; rm -f "$J/pay"; pg_ctlcluster "$YV" "$AD" stop -m fast 2>/dev/null || true; log "İptal edildi." ;;
    calisiyor) [ -z "$(oku kesinti_basladi)" ] || son "Kesinti başladı; Geri Dön kullan"; yaz istek geri; systemctl stop "$BIRIM.service" ;; *) son "İptal edilecek iş yok" ;; esac
}
k_test_hatasi() { is_ac "$1"; [ "$(oku durum)" = dis_test ] || son "İş bu adımda değil"; geri_basla "dışarıdan bağlantı denemesi başarısız" "Dışarıdan bağlantı denemesi başarısız"; }

# ---------------------------------------------------------------- reading
k_durum() { # [is] [log satırından itibaren]
  local e f; if [ -n "${1:-}" ]; then is_ac "$1"; else e=$(ls -d "$KOK"/[0-9]*-[0-9]* 2>/dev/null | tail -1); [ -n "$e" ] || { echo "yok"; return; }; is_ac "$(basename "$e")"; fi
  echo "is${T}$IS"; for f in "$J"/d/*; do printf 'd\t%s\t%s\n' "$(basename "$f")" "$(cat "$f")"; done
  if [ "$(oku durum)" = geri_aliniyor ] && ! geri_suruyor; then printf 'd\tyarim\t1\n'; fi
  printf 'd\tsimdi\t%s\n' "$(date +%s)"; sed 's/^/adim\t/' "$J/adimlar"; tail -n 300 "$J/log" | sed 's/^/log\t/'
}
k_rapor() { is_ac "$1"; cat "$J/rapor"; }
k_gecmis() {
  local e; for e in $(ls -dr "$KOK"/[0-9]*-[0-9]* 2>/dev/null | head -50); do is_ac "$(basename "$e")"
    printf 'is\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$IS" "$(oku kim)" "$(oku eski)" "$(oku yeni)" "$(oku durum)" "$(oku basladi)" "$(oku bitti)" "$(du -sb "$J" | cut -f1)"; done
}

k=${1:-}; [ $# -eq 0 ] || shift
case $k in
  bilgi | surumler | plan | baslat | devam | kesinti | gecis | ac | test_hatasi | geri | iptal | durum | rapor | gecmis | bitti | bekci | acilis) "k_$k" "$@" ;;
  hazirla | tasi | gecir | geri_dok | geri_yap) is_ac "$1"; exec 2> >(gunluk); trap 'yakala $LINENO' ERR; SNAP=; "k_$k" ;;
  *) son "Bilinmeyen komut" ;;
esac
