#!/bin/bash
# pgdbm-yukselt: moves a PostgreSQL + PostGIS cluster to a newer version on this server.
# Runs as root on Debian/Ubuntu (postgresql-common, apt.postgresql.org).
# A newer minor version of the same major has no second cluster: there the packages are changed under the
# same data (see "kucuk"), and the way back is the old packages, kept beside the backup.
#
# Rules this file keeps:
#  - the old data directory is never deleted, moved or written over; no pg_upgrade --link/--swap
#  - nothing is installed before a backup was taken AND opened
#  - one unexplained difference stops the switch; there is no "go on anyway"
#  - every failure, a lost app, a package update and a reboot lead back to the state before the job by
#    themselves (bitti, bekci, acilis): the old cluster open on its port, our own cluster gone
#  - names of tables, columns and databases are somebody else's text: they reach a program only quoted, on
#    one line, and nothing a mere table owner wrote is run with the rights of postgres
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
APT_DK=15   # minutes to wait for a package update that is already running on the server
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
yakala() { # the user reads the step and the program's own words; the line number is for the log
  local k=$? n; if [ -z "$(oku hata)" ]; then
    sleep 0.3; n=$(tail -12 "$J/log" 2>/dev/null | grep -E '^[0-9:]{8}   .*(ERROR|FATAL|PANIC|HATA|ÖLÜMCÜL|error:|^E:)' | tail -1 | cut -c12-300 || true)
    yaz hata "\"$(tail -1 "$J/adimlar" 2>/dev/null | cut -f4)\" adımında $([ -n "$n" ] && echo "hata oldu: $n" || echo "komut başarısız oldu (satır $1, kod $k). Ayrıntı günlükte.")"; fi
  log "HATA: satır $1, kod $k"
}

# long work runs under systemd: it goes on when ssh drops or the app closes
bosal() { # unit: the one before may still be on its way out, its name is free only then
  local n; for ((n = 0; n < 150; n++)); do systemctl reset-failed "$1" 2>/dev/null || true; [ "$(systemctl show -p LoadState --value "$1")" != not-found ] || return 0; sleep 0.2; done
}
kos() {
  local once; once=$(oku durum); bosal "$BIRIM.service"
  yaz hata ""; yaz durum calisiyor; yaz izin "$1"
  systemd-run --quiet --collect --unit="$BIRIM" -p TimeoutStopSec=300 -p "ExecStopPost=/bin/bash $J/betik bitti $IS" /bin/bash "$J/betik" "$@" ||
    { yaz izin ""; yaz durum "${once:-hata}"; yaz hata "İş sunucuda başlatılamadı"; return 1; } # nothing runs, so nothing may look as if it did
}
# while the job waits for somebody, this looks every 20 seconds: is the time up, was a cluster started or stopped by others?
bekci_kur() { # dakika
  bekci_kapat; bosal "$BEKCI.timer"; bosal "$BEKCI.service"; yaz bekci "$(($(date +%s) + $1 * 60))"
  # by the clock: a span (--on-active) begins anew at every "systemctl daemon-reload", so it might never end during a package update
  systemd-run --quiet --collect --unit="$BEKCI" --on-calendar='*:*:0/20' --timer-property=AccuracySec=1s /bin/bash "$J/betik" bekci "$IS"
}
bekci_kapat() { systemctl stop "$BEKCI.timer" 2>/dev/null || true; yaz bekci ""; }
kilit() { exec 9>"$KOK/kilit"; flock -w "${1:-20}" 9 || son "Bu sunucuda başka bir yükseltme komutu çalışıyor"; }
acilis_kur() { # a reboot must also lead back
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

# ---------------------------------------------------------------- what others do to the server meanwhile
paket_izi() { dpkg-query -W -f '${Package}\t${Version}\t${db:Status-Abbrev}\n' | sort; }
iz_al() { paket_izi >"$J/paketler.son"; yaz kurulum ""; yaz acilis_no "$(cat /proc/sys/kernel/random/boot_id)"; }
degisen() { # in words, empty when nothing happened since iz_al
  local x n
  [ "$(cat /proc/sys/kernel/random/boot_id)" = "$(oku acilis_no)" ] || printf ' Sunucu bu sırada yeniden başladı.'
  [ -s "$J/paketler.son" ] && [ -z "$(oku kurulum)" ] || return 0 # half of our own installation is not somebody else's update
  x=$(comm -13 "$J/paketler.son" <(paket_izi) | awk -F'\t' '{print $1 " " $2}'); [ -n "$x" ] || return 0; n=$(grep -c . <<<"$x")
  printf ' Sunucuda bu sırada paket güncellemesi yapıldı: %s%s.' "$(head -3 <<<"$x" | paste -sd, | sed 's/,/, /g')" "$([ "$n" -le 3 ] || echo " ve $((n - 3)) paket daha")"
}
paketci() { # the program that is changing packages right now, if there is one
  local f p; for f in /var/lib/dpkg/lock-frontend /var/lib/dpkg/lock /var/lib/apt/lists/lock; do
    p=$(awk -v i=":$(stat -c %i "$f" 2>/dev/null)" '$2=="POSIX" && $4=="WRITE" && substr($6, length($6)-length(i)+1)==i {print $5; exit}' /proc/locks)
    if [ -n "$p" ]; then cat "/proc/$p/comm" 2>/dev/null || echo apt; return; fi; done
}
apt_bekle() { # says so and waits; 1 = still running after APT_DK minutes
  local p n=0; while p=$(paketci) && [ -n "$p" ]; do
    [ "$n" != 0 ] || log "Sunucuda başka bir paket işlemi sürüyor ($p), bitmesi bekleniyor"
    n=$((n + 1)); [ $((n * 5)) -lt $((APT_DK * 60)) ] || return 1; sleep 5; done
}
liste_yenile() { # somebody else may be renewing the package lists at the same moment
  local n; for n in 1 2 3; do ! aptla -qq update || return 0; tail -5 "$J/apt.log" | gunluk; sleep 5; done; hata "Paket listesi güncellenemedi: $(grep -m1 '^E:' "$J/apt.log" || true)"
}
# Packages of one source are upgraded together by default: the new version's PostGIS would pull along the one of the old server
# Retries: a download that is tried again could be swapped on the way before apt was fixed (CVE-2026-109518)
AYRI=(-o APT::Get::Upgrade-By-Source-Package=false -o Acquire::Retries=0)
aptla() { # apt-get, after whoever else is at it; output in apt.log
  local k; while :; do
    apt_bekle || hata "Sunucuda $APT_DK dakikadır başka bir paket işlemi sürüyor ($(paketci)). O bittikten sonra yeniden dene."
    k=0; apt-get "${AYRI[@]}" "$@" >"$J/apt.log" 2>&1 </dev/null || k=$?
    if [ "$k" = 0 ] || ! grep -q 'Could not get lock' "$J/apt.log"; then return "$k"; fi; sleep 5; done
}

# ---------------------------------------------------------------- talking to the clusters
# search_path: a function somebody put into "public" must not be taken for the server's own (CVE-2018-1058)
pg() { ${PG_ON:-} runuser -u postgres -- env -i PATH="$PATH" LC_ALL=C.UTF-8 HOME=/var/lib/postgresql PGCLIENTENCODING=UTF8 PGAPPNAME=pgdbm-yukselt PGCONNECT_TIMEOUT=10 PGOPTIONS="-c search_path=pg_catalog -c standard_conforming_strings=on ${PGO:-}" "$@"; }
kaynak_db() { local x=${1//\\/\\\\}; printf "dbname='%s'" "${x//\'/\\\'}"; } # any database name, as a connection string
# sql <e|y> <db> <psql args>: e = old cluster, y = new cluster
sql() {
  local t=$1 d=$2; shift 2
  if [ "$t" = e ]; then pg "$B/psql" -XqAt -F "$T" -v ON_ERROR_STOP=1 -h "$OSOK" -p "$P" -d "$(kaynak_db "$d")" "$@"
  else pg "$YB/psql" -XqAt -F "$T" -v ON_ERROR_STOP=1 -h "$YSOK" -p "$YP" -d "$(kaynak_db "$d")" "$@"; fi
}
# Read into a variable before a loop over it: a question that fails in "< <(...)" would only look like "no databases"
dbler() { local l; l=$(sql "$1" postgres -c "select datname from pg_database where datallowconn order by datname::text collate \"C\"") && [ -n "$l" ] || return 1; printf '%s\n' "$l"; }

bul() { # port -> V AD VERI of the running cluster on it
  local s; s=$(pg_lsclusters -h 2>/dev/null | awk -v p="$1" '$3==p && $4 ~ /^online/ {print $1,$2,$6}')
  [ "$(grep -c . <<<"$s")" = 1 ] || return 1
  read -r V AD VERI <<<"$s"; P=$1 B=/usr/lib/postgresql/$V/bin
  OSOK=$(pg_conftool -s "$V" "$AD" show unix_socket_directories 2>/dev/null | cut -d, -f1 | tr -d ' ' || true); OSOK=${OSOK:-/var/run/postgresql}
}
acik() { pg_lsclusters -h 2>/dev/null | awk -v v="$1" -v a="$2" -v p="${3:-}" '$1==v && $2==a && $4 ~ /^online/ && (p=="" || $3==p){f=1} END{exit !f}'; } # major, ad [port]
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
  APT=(-o "Dir::State::lists=$A/lists" -o "Dir::Cache=$A/cache" -o Debug::NoLocking=1 -o Acquire::Retries=0)
  apt-get "${APT[@]}" -o "Dir::Etc::sourcelist=$KAYNAK" -o Dir::Etc::sourceparts=- -o APT::Get::List-Cleanup=0 -qq update >&2
}
# same packages as the old major has, named for the new one, server and client pinned to $2
# an extension must not get older on the way, its functions may be in use
geriler() { local e; e=$(dpkg-query -W -f '${Version}' "$(sed -E "s/^postgresql-[0-9]+-/postgresql-$V-/" <<<"$1")" 2>/dev/null) && [ -n "$e" ] && dpkg --compare-versions "$(yukari "$2")" lt "$(yukari "$e")"; } # paket, sürüm
paketler() { # yeni major, tam paket sürümü
  local p h s
  while read -r p; do
    h=$(sed -E "s/-$V(-|\$)/-$1\1/" <<<"$p")
    case $h in
      "postgresql-$1" | "postgresql-client-$1") echo "$h=$2" ;;
      *) s=$(apt-cache "${APT[@]}" madison "$h" | awk 'NR==1{print $3}'); if [ -z "$s" ]; then echo "YOK $h"; elif geriler "$h" "$s"; then echo "ENGEL Depodaki $h $(yukari "$s"), bugün kullanılandan eski."; else echo "$h=$s"; fi ;;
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
  local son w=$A/deb x p v e t once=; son=$(apt-cache "${APT[@]}" madison "postgresql-$1" | awk '/apt\.postgresql\.org/ && !n++{print $3}')
  if [ "$(yukari "$son")" = "$(yukari "$2")" ]; then echo "$3"; return; fi
  mkdir -p "$w"; chmod 777 "$w"; al() { (cd "$w" && rm -f "$1"_*.deb && apt-get "${APT[@]}" -qq download "$1=$2" >/dev/null 2>&1 && mv "$1"_*.deb "$3"); }
  al "postgresql-$1" "$2" sec.deb && al "postgresql-$1" "$son" son.deb || { echo "ENGEL Paketler indirilemedi"; return; }
  for x in sec son; do dpkg-deb --fsys-tarfile "$w/$x.deb" | tar -xO "./usr/lib/postgresql/$1/bin/postgres" | sembol d >"$w/$x.sym"; done
  comm -13 "$w/sec.sym" "$w/son.sym" >"$w/eksik"
  while read -r x; do
    p=${x%%=*}; case $p in "postgresql-$1" | "postgresql-client-$1" | YOK* | ENGEL*) echo "$x"; continue ;; esac
    if [[ $p == *-scripts && ${once%%=*} == "${p%-scripts}" ]]; then echo "$p=${once#*=}"; continue; fi # the SQL files of an extension go with its library
    e=1
    while read -r v; do
      ! geriler "$p" "$v" && al "$p" "$v" x.deb || continue; rm -rf "$w/x"; dpkg-deb -x "$w/x.deb" "$w/x"; t=
      while IFS= read -r so; do t+=$(comm -12 <(sembol u <"$so") "$w/eksik"); done < <(find "$w/x/usr/lib/postgresql" -name '*.so' 2>/dev/null)
      if [ -z "$t" ]; then once=$p=$v; echo "$once"; e=0; break; fi
    done < <(apt-cache "${APT[@]}" madison "$p" | awk '{print $3}')
    [ "$e" = 0 ] || echo "ENGEL Depodaki $p paketleri PostgreSQL $(yukari "$son") için derlenmiş, $(yukari "$2") ile açılmıyor. $(yukari "$son") sürümünü seç."
  done <<<"$3"
}
kucuk_liste() { dpkg-query -W -f '${db:Status-Abbrev}\t${source:Package}\t${Package}\t${Version}\n' | awk -v s="postgresql-$V" -v OFS='\t' '$1=="ii" && $2==s {print $3, $4}'; } # every installed package of the server itself
kucuk_paketler() { kucuk_liste | awk -F'\t' -v v="$1" '{print $1 "=" v}'; } # tam paket sürümü
# dener: prints "engel ..." / "ortak ..." / "yeni ..." for the given package list, changes nothing
dene() {
  local c yok; yok=$(sed -n 's/^ENGEL //p' <<<"$1"); if [ -n "$yok" ]; then echo "engel${T}$(tek <<<"$yok")"; return; fi
  yok=$(grep '^YOK' <<<"$1" || true)
  if [ -n "$yok" ]; then echo "engel${T}Depoda paketi yok: $(sed 's/^YOK //' <<<"$yok" | xargs)"; return; fi
  if ! c=$(apt-get "${APT[@]}" "${AYRI[@]}" -s --allow-downgrades install $1 2>&1); then echo "engel${T}Paketler birlikte kurulamıyor: $(grep -E 'Depends|E:' <<<"$c" | head -3 | tek)"; return; fi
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
  if pgrep -f '(^|/)(patroni|repmgrd|pg_autoctl)( |$)' >/dev/null; then bulgu engel "Yüksek erişilebilirlik kurulu" "Patroni, repmgr ya da pg_auto_failover çalışıyor; bu sürümde desteklenmiyor."; fi
  if ! command -v pg_lsclusters >/dev/null || ! bul "$port"; then
    bulgu engel "Cluster bulunamadı" "Bu sunucuda $port portunda çalışan, paketle kurulmuş bir PostgreSQL yok. Docker içindeki ya da elle derlenmiş kurulum desteklenmiyor."; return
  fi
  if ! sql e postgres -c 'select 1' >/dev/null 2>&1; then bulgu engel "Yerel bağlantı kurulamadı" "postgres kullanıcısı sunucunun içinden parolasız (peer) bağlanamıyor. pg_hba.conf'ta 'local all postgres peer' satırı gerekir."; return; fi
  kunye cluster "$V/$AD"; kunye veri_dizini "$VERI"; kunye ayar_dizini "/etc/postgresql/$V/$AD"; kunye servis "postgresql@$V-$AD"
  kunye surum "$(sql e postgres -c "select split_part(current_setting('server_version'),' ',1)")"
  kunye kimlik "$(sql e postgres -c 'select system_identifier from pg_control_system()')"
  [ "$V" -ge 10 ] || bulgu engel "Sürüm çok eski" "PostgreSQL 10 ve üzerinden yükseltilir."
  [ -n "$KAYNAK" ] || bulgu engel "Resmi paket deposu tanımlı değil" "Yönetici bir kez şunu çalıştırmalı: sudo apt install -y postgresql-common && sudo /usr/share/postgresql-common/pgdg/apt.postgresql.org.sh"

  x=$(paketci); [ -z "$x" ] || bulgu uyari "Sunucuda paket işlemi sürüyor" "$x şu an çalışıyor. Yükseltme onun bitmesini bekler."
  [ ! -e /run/reboot-required ] || bulgu uyari "Sunucu yeniden başlatma bekliyor" "Sistem güncellemesi yapılmış, yeniden başlatılmamış. Yükseltme sırasında yeniden başlarsa iş durur ve işlem öncesine dönülür; önce yeniden başlatmak daha iyidir."
  x=$(grep -rlsE "/postgresql/$V/" /etc/cron.d /etc/crontab /etc/cron.daily /etc/cron.hourly /etc/cron.weekly /var/spool/cron /etc/systemd/system 2>/dev/null | head -5 | paste -sd' ' || true); [ -z "$x" ] || bulgu uyari "Eski sürümün yolunu kullanan zamanlanmış iş" "$x içinde /postgresql/$V/ yolu geçiyor. Yükseltmeden sonra yeni sürümün yolu yazılmalı."

  x=$(sql e postgres -c "select count(*) from (select datname::text n from pg_database union all select rolname from pg_authid) a where n ~ '[[:cntrl:]]'")
  [ "$x" = 0 ] || { bulgu engel "Adında satır sonu olan veritabanı ya da kullanıcı var" "$x ad. Böyle bir ad komutların içine yazı sokmak için kullanılabilir; önce yeniden adlandırılmalı."; return; }
  # what the server itself lacks: an update that is waiting for the programs this job relies on
  x=$(LC_ALL=C apt-get -s -o Debug::NoLocking=1 install --only-upgrade openssh-server sudo needrestart apt systemd libc6 postgresql-common 2>/dev/null | awk '$1=="Inst"{gsub(/[\[\]]/,"",$3); sub(/^\(/,"",$4); if ($2 ~ /^(openssh-server|sudo|needrestart|apt|systemd|libc6|postgresql-common)$/) print $2 " " $3 " → " $4}' | paste -sd, | sed 's/,/, /g' || true)
  [ -z "$x" ] || bulgu uyari "Sunucuda bekleyen sistem güncellemesi var" "$x. Bu programların eski sürümlerinde bilinen güvenlik açıkları olabilir; önce sunucu güncellenmeli (sudo apt upgrade)."
  x=$(sql e postgres -c 'show server_version_num')
  # CVE-2026-15741: closed in these releases, never for 13 and older
  if [ "$V" -lt 14 ]; then bulgu uyari "Bu sürümün açıkları artık kapatılmıyor" "PostgreSQL $V desteği bitti. CVE-2026-15741 nedeniyle view oluşturabilen bir kullanıcı, taşıma sırasında yönetici yetkisiyle SQL çalıştırabilir. Veritabanında yabancı ya da tanınmayan kullanıcı varsa önce onları kaldır."
  else for d in 140024 150019 160015 170011 180006; do if [ "$((x / 10000))" = "$((d / 10000))" ] && [ "$x" -lt "$d" ]; then
    bulgu uyari "PostgreSQL güncel değil" "CVE-2026-15741 bu sürümde açık: view oluşturabilen bir kullanıcı, taşıma sırasında yönetici yetkisiyle SQL çalıştırabilir. Önce aynı ana sürümün en yeni küçük sürümüne geç; bu ekrandan yapılır."; fi; done; fi

  local d l PGIS=; l=$(dbler e) || son "Veritabanlarının listesi okunamadı"
  while IFS= read -r d; do
    printf 'db\t%s\t%s\n' "$(tek <<<"$d")" "$(sql e "$d" -c "select pg_database_size(oid), pg_encoding_to_char(encoding), datcollate,
      (select count(*) from pg_class c join pg_namespace n on n.oid=c.relnamespace where relkind in ('r','p') and nspname !~ '^pg_' and nspname<>'information_schema'),
      (select count(*) from pg_largeobject_metadata),
      (select coalesce(string_agg(extname||' '||extversion, ', ' order by extname),'') from pg_extension where extname<>'plpgsql') from pg_database where datname=current_database()")"
    x=$(sql e "$d" -c "select count(*), left(string_agg(distinct translate(n, E'\\n\\r\\t', '???'), ', '), 200) from (select nspname::text n from pg_namespace union all select relname from pg_class union all select attname from pg_attribute union all select conname from pg_constraint union all select typname from pg_type union all select proname from pg_proc union all select tgname from pg_trigger union all select rulename from pg_rewrite union all select polname from pg_policy) a where n ~ '[[:cntrl:]]'")
    [ "${x%%"$T"*}" = 0 ] || bulgu engel "Adında satır sonu ya da görünmeyen karakter olan nesne var" "$d: ${x#*"$T"}. Böyle bir ad komutların içine yazı sokmak için kullanılabilir; önce yeniden adlandırılmalı."
    x=$(sql e "$d" -c "select extversion from pg_extension where extname='postgis'"); PGIS=${x:-$PGIS}
    if [ -n "$x" ] && [ "${x%%.*}" -lt 3 ]; then bulgu engel "PostGIS 2 kullanılıyor" "$d: PostGIS $x. Bu sürüm PostGIS 3 ve üzerini taşır."; fi
    if [ "$(sql e "$d" -c "select count(*) from pg_extension where extname='postgis_topology'")" = 1 ] && [ "$(sql e "$d" -c 'select count(*) from topology.topology')" != 0 ]; then
      bulgu engel "Topology verisi var" "$d: PostGIS topology şemaları ek dönüşüm ister; bu sürümde desteklenmiyor."; fi
    x=$(sql e "$d" -c "select string_agg(indexrelid::regclass::text, ', ') from pg_index where not indisvalid"); [ -z "$x" ] || bulgu uyari "Geçersiz index" "$d: $x. Bunlar taşınmaz; gerekliyse önce REINDEX yap."
    if [ "$V" -lt 12 ]; then
      x=$(sql e "$d" -c "select string_agg(c.oid::regclass::text, ', ') from pg_class c join pg_namespace n on n.oid=relnamespace where relhasoids and nspname !~ '^pg_' and nspname<>'information_schema'")
      [ -z "$x" ] || bulgu engel "Gizli OID kolonu olan tablo var" "$d: $x. PostgreSQL 12'den beri yok, taşınırsa değerleri kaybolur. Kullanılmıyorsa ALTER TABLE … SET WITHOUT OIDS ile kaldırılmalı, kullanılıyorsa normal bir kolona kopyalanmalı."
    fi
    x=$(sql e "$d" -c "select string_agg(srvname, ', ') from pg_foreign_server"); [ -z "$x" ] || bulgu bilgi "Uzak sunucu tanımı" "$d: $x. Tanımlar taşınır, uzaktaki veri taşınmaz."
    x=$(sql e "$d" -c "select string_agg(pubname, ', ') from pg_publication"); [ -z "$x" ] || bulgu uyari "Yayın (publication) var" "$d: $x. Tanım taşınır; aboneler yeni sunucuya yeniden bağlanmalı."
  done <<<"$l"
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
  x=$(s "select string_agg(distinct regexp_replace(sourcefile,'.*/',''), ', ') from pg_file_settings where name='port' and sourcefile !~ '/postgresql\.conf$'"); [ -z "$x" ] || bulgu engel "Port ayarı başka dosyada" "$x içinde. Port yalnız postgresql.conf'ta olmalı."
  [ "$(s "select current_setting('max_wal_senders')::int > 0 and current_setting('wal_level') <> 'minimal'")" = t ] || bulgu engel "Canlı yedek alınamıyor" "max_wal_senders ve wal_level ayarları pg_basebackup için yetmiyor."
  if ! pg "$B/psql" -XqAt -h "$OSOK" -p "$P" -d 'dbname=postgres replication=1' -c IDENTIFY_SYSTEM >/dev/null 2>&1; then bulgu engel "Canlı yedek izni yok" "pg_hba.conf'ta 'local replication postgres peer' satırı gerekir."; fi
  x=$(s "select count(*) from pg_authid where rolpassword like 'md5%'"); [ "$x" = 0 ] || bulgu uyari "Eski tip parola" "$x kullanıcının parolası md5 ile saklı. Yeni sürümde de aynı parolayla girerler. PostgreSQL bu tipi ileride kaldıracak; uygun bir zamanda parolalar yenilenmeli."
  [ "$(s "select current_setting('archive_mode')")" = off ] || bulgu uyari "WAL arşivi açık" "Arşiv ayarı yeni sunucuya taşınmaz: aynı klasöre yazarsa eski arşivi bozar. Geçişten sonra yeni bir klasörle açılmalı."
  kunye rol_sayisi "$(s "select count(*) from pg_roles where rolname !~ '^pg_'")"
  kunye veri_boyutu "$(du -sb "$VERI" | cut -f1)"; kunye bos_alan "$(bos "$(yer)")"
}

yer() { [ -d "$KOK" ] && echo "$KOK" || echo /var/lib; }
bos() { df -B1 --output=avail "$1" | tail -1 | xargs; }
yeni_veri() { # major: where pg_createcluster will put the data
  local x; x=$(sed -nE "s/^[[:space:]]*data_directory[[:space:]]*=[[:space:]]*'?([^'#]*[^'# ])'?.*/\1/p" /etc/postgresql-common/createcluster.conf 2>/dev/null | tail -1); x=${x:-/var/lib/postgresql/%v/%c}
  x=${x//%v/$1}; echo "${x//%c/$AD}"
}
disk_bak() { # major: "yer gerek boş" for each file system. Backup and dump go to ours, the new cluster to its own; 10% on top
  local veri k y; veri=$(du -sb "$VERI" | cut -f1); k=$((veri * 22 / 10 + 536870912)); y=$((veri * 11 / 10 + 536870912)); local a b; a=$(yer); b=$(yeni_veri "$1"); while [ ! -d "$b" ]; do b=$(dirname "$b"); done
  if [ "$1" = "$V" ]; then printf '%s\t%s\t%s\n' "$a" "$k" "$(bos "$a")"
  elif [ "$(stat -c %d "$a")" = "$(stat -c %d "$b")" ]; then printf '%s\t%s\t%s\n' "$a" "$((k + y))" "$(bos "$a")"
  else printf '%s\t%s\t%s\n%s\t%s\t%s\n' "$a" "$k" "$(bos "$a")" "$b" "$y" "$(bos "$b")"; fi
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
  local l; if [ "$1" = "$V" ]; then l=$(kucuk_paketler "$2"); else l=$(paketler "$1" "$2"); fi; printf 'surum\t%s\t%s\t%s\t%s\n' "$3" "$2" "$(yukari "$(sed -n 's/.*-postgis-[0-9]*=//p' <<<"$l" | head -1)")" "$(dene "$l" | awk -F'\t' '$1=="engel" && !n++{print $2}')"
}

# what exactly will happen for one chosen version
k_plan() {
  local port=$1 t=$2 m l; [[ $port =~ ^[0-9]{2,5}$ && $t =~ ^[0-9]+\.[0-9]+-[0-9A-Za-z.+~]+$ ]] || son "Geçersiz sürüm"
  bul "$port" || son "Bu portta çalışan cluster yok"; m=${t%%.*}; [ "$m" -ge "$V" ] || son "Hedef sürüm mevcut sürümden büyük olmalı"
  if [ "$m" = "$V" ]; then
    dpkg --compare-versions "$t" gt "$(dpkg-query -W -f '${Version}' "postgresql-$V")" || son "Hedef sürüm mevcut sürümden büyük olmalı"
    apt_ozel; dene "$(kucuk_paketler "$t")"
    l=$(pg_lsclusters -h | awk -v m="$V" -v a="$AD" '$1==m && $2!=a && $4 ~ /^online/{print $1 "/" $2 " (port " $3 ")"}' | paste -sd' ')
    [ -z "$l" ] || echo "engel${T}Aynı paketleri kullanan başka cluster var: $l. Paket değişince o da kapanır; bu sürümde desteklenmiyor."
    disk_satir "$m"; printf 'port\t%s\n' "$port"; return
  fi
  apt_ozel; l=$(uyumlu "$m" "$t" "$(paketler "$m" "$t")"); dene "$l"
  if [ -n "$(pg_lsclusters -h | awk -v m="$m" -v a="$AD" '$1==m && $2!=a')" ] && [ "$(dpkg-query -W -f '${Version}' "postgresql-$m" 2>/dev/null)" != "$t" ]; then
    echo "engel${T}Bu sunucuda başka bir PostgreSQL $m cluster'ı var; paket değişince o da yeniden başlar."; fi
  if [ -n "$(pg_lsclusters -h | awk -v m="$m" -v a="$AD" '$1==m && $2==a')" ]; then hedef_bosalt_mi "$m" || echo "engel${T}Bu sunucuda $m/$AD cluster'ı zaten var. Gerekmiyorsa yönetici şunu çalıştırır: sudo pg_dropcluster $m $AD"; fi
  disk_satir "$m"
  printf 'port\t%s\n' "$(bos_port 5444)"
}
disk_satir() {
  disk_bak "$1" | awk -F'\t' -v OFS='\t' '{print "disk", $2, $3, $1; if ($3 < $2) printf "engel\tBoş alan yetmiyor: %s için %d MB gerekli, %d MB var.\n", $1, $2/1048576, $3/1048576}'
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
  kilit; baska_is_yok
  e=$(k_bilgi "$port" | awk -F'\t' '$1=="bulgu" && $2=="engel"{print $3}'); [ -z "$e" ] || son "Engel var: $(tek <<<"$e")"
  e=$(k_plan "$port" "$t" | awk -F'\t' '$1=="engel"{print $2}'); [ -z "$e" ] || son "Engel var: $(tek <<<"$e")"
  bul "$port"
  IS=$(date +%Y%m%d-%H%M%S) J=$KOK/$IS; mkdir -p "$J/d"; chmod 711 "$J"
  cat "$BETIK" >"$J/betik"; chmod 700 "$J/betik"
  fallocate -l 64M "$J/pay" 2>/dev/null || true # given back first when the disk is full
  yaz v "$V"; yaz ad "$AD"; yaz veri "$VERI"; yaz port "$P"; yaz osok "$OSOK"; yaz pv "$t"; yaz yv "${t%%.*}"; yaz yp ""; yaz prova "$([ "${t%%.*}" = "$V" ] && echo 0 || echo "$prova")"; yaz eski_pv "$(dpkg-query -W -f '${Version}' "postgresql-$V")"; yaz kim "$kim"; yaz test_rol "$rol"; yaz test_ip "$ip"
  yaz basladi "$(date +%s)"; yaz sunucu "$(hostname)"; yaz eski "$(sql e postgres -c "select split_part(current_setting('server_version'),' ',1)")"; yaz yeni "$(yukari "$t")"
  : >"$J/log"; : >"$J/adimlar"; : >"$J/rapor"
  cat >"$J/GERI-DONUS.txt" <<EOF
pgdbmanager açılmıyorsa eski PostgreSQL'e dönmek için bu sunucuda şunu çalıştır:

  sudo bash $J/betik geri $IS $(hostname)

Eski veri dizini: $VERI (hiç silinmez)
Eski veri dizini de açılmıyorsa: $J/yedek/veri fiziksel yedektir. Yazmalar durmadan önce alındı;
sonrasında yazılanlar $J/dump içindeki dökümde vardır (taşıma adımına gelindiyse).
EOF
  acilis_kur; kos hazirla "$IS"; echo "is${T}$IS"
}

k_devam() { # is: go on after a failure in the preparation; the backup must still be of today
  is_ac "$1"; [ "$(oku durum)" = hata ] && [ -z "$(oku kesinti_basladi)" ] || son "Bu iş sürdürülemez"
  [ $(($(date +%s) - $(oku basladi))) -lt 86400 ] || son "İşin yedeği bir günden eski; yeni bir iş başlat"
  kilit; baska_is_yok "$IS"
  sed -i -E "/^[0-9]+${T}(paket|yeni)${T}/d" "$J/adimlar" # the new cluster was taken away, its packages may have changed
  cat "$BETIK" >"$J/betik"; yaz bitti ""; yaz istek ""; fallocate -l 64M "$J/pay" 2>/dev/null || true; acilis_kur; kos hazirla "$IS"
}

# ---------------------------------------------------------------- phase 1: online, nobody is disturbed
k_hazirla() {
  iz_al
  adim onkontrol "Ön kontrol" a_onkontrol
  adim yedek "Tam yedek alınıyor" a_yedek
  adim yedek_dogrula "Yedek dosyaları doğrulanıyor" a_yedek_dogrula
  adim yedek_ac "Yedek geçici kopyada açılıyor" a_yedek_ac
  if kucuk; then adim eskipaket "Şimdiki paketler geri dönüş için saklanıyor" a_eskipaket; yaz durum kesinti_onayi; log "Hazır. Kesinti onayı bekleniyor."; return; fi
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
  (cd "$J/yedek" && sha256sum ayar.tar.gz paketler.txt veri/PG_VERSION veri/global/pg_control $([ ! -e veri/backup_manifest ] || echo veri/backup_manifest) >MANIFEST.sha256)
  yaz yedek_boyut "$(du -sb "$J/yedek" | cut -f1)"; log "Yedek: $J/yedek ($(du -sh "$J/yedek" | cut -f1))"
}
yedek_saglam() { [ "$(du -sb "$J/yedek" 2>/dev/null | cut -f1)" = "$(oku yedek_boyut)" ] && (cd "$J/yedek" && sha256sum --quiet -c MANIFEST.sha256 >/dev/null 2>&1); }
a_yedek_dogrula() {
  yedek_saglam || hata "Yedek dosyaları alındığı gibi değil"
  if [ -x "$B/pg_verifybackup" ]; then calis "Yedek bozuk" pg "$B/pg_verifybackup" "$J/yedek/veri"; else log "PostgreSQL $V yedeği dosya dosya doğrulayamıyor (pg_verifybackup 13 ile geldi); açılan kopyadaki bütün veriler okunacak"; fi
}
a_yedek_ac() { # a copy is opened, the backup itself stays as it was taken
  local k=$J/deneme p d l a b; deneme_kapat; rm -rf "$k"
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
  l=$(dbler e)
  while IFS= read -r d; do
    a=$(pg "$B/psql" -XqAt -h "$k/soket" -p "$p" -d "$(kaynak_db "$d")" -c "select count(*), coalesce(sum(relnatts),0) from pg_class where relkind in ('r','p','v','m','S') and relpersistence='p'")
    log "$d açıldı: $a (nesne|kolon)"
    if [ ! -x "$B/pg_verifybackup" ]; then # every row is read; not with pg_dump, the one of this version has CVE-2026-19385
      local kopya=$k # "calis" has a k of its own
      yedek_sql() { pg "$B/psql" -XqAt -v ON_ERROR_STOP=1 -h "$kopya/soket" -p "$p" -d "$(kaynak_db "$d")" "$@"; }; yedek_oku() { yedek_sql -f - <"$J/oku.sql"; }
      yedek_sql -c "select $(satir_sonu "format('copy (select * from only %I.%I) to ''/dev/null'';', nspname, relname)") from pg_class c join pg_namespace n on n.oid=relnamespace where (relkind='r' or relkind='m' and relispopulated) and relpersistence='p'" >"$J/oku.sql"
      echo 'select count(*), sum(length(data)) from pg_largeobject;' >>"$J/oku.sql"; calis "Yedekteki $d veritabanı okunamadı" yedek_oku; rm -f "$J/oku.sql"
    fi
  done <<<"$l"
  b=$(pg "$B/psql" -XqAt -h "$k/soket" -p "$p" -d postgres -c 'select count(*) from pg_database where datallowconn'); a=$(grep -c . <<<"$l")
  deneme_kapat; rm -rf "$k"; [ "$a" = "$b" ] || hata "Yedekte $b veritabanı var, sunucuda $a."
}
deneme_kapat() { [ ! -e "$J/deneme/postmaster.pid" ] || pg "$B/pg_ctl" -D "$J/deneme" -m immediate -w stop >/dev/null 2>&1 || true; }

a_paket() {
  local l e f=/etc/postgresql-common/createcluster.d/pgdbm-yukselt.conf
  local n; for n in 1 2 3; do # and right while we read them, too
    liste_yenile
    A=$(mktemp -d /tmp/pgdbm-apt.XXXXXX); chmod 755 "$A"; APT=(); l=$(uyumlu "$YV" "$PV" "$(paketler "$YV" "$PV")"); rm -rf "$A"; e=$(dene "$l"); sed 's/\t/: /' <<<"$e" | gunluk
    e=$(awk -F'\t' '$1=="engel"{print $2}' <<<"$e"); if [ -z "$e" ]; then break; elif [ "$n" = 3 ]; then hata "$(tek <<<"$e")"; fi; sleep 5; done
  # the package must not make its own "main" cluster
  grep -qs '^include_dir' /etc/postgresql-common/createcluster.conf || hata "postgresql-common çok eski: createcluster.d desteklenmiyor"
  yaz kurulum 1; mkdir -p "$(dirname "$f")"; chmod 755 "$(dirname "$f")"; echo 'create_main_cluster = false' >"$f"; chmod 644 "$f"
  if ! aptla install -y -qq --no-remove --allow-downgrades $l; then rm -f "$f"; tail -15 "$J/apt.log" | gunluk; hata "Paket kurulumu başarısız: $(grep -m1 '^E:' "$J/apt.log" || true)"; fi
  rm -f "$f"; [ "$("$YB/postgres" --version | awk '{print $3}')" = "$(oku yeni)" ] || hata "Kurulan sürüm istenen sürüm değil"
  [ "$(systemctl show -p ActiveEnterTimestampMonotonic --value "postgresql@$V-$AD")" = "$(cat "$J/d/eski_acilis")" ] || log "UYARI: eski PostgreSQL paket kurulumu sırasında yeniden başladı"
  iz_al; log "Kuruldu: $("$YB/postgres" --version)"
}

a_yeni() {
  yeni_ac
  local x d l; rm -f "$J/eklentiler"; l=$(dbler e)
  # extensions, settings and access rules are checked now, long before the outage
  while IFS= read -r d; do
    x=$(comm -23 <(sql e "$d" -c 'select extname from pg_extension' | sort) <(sql y postgres -c 'select name from pg_available_extensions' | sort) | xargs)
    [ -z "$x" ] || hata "$d: hedef sürümde bulunmayan eklenti: $x"
    sql e "$d" -c 'select quote_ident(extname) from pg_extension' >>"$J/eklentiler"
  done <<<"$l"
  sql y postgres -c 'drop database if exists pgdbm_ref' 2>/dev/null; sql y postgres -c 'create database pgdbm_ref template template0'
  while IFS= read -r x; do PGO='-c search_path=public' calis "$x eklentisi PostgreSQL $(oku yeni) ile açılmıyor" sql y pgdbm_ref -c "create extension if not exists $x cascade"; done < <(sort -u "$J/eklentiler")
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
yeni_sil() { # our own new cluster, as long as nobody ever worked in it
  local k=/etc/postgresql/${YV:?}/${AD:?} v; [ "$V" != "$YV" ] && [ -z "$(oku acildi)" ] || return 0
  [ "$(cat "$k/pgdbm-yukselt" 2>/dev/null)" = "$IS" ] || [ "$(oku olusuyor)" = 1 ] || return 0
  v=$(yeni_veri "$YV"); pg_dropcluster --stop "$YV" "$AD" 2>&1 | gunluk || true
  rm -rf "$k" "$v" 2>/dev/null || find "$v" -mindepth 1 -delete || log "$v silinemedi" # a mount point can only be emptied
  systemctl reset-failed "postgresql@$YV-$AD" 2>/dev/null || true; yaz olusuyor "" # also what a creation cut short has left
}
yeni_ac() { # an empty new cluster, local only, with the old locale and the old settings that still exist
  local enc col cty x d k
  k=/etc/postgresql/${YV:?}/${AD:?}
  yeni_sil; if [ -e "$k/postgresql.conf" ]; then hedef_bosalt_mi "$YV" || hata "$YV/$AD cluster'ı bu işe ait değil"; pg_dropcluster --stop "$YV" "$AD"; rm -rf "$k"; fi
  [ ! -e "$(yeni_veri "$YV")" ] || hata "$(yeni_veri "$YV") klasörü zaten var"
  YP=$(bos_port 5444); yaz yp "$YP"
  IFS=$T read -r enc col cty < <(sql e postgres -c "select pg_encoding_to_char(encoding), datcollate, datctype from pg_database where datname='template0'")
  k=(); for x in messages monetary numeric time; do k+=("--lc-$x=$(sql e postgres -c "show lc_$x")"); done
  if [ "$V" -ge 15 ]; then # a cluster made with ICU or the built-in order gets the same
    IFS=$T read -r x d < <(sql e postgres -c "select datlocprovider, coalesce($([ "$V" -ge 17 ] && echo datlocale || echo daticulocale),'') from pg_database where datname='template0'")
    case $x in i) k+=(-- --locale-provider=icu "--icu-locale=$d") ;; b) k+=(-- --locale-provider=builtin "--builtin-locale=$d") ;; esac
  fi
  yaz olusuyor 1; [ "$(oku olusuyor)" = 1 ] || hata "Sunucuda disk doldu"
  pg_createcluster "$YV" "$AD" -p "$YP" --start-conf=manual -e "$enc" --lc-collate="$col" --lc-ctype="$cty" "${k[@]}" >"$J/createcluster.log" 2>&1 || { tail -5 "$J/createcluster.log" | gunluk; hata "Yeni cluster oluşturulamadı"; }
  echo "$IS" >"$(yayar pgdbm-yukselt)"; yaz olusuyor ""; kisitli_hba
  # certificates kept in the data directory under a relative name, and what the service starts with
  k=$(yeni_veri "$YV"); x=$(sql e postgres -c "select setting from pg_settings where name in ('ssl_cert_file','ssl_key_file','ssl_ca_file','ssl_crl_file','ssl_dh_params_file','krb_server_keyfile') and setting !~ '^(/|FILE:|\$)' and setting<>''")
  while IFS= read -r x; do [ -z "$x" ] || [ ! -f "$VERI/$x" ] || install -D -p -o postgres -g postgres -m 600 "$VERI/$x" "$k/$x"; done <<<"$x"
  for x in environment pg_ctl.conf; do [ ! -f "/etc/postgresql/$V/$AD/$x" ] || cp -p "/etc/postgresql/$V/$AD/$x" "$(yayar "$x")"; done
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
  # newer versions warn at every login with an md5 password: the clients would see something they never saw
  if grep -qx md5_password_warnings "$J/yeni-adlar" && [ "$(sql e postgres -c "select count(*) from pg_authid where rolpassword like 'md5%'")" != 0 ]; then echo "md5_password_warnings = off" >>"$(yayar conf.d/pgdbm-eski-ayarlar.conf)"; fi
  chown postgres: "$(yayar conf.d/pgdbm-eski-ayarlar.conf)"; chmod 644 "$(yayar conf.d/pgdbm-eski-ayarlar.conf)"
  [ ! -s "$J/ayar-raporu" ] || log "Yeni sürümde olmayan ayarlar taşınmadı: $(tek <"$J/ayar-raporu")"
  pg_ctlcluster "$YV" "$AD" restart || { tail -5 "/var/log/postgresql/postgresql-$YV-$AD.log" | gunluk; hata "Yeni cluster eski ayarlarla açılmadı"; }
  sql y postgres -c 'select 1' >/dev/null
}

# ---------------------------------------------------------------- moving one database
sikistir() { [ "$YV" -ge 16 ] && echo --compress=lz4 || echo --compress=1; }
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
# Columns a version does not have yet are written as the value they get in a newer one.
uyarla() { # major, query
  local q=$2
  if [ "$1" -lt 12 ]; then q=${q//attgenerated::text/"''::text"}; q=${q//select c.\*,/"select c.oid, c.*,"}; q=${q//select p.\*,/"select p.oid, p.*,"}; q=${q//select t.\*,/"select t.oid, t.*,"}; fi # oid was a hidden column
  [ "$1" -ge 11 ] || { q=${q//prokind/"case when proisagg then 'a' when proiswindow then 'w' else 'f' end"}; q=${q//pubtruncate/false}; }
  if [ "$1" -ge 17 ]; then q=${q//SAGLAYICI/"datlocprovider::text||coalesce('/'||datlocale,'')"}
  elif [ "$1" -ge 15 ]; then q=${q//SAGLAYICI/"datlocprovider::text||coalesce('/'||daticulocale,'')"}; else q=${q//SAGLAYICI/"'c'"}; fi
  # rights on settings came with 15, options of a membership with 16: compared when both sides know them
  if [ "$V" -ge 15 ]; then q+="union all select 'yetki:ayar', parname, (select string_agg(format('%s:%s%s', pg_get_userbyid(grantee), privilege_type, case when is_grantable then '*' else '' end), ' ' order by pg_get_userbyid(grantee), privilege_type) from aclexplode(paracl)) from pg_parameter_acl"$'\n'; fi
  if [ "$V" -ge 16 ]; then q+="union all select 'üyelik seçeneği', r.rolname||' → '||m.rolname||' ('||g.rolname||')', concat_ws(' ', inherit_option, set_option, admin_option) from pg_auth_members a join pg_authid r on r.oid=roleid join pg_authid m on m.oid=member join pg_authid g on g.oid=grantor where m.rolname !~ '^pg_'"$'\n'; fi
  printf '%s;\n' "$q"
}
katalog() { local v=$V; [ "$1" = e ] || v=$YV; sql "$1" "$2" -c "$(V=14 uyarla "$v" "$KATALOG")"; }
genel() { local v=$V; [ "$1" = e ] || v=$YV; sql "$1" postgres -c "$(uyarla "$v" "$GENEL")"; }
KATALOG=$(cat <<'SQL'
set search_path = pg_catalog; set datestyle='ISO, YMD'; set quote_all_identifiers = off;
with ns as (select oid, nspname, nspowner, nspacl from pg_namespace n where nspname !~ '^pg_' and nspname <> 'information_schema'),
e as (select classid, objid from pg_depend where deptype = 'e' and refclassid = 'pg_extension'::regclass),
c as (select c.*, format('%I.%I', nspname, relname) ad from pg_class c join ns on ns.oid = relnamespace
      where relkind in ('r','p','v','m','S','f') and not exists (select from e where classid='pg_class'::regclass and objid=c.oid)),
p as (select p.*, format('%I.%I(%s)', nspname, proname, oidvectortypes(proargtypes)) ad from pg_proc p join ns on ns.oid=pronamespace
      where not exists (select from e where classid='pg_proc'::regclass and objid=p.oid) and not exists (select from pg_depend d where d.classid='pg_proc'::regclass and d.objid=p.oid and d.deptype='i')), -- 14 makes more of its own for a range type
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
union all select 'uzak sunucu', srvname::text, concat_ws(' ', pg_get_userbyid(srvowner), md5(coalesce((select string_agg(o, ',' order by o) from unnest(srvoptions) o),''))) from pg_foreign_server
union all select 'kullanıcı eşlemesi', s.srvname||'/'||case umuser when 0 then 'PUBLIC' else pg_get_userbyid(umuser) end, left(md5(coalesce((select string_agg(o, ',' order by o) from unnest(umoptions) o),'')),8) from pg_user_mapping u join pg_foreign_server s on s.oid=umserver
union all select 'publication', pubname::text, concat_ws(' ', pg_get_userbyid(pubowner), puballtables, pubinsert, pubupdate, pubdelete, pubtruncate, (select string_agg(prrelid::regclass::text, ',' order by prrelid::regclass::text) from pg_publication_rel where prpubid=p.oid)) from pg_publication p
union all select 'event trigger', evtname::text, concat_ws(' ', evtevent, evtfoid::regprocedure, evtenabled, pg_get_userbyid(evtowner)) from pg_event_trigger v where not exists (select from e where classid='pg_event_trigger'::regclass and objid=v.oid)
union all select 'yorum', c.ad||coalesce('.'||(select quote_ident(attname) from pg_attribute where attrelid=c.oid and attnum=objsubid and objsubid>0),''), md5(description) from c join pg_description d on classoid='pg_class'::regclass and objoid=c.oid
union all select 'yorum:fonksiyon', ad, md5(description) from p join pg_description on classoid='pg_proc'::regclass and objoid=p.oid
union all select 'sayı', x, n::text from (
  select 'operator' x, count(*) n from pg_operator o join ns on ns.oid=oprnamespace where not exists (select from e where classid='pg_operator'::regclass and objid=o.oid)
  union all select 'cast', count(*) from pg_cast k where k.oid>=16384 and not exists (select from pg_depend d where d.classid='pg_cast'::regclass and d.objid=k.oid and d.deptype in ('e','i'))
  union all select 'collation', count(*) from pg_collation k join ns on ns.oid=collnamespace
  union all select 'text search', count(*) from pg_ts_config k join ns on ns.oid=cfgnamespace
  union all select 'istatistik nesnesi', count(*) from pg_statistic_ext k join ns on ns.oid=stxnamespace) q
SQL
)
GENEL=$(cat <<'SQL'
set search_path = pg_catalog;
select 'rol', rolname::text, concat_ws(' ', 'super='||rolsuper, 'inherit='||rolinherit, 'createrole='||rolcreaterole, 'createdb='||rolcreatedb, 'login='||rolcanlogin, 'repl='||rolreplication, 'bypassrls='||rolbypassrls, 'limit='||rolconnlimit, 'bitiş='||coalesce((rolvaliduntil at time zone 'UTC')::text,''), 'parola='||case when rolpassword is null then 'yok' else left(md5(rolpassword),8) end) from pg_authid where rolname !~ '^pg_'
union all select 'üyelik', r.rolname||' → '||m.rolname, 'admin='||bool_or(admin_option) from pg_auth_members a join pg_authid r on r.oid=roleid join pg_authid m on m.oid=member where m.rolname !~ '^pg_' group by 1,2
union all select 'rol/veritabanı ayarı', coalesce(rolname::text,'*')||'@'||coalesce(datname::text,'*'), array_to_string(array(select unnest(setconfig) order by 1),' ') from pg_db_role_setting left join pg_authid r on r.oid=setrole left join pg_database d on d.oid=setdatabase
union all select 'veritabanı', datname::text, concat_ws(' ', pg_get_userbyid(datdba), pg_encoding_to_char(encoding), datcollate, datctype, 'sıralama='||SAGLAYICI, 'şablon='||datistemplate, 'limit='||datconnlimit,
  (select string_agg(format('%s:%s%s', case grantee when 0 then 'PUBLIC' else pg_get_userbyid(grantee) end, privilege_type, case when is_grantable then '*' else '' end), ' ' order by grantee=0, pg_get_userbyid(grantee), privilege_type) from aclexplode(coalesce(datacl, acldefault('d', datdba))))) from pg_database where datname<>'template0'
union all select 'yorum:rol', rolname::text, md5(description) from pg_shdescription join pg_authid a on a.oid=objoid where classoid='pg_authid'::regclass and rolname !~ '^pg_'
union all select 'yorum:veritabanı', datname::text, md5(description) from pg_shdescription join pg_database d on d.oid=objoid where classoid='pg_database'::regclass and datname<>'template0'
SQL
)
# A name can hold a line break. The commands made below are read line by line, so none may get through.
satir_sonu() { printf "translate(%s, E'\\\\n\\\\r', '  ')" "$1"; }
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
select boy||E'\t'||translate(format('select %L, %L, count(*), coalesce(sum((''x''||left(h,16))::bit(64)::bigint::numeric),0)||''/''||coalesce(sum((''x''||right(h,16))::bit(64)::bigint::numeric),0) from (select md5(%s) h from only %s %s) s;',
  case relkind when 'm' then 'matview' else 'satır' end, ad, satir, ad, coalesce(kosul,'')), E'\n\r', '  ') from s order by boy desc;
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
    function tur(a) { return (a ~ /^matview\t/ && (a in y)) ? "mview" : "fark" }' "$2" "$3"
}
# A dump carries the query of a materialized view and fills it anew. So rows that were out of date on the old
# server are fresh on the new one. That is the one difference with a reason; each view has to prove it.
# Their query may call functions. The ones of postgres and of extensions are run here, nobody else's.
mview_guvenli() { # db, 'ad'::regclass
  [ "$(sql e "$1" -c "with recursive r(oid) as (select $2::oid union select p.refobjid from r join pg_rewrite q on q.ev_class=r.oid join pg_depend p on p.classid='pg_rewrite'::regclass and p.objid=q.oid and p.refclassid='pg_class'::regclass and p.refobjid<>r.oid),
    b as (select distinct p.refclassid k, p.refobjid o from r join pg_rewrite q on q.ev_class=r.oid join pg_depend p on p.classid='pg_rewrite'::regclass and p.objid=q.oid where p.refobjid>=16384),
    s as (select k, o, proowner sahip from b join pg_proc x on k='pg_proc'::regclass and x.oid=o union all select k, o, oprowner from b join pg_operator x on k='pg_operator'::regclass and x.oid=o union all select k, o, typowner from b join pg_type x on k='pg_type'::regclass and x.oid=o and typtype='d')
    select count(*) from s join pg_roles u on u.oid=sahip where not rolsuper and not exists (select from pg_depend e where e.classid=k and e.objid=o and e.deptype='e')")" = 0 ]
}
mview_neden() { # db, w: turns the "mview" lines of $R into "beklenen" or "fark"
  local d=$1 w=$2 ad satir def e y k kim; grep -a '^mview' "$R" >"$w/mview" || return 0; sed -i '/^mview/d' "$R"
  ozet_al() { { [ "$1" = y ] || echo "$bas"; echo "$OZET_BAS"; printf '%s\n' "$2"; } >"$w/mview.sql"; sql "$1" "$d" -f - <"$w/mview.sql" 2>>"$w/mview.hata" | cut -f3- | tr '\t' ' '; }
  while IFS=$T read -r _ _ _ ad _; do
    satir=$(grep -aF "from only $ad " "$w/sorgu" | grep -a "'matview'" | head -1); satir=${satir#*"$T"}
    def=$(sql y "$d" -c "set search_path=pg_catalog; select rtrim(pg_get_viewdef('${ad//\'/\'\'}'::regclass), ';')")
    k=$(ozet_al y "$satir"); satir=${satir/"from only $ad "/"from ($def) t "}; e= y= kim=
    if mview_guvenli "$d" "'${ad//\'/\'\'}'::regclass"; then e=$(ozet_al e "$satir" || true); y=$(ozet_al y "$satir" || true); else kim=" (sorgusu yönetici olmayan bir kullanıcının fonksiyonunu çağırdığı için burada denenmedi)"; fi
    if [ -n "$e" ] && [ "$e" = "$k" ]; then k="beklenen${T}Eski sunucudaki içeriği güncel değildi; taşınırken sorgusu yeniden çalıştı ve güncellendi"
    elif [ -n "$y" ] && [ "$y" != "$k" ]; then k="beklenen${T}Sorgusu her çalıştığında başka sonuç veriyor (örneğin now()); içeriği taşıma anında yeniden hesaplandı"
    elif [ -n "$(sql y "$d" -c "set search_path=pg_catalog; with recursive r(oid) as (select '${ad//\'/\'\'}'::regclass::oid union select p.refobjid from r join pg_rewrite q on q.ev_class=r.oid join pg_depend p on p.classid='pg_rewrite'::regclass and p.objid=q.oid and p.refclassid='pg_class'::regclass and p.refobjid<>r.oid)
        select format('%I.%I',nspname,relname) from r join pg_class c on c.oid=r.oid join pg_namespace n on n.oid=relnamespace where relkind='m'" | grep -vxF "$ad" | grep -xF -f <(cut -f4 "$w/mview"))" ]; then k="beklenen${T}Beslendiği materialized view güncel değildi; taşınırken ikisi de güncellendi"
    else k="fark${T}İçerik farklı ve nedeni açıklanamadı$kim. Eski sunucuda REFRESH MATERIALIZED VIEW çalıştırıp yeniden dene"; fi
    printf '%s\t%s\tmaterialized view\t%s\t%s\n' "${k%%"$T"*}" "$d" "$ad" "${k#*"$T"}"
  done <"$w/mview" >>"$R"
}
db_dogrula() { # db: writes to $R; $SNAP set = compare against that snapshot of the live system
  local d=$1 w=$J/dogrula/$(klasor "$1") i t enc ps
  rm -rf "$w"; install -d -o postgres -g postgres -m 700 "$J/dogrula" "$w"
  local bas=""; [ -z "${SNAP:-}" ] || bas="begin isolation level repeatable read read only; set transaction snapshot '$SNAP';"
  # 1. catalogs
  katalog e "$d" >"$w/kat.e0" & ps=($!); katalog y "$d" >"$w/kat.y0" & ps+=($!)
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
  if [ -z "${SNAP:-}" ]; then sql e "$d" -c "set search_path=pg_catalog; select E'1\t'||$(satir_sonu "format('select ''sequence değeri'', %L, last_value, is_called from %I.%I;', format('%I.%I',nspname,relname), nspname, relname)") from pg_class c join pg_namespace n on n.oid=relnamespace where relkind='S' and nspname !~ '^pg_' order by 1" >>"$w/sorgu"; fi
  echo "1${T}select 'large object', 'hepsi', count(*), coalesce(sum(('x'||left(h,16))::bit(64)::bigint::numeric),0) from (select md5(oid||':'||pg_get_userbyid(lomowner)||':'||(select string_agg(format('%s:%s%s', case grantee when 0 then 'PUBLIC' else pg_get_userbyid(grantee) end, privilege_type, is_grantable), ' ' order by grantee=0, pg_get_userbyid(grantee), privilege_type) from aclexplode(coalesce(lomacl, acldefault('L', lomowner))))||':'||md5(lo_get(oid))) h from pg_largeobject_metadata) s;" >>"$w/sorgu"
  mekansal "$d" | sed "s/^/1000000$T/" >>"$w/sorgu"
  # the biggest first, each to the worker with the least to do so far: all end at about the same time
  awk -F'\t' -v n="$N" -v w="$w" '{k=0; for(i=1;i<n;i++) if(y[i]<y[k]) k=i; y[k]+=$1+100000; sub(/^[0-9]+\t/,""); print > (w "/pay." k)}' "$w/sorgu"
  ps=(); for t in e y; do for ((i = 0; i < N; i++)); do
    { [ "$t" = y ] || echo "$bas"; echo "$OZET_BAS"; [ ! -f "$w/pay.$i" ] || cat "$w/pay.$i"; } >"$w/is.$t.$i"
    sql "$t" "$d" -f - <"$w/is.$t.$i" >"$w/oz.$t.$i" 2>"$w/oz.$t.$i.hata" & ps+=($!)
  done; done
  # a table that is not the same on both sides can not be read the same way; then the differences found above are the reason
  for i in "${ps[@]}"; do wait "$i" || { cat "$w"/oz.*.hata | grep -m5 . | gunluk || true; fark_var || hata "$d: veri özeti alınamadı"; }; done
  cat "$w"/oz.e.? >"$w/oz.e"; cat "$w"/oz.y.? >"$w/oz.y"; karsilastir "$d" "$w/oz.e" "$w/oz.y" >>"$R"; mview_neden "$d" "$w"
  awk -F'\t' -v OFS='\t' -v db="$d" '$1=="satır"{n++; s+=$3} $1=="mekânsal sorgu"{m++} $1=="sequence değeri"{q++} END{printf "ozet\t%s\t%d\t%.0f\t%d\t%d\n", db, n, s, q, m}' "$w/oz.y" >>"$R"
  # 4. what is meant to differ, with its reason
  comm -13 <(sql e "$d" -c 'select extname,extversion from pg_extension' | sort) <(sql y "$d" -c 'select extname,extversion from pg_extension' | sort) | while IFS=$T read -r i t; do
    printf 'beklenen\t%s\teklenti sürümü\t%s\teski: %s  |  yeni: %s (yeni sürümün paketiyle geldi)\n' "$d" "$i" "$(sql e "$d" -c "select extversion from pg_extension where extname='$i'")" "$t"; done >>"$R"
}
mekansal() { # one index search per indexed geometry column: the lower left quarter of its extent
  # every argument has exactly the type PostGIS asks for: a looser call could end in a function of the same name that somebody else put into that schema
  local s; s=$(sql e "$1" -c "select quote_ident(nspname) from pg_extension join pg_namespace n on n.oid=extnamespace where extname='postgis'"); [ -n "$s" ] || return 0
  s=${s//%/%%}; s=${s//\'/\'\'}
  sql e "$1" -c "select $(satir_sonu "format('set enable_seqscan=off; select ''mekânsal sorgu'', %L, count(*), coalesce(sum($s.st_npoints(%2\$I)),0) from only %3\$s t, (select $s.st_xmin(b) x, $s.st_ymin(b) y, ($s.st_xmin(b)+$s.st_xmax(b))/2 x2, ($s.st_ymin(b)+$s.st_ymax(b))/2 y2 from (select $s.st_extent(%2\$I)::$s.box3d b from only %3\$s) q) k where t.%2\$I operator($s.&&) $s.st_setsrid($s.st_makebox2d($s.st_makepoint(k.x,k.y),$s.st_makepoint(k.x2,k.y2))::$s.geometry,(select $s.st_srid(%2\$I) from only %3\$s where %2\$I is not null limit 1)); reset enable_seqscan;', c.oid::regclass||'.'||attname, attname, c.oid::regclass)")
    from pg_index join pg_class c on c.oid=indrelid join pg_class i on i.oid=indexrelid join pg_am am on am.oid=i.relam join pg_attribute a on attrelid=c.oid and attnum=indkey[0] join pg_type y on y.oid=atttypid join pg_extension x on x.extname='postgis' and x.extnamespace=y.typnamespace
    where amname='gist' and typname='geometry' and typtype='b' and indisvalid and c.relkind='r' and c.relpersistence='p' order by c.reltuples desc limit 50"
}
genel_dogrula() {
  install -d -o postgres -g postgres -m 700 "$J/dogrula"
  genel e | sort >"$J/dogrula/genel.e"; genel y | sort >"$J/dogrula/genel.y"; karsilastir '(sunucu)' "$J/dogrula/genel.e" "$J/dogrula/genel.y" >>"$R"
  printf 'beklenen\t(sunucu)\tPostgreSQL sürümü\t-\teski: %s  |  yeni: %s\n' "$(oku eski)" "$(oku yeni)" >>"$R"
  [ "$V" -ge 17 ] || [ "$YV" -lt 17 ] || printf 'beklenen\t(sunucu)\tMAINTAIN yetkisi\t-\tPostgreSQL 17 ile gelen yeni yetki; tabloda tüm yetkileri olanlara o da verilir\n' >>"$R"
  # pg_attribute docs: options that start with pg_ are the server's own and can not be set via DDL
  printf 'beklenen\t(sunucu)\tiç kolon damgası\tpg_attver\tsunucunun kendi tuttuğu kayıt; kullanıcı ayarı değildir, her sunucuda farklıdır\n' >>"$R"
  while IFS= read -r x; do printf 'beklenen\t(sunucu)\tkaldırılan ayar\t%s\tyeni sürümde yok, taşınmadı\n' "$x"; done <"$J/ayar-raporu" >>"$R"
}
hepsi_var() { [ "$(grep -c '^ozet' "$R")" = "$(grep -c . <<<"$1")" ] || hata "Doğrulanmayan veritabanı var"; } # names: each of them has its line in the report
fark_var() { grep -q '^fark' "$R"; }

a_prova() { # each database against one snapshot of it, while the live system keeps writing
  local d l t0 k=$J/prova; t0=$(date +%s); rm -rf "$k"; install -d -o postgres -g postgres -m 700 "$k"; R=$J/prova.rapor; : >"$R"
  [ -z "$(oku prova_basladi)" ] || yeni_ac; yaz prova_basladi "$t0" # a try cut short leaves half a target
  genel_tasi "$k"; l=$(dbler e)
  while IFS= read -r d <&3; do
    log "Prova: $d"
    coproc TUT { sql e "$d"; }
    local tut=$TUT_PID; echo 'begin isolation level repeatable read read only; select pg_export_snapshot();' >&"${TUT[1]}"; read -r SNAP <&"${TUT[0]}"
    db_dok "$d" "$k"; log "  döküldü, yükleniyor"; db_yukle "$d" "$k"; log "  yüklendi, karşılaştırılıyor"; db_dogrula "$d"
    echo '\q' >&"${TUT[1]}"; wait "$tut" || true; SNAP=
  done 3<<<"$l"
  genel_dogrula; pg "$YB/vacuumdb" -h "$YSOK" -p "$YP" --all --analyze-only -j "$N" -q 2>&1 | gunluk
  hepsi_var "$l"; yaz tahmin "$(($(date +%s) - t0 + 30))"; rm -rf "$k"
  if fark_var; then cp "$R" "$J/rapor"; hata "Prova fark buldu: $(grep -c '^fark' "$R") madde. Canlı sisteme dokunulmadı."; fi
  log "Prova temiz, $(($(date +%s) - t0)) saniye sürdü. Gerçek taşıma boş bir cluster'la başlayacak."
  yeni_ac
}

# ---------------------------------------------------------------- phase 2: the outage
k_kesinti() { # is: the user said yes to the outage
  is_ac "$1"; kilit; [ "$(oku durum)" = kesinti_onayi ] || son "İş bu adımda değil"
  acilis_kur; kos tasi "$IS"
}
# Days may lie between the preparation and now. While the live system still runs, everything the outage
# depends on is looked at again, and the new cluster is made anew from today's settings and access rules.
a_kapi() {
  local e v; apt_bekle || hata "Sunucuda $APT_DK dakikadır başka bir paket işlemi sürüyor ($(paketci)). O bittikten sonra yeniden dene."
  e=$(k_bilgi "$P" | awk -F'\t' '$1=="bulgu" && $2=="engel"{print $3}'); [ -z "$e" ] || hata "Engel var: $(tek <<<"$e")"
  if kucuk; then [ "$(dpkg-query -W -f '${Version}' "postgresql-$V")" = "$(oku eski_pv)" ] || hata "PostgreSQL $V paketi hazırlıktan sonra sunucuda zaten değişmiş. Sunucuyu yeniden kontrol et."
  else surum_ayni || hata "Hazırlıktan sonra sunucudaki PostgreSQL $YV paketi değişmiş: istenen $(oku yeni), kurulu $("$YB/postgres" --version 2>/dev/null | awk '{print $3}')."; fi
  yedek_saglam || hata "Yedek silinmiş ya da değişmiş: $J/yedek"
  e=$(disk_bak "$YV" | awk -F'\t' -v b="$(oku yedek_boyut)" -v y="$(yer)" '{if ($1==y) $2-=b; if ($3+0 < $2+0) print $1}'); [ -z "$e" ] || hata "Boş alan artık yetmiyor: $(tek <<<"$e")"
  v=$(sql e postgres -c "select split_part(current_setting('server_version'),' ',1)"); [ "$v" = "$(oku eski)" ] || { log "Eski PostgreSQL hazırlıktan sonra güncellenmiş: $(oku eski) → $v"; yaz eski "$v"; }
  kucuk || a_yeni; iz_al
}
surum_ayni() { [ "$(dpkg-query -W -f '${Version} ${db:Status-Abbrev}' "postgresql-$YV" 2>/dev/null | xargs)" = "$PV ii" ] && [ "$("$YB/postgres" --version | awk '{print $3}')" = "$(oku yeni)" ]; }
k_tasi() {
  adim kapi "Son denetim: canlı sistem hâlâ açık" a_kapi
  if kucuk; then
    adim guncelle "PostgreSQL $(oku yeni) paketleri kuruluyor" a_guncelle
    adim kdogrula "Aynı veriler yeni sürümle denetleniyor" a_kdogrula
    adim gecis "PostgreSQL $(oku yeni) $P portunda açılıyor" a_kac
    bekci_kur "$TEST_DK"; yaz durum dis_test; log "Yeni sürüm $P portunda. Uygulamanın dışarıdan denemesi bekleniyor."; return
  fi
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
  # in a scope of its own: if the job is killed, this server must still be closed properly (a crash empties unlogged tables)
  PG_ON="systemd-run --quiet --scope --collect --unit=$BIRIM-ozel" pg "$B/pg_ctl" -D "$VERI" -l "$J/ozel.log" -w -t 300 -o "-c config_file=/etc/postgresql/$V/$AD/postgresql.conf -c listen_addresses= -c unix_socket_directories=$J/soket -c hba_file=$J/ozel_hba.conf -c external_pid_file= -c autovacuum=off -c default_transaction_read_only=on -c max_logical_replication_workers=0 -c logging_collector=off" start >/dev/null
  OSOK=$J/soket
}
ozel_kapat() { [ ! -S "$J/soket/.s.PGSQL.$P" ] || pg "$B/pg_ctl" -D "$VERI" -m fast -w -t 300 stop >/dev/null || true; OSOK=$(oku osok); }
xid() { sql e postgres -c 'select txid_snapshot_xmax(txid_current_snapshot())'; }
denetim() { "$B/pg_controldata" "$VERI" | sed -nE 's/^(Database cluster state|Latest checkpoint location): *//p' | xargs; }
a_durdur() {
  [ "$(sql e postgres -c 'select count(*) from pg_prepared_xacts')" = 0 ] || hata "Hazırlanmış işlem var"
  yaz kesinti_basladi "$(date +%s)"; [ -n "$(oku kesinti_basladi)" ] || hata "Sunucuda disk doldu" # without this mark nobody would lead back
  pg_ctlcluster "$V" "$AD" stop -m fast; ozel_ac; yaz xid "$(xid)"; log "Eski sunucu dışarıya kapandı; yalnız bu iş erişebiliyor."
}
a_dok() {
  local d l; l=$(dbler e); rm -rf "$J/dump"; install -d -o postgres -g postgres -m 700 "$J/dump"
  genel_tasi "$J/dump"
  while IFS= read -r d <&3; do log "Döküm: $d"; db_dok "$d" "$J/dump"; done 3<<<"$l"
  yaz dump_boyut "$(du -sb "$J/dump" | cut -f1)"
}
a_yukle() { local d l; l=$(dbler e); while IFS= read -r d <&3; do log "Yükleme: $d"; db_yukle "$d" "$J/dump"; done 3<<<"$l"; }
a_analiz() { pg "$YB/vacuumdb" -h "$YSOK" -p "$YP" --all --analyze-only -j "$N" -q 2>&1 | gunluk; }
a_dogrula() {
  local d l; l=$(dbler e); R=$J/rapor; : >"$R"; genel_dogrula
  while IFS= read -r d <&3; do log "Doğrulama: $d"; db_dogrula "$d"; done 3<<<"$l"
  hepsi_var "$l"
  [ "$(xid)" = "$(oku xid)" ] || printf 'fark\t(sunucu)\tyazma\t-\ttaşıma sırasında eski sunucuya yazılmış\n' >>"$R"
  ozel_kapat; yaz denetim "$(denetim)"
  ! fark_var || hata "Doğrulama $(grep -c '^fark' "$R") fark buldu. Geçiş yapılmadı, eski sunucu geri açılıyor."
}

# ---------------------------------------------------------------- phase 3: the switch
adi_dogru() { [ "$1" = "$(hostname)" ] || son "Sunucu adı eşleşmiyor"; }
k_gecis() { # is, sunucu adı
  is_ac "$1"; adi_dogru "$2"; kilit; [ "$(oku durum)" = gecis_onayi ] || son "İş bu adımda değil"
  bekci_kapat; kos gecir "$IS"
}
k_gecir() { adim gecis "Yeni sürüm $P portuna alınıyor" a_gecis; bekci_kur "$TEST_DK"; yaz durum dis_test; log "Yeni sunucu $P portunda. Uygulamanın dışarıdan denemesi bekleniyor."; }
a_gecis() {
  local e=/etc/postgresql/$V/$AD dinle
  ! acik "$V" "$AD" && [ "$(denetim)" = "$(oku denetim)" ] || hata "Eski PostgreSQL onay beklenirken sunucuda yeniden başlatılmış; veriler artık aynı olmayabilir"
  surum_ayni || hata "PostgreSQL $YV paketi onay beklenirken sunucuda değişmiş; doğrulanan sürüm bu değil"
  dinle=$(pg "$B/postgres" -D "$VERI" -c config_file="$e/postgresql.conf" -C listen_addresses 2>/dev/null | tail -1)
  pg_ctlcluster "$YV" "$AD" stop -m fast
  cp -a "$e/postgresql.conf" "$e/postgresql.conf.pgdbm-asil"; cp -a "$e/start.conf" "$e/start.conf.pgdbm-asil"
  pg_conftool "$V" "$AD" set port "$(bos_port $((YP + 1)))"; echo disabled >"$e/start.conf"
  kisitli_hba test; pg_conftool "$YV" "$AD" set port "$P"; pg_conftool "$YV" "$AD" set listen_addresses "$dinle"; cp "$e/start.conf.pgdbm-asil" "$(yayar start.conf)"
  systemctl daemon-reload; pg_ctlcluster "$YV" "$AD" start || hata "Yeni cluster $P portunda açılmadı"
  YP=$P; sql y postgres -c 'select 1' >/dev/null
}
# The app logs in as a user that can only read, so whether the new server takes a write is tried here. Nothing of it stays
yazilir_mi() {
  local l x; l=$(dbler y) || return 1
  while IFS= read -r x; do
    sql y "$x" -c 'begin read write' -c 'create temporary table pgdbm_deneme(x int)' -c 'insert into pg_temp.pgdbm_deneme values (1)' -c rollback >/dev/null </dev/null || { log "Yazma denemesi başarısız: $x"; return 1; }
  done <<<"$l"
}
k_ac() { # is: the app's own test from outside passed
  is_ac "$1"; kilit; [ "$(oku durum)" = dis_test ] || son "İş bu adımda değil"; YP=$P
  if ! yazilir_mi; then geri_basla "yeni sunucuya yazılamadı" "Yeni sunucuya deneme kaydı yazılamadı"; son "Yeni sunucuya deneme kaydı yazılamadı; işlem öncesine dönüldü"; fi
  if ! kucuk; then
    cp "$J/hba.asil" "$(yayar pg_hba.conf)"; cp "$J/ident.asil" "$(yayar pg_ident.conf)"; chown postgres: "$(yayar pg_hba.conf)" "$(yayar pg_ident.conf)"; pg_ctlcluster "$YV" "$AD" reload
  fi
  yaz acildi "$(date +%s)"; bekci_kapat; acilis_kaldir; rm -f "$J/pay"
  yaz bitti "$(date +%s)"; yaz durum tamam; log "Erişim açıldı. Yükseltme tamamlandı."
}

# ---------------------------------------------------------------- a newer minor version: same data, new packages
paketle() { # package, folder: the .deb made again from what is installed, for when the repository has it no longer
  local p=$1 w=$J/paketle f; rm -rf "$w"; mkdir -p "$w/DEBIAN"; chmod 755 "$w" "$w/DEBIAN"
  while IFS= read -r f; do
    if [ "$f" = /. ]; then continue; elif [ -d "$f" ] && [ ! -L "$f" ]; then mkdir -p "$w$f"; chmod 755 "$w$f"
    elif [ -e "$f" ] || [ -L "$f" ]; then cp -a "$f" "$w$f"; elif [[ $f != /usr/share/@(doc|man|locale)/* ]]; then return 1; fi
  done < <(dpkg-query -L "$p")
  dpkg-query -s "$p" | awk '/^Conffiles:/{c=1; next} c && /^ /{next} {c=0} !/^Status:/' >"$w/DEBIAN/control"; chmod 644 "$w/DEBIAN/control"
  for f in /var/lib/dpkg/info/"$p".* /var/lib/dpkg/info/"$p:$(dpkg --print-architecture)".*; do case ${f##*.} in preinst | postinst | prerm | postrm | config | templates | conffiles | shlibs | symbols | triggers) install -m "$([ -x "$f" ] && echo 755 || echo 644)" "$f" "$w/DEBIAN/${f##*.}" ;; esac; done
  dpkg-deb -b "$w" "$2" >/dev/null && rm -rf "$w"
}
a_eskipaket() {
  local p v f k=$J/eski-paket; rm -rf "$k"; install -d -m 755 -o _apt "$k"
  liste_yenile
  while IFS=$T read -r p v; do
    if (cd "$k" && apt-get "${AYRI[@]}" -qq download "$p=$v") >/dev/null 2>&1; then log "Saklandı: $p $v"
    elif paketle "$p" "$k"; then log "Depoda artık yok, kurulu dosyalardan paketlendi: $p $v"
    else hata "$p $v paketi saklanamadı; geri dönüş yolu olmadan güncelleme yapılmaz"; fi
  done < <(kucuk_liste)
  # each of them is opened: right name, right version, whole
  [ -n "$(kucuk_liste)" ] || hata "Kurulu paketler okunamadı"; v=$(for f in "$k"/*.deb; do dpkg-deb --fsys-tarfile "$f" | tar -t >/dev/null && dpkg-deb -W --showformat='${Package}\t${Version}\n' "$f"; done | sort)
  [ "$v" = "$(kucuk_liste | sort)" ] || hata "Saklanan paketler kurulu olanlarla aynı değil"
  p=$(kucuk_paketler "$PV"); v=$(APT=(); dene "$p" | awk -F'\t' '$1=="engel"{print $2}'); [ -z "$v" ] || hata "$(tek <<<"$v")"
  aptla install -y -qq --no-remove --download-only $p || hata "Yeni paketler indirilemedi: $(grep -m1 '^E:' "$J/apt.log" || true)" # not during the outage
}
kat_al() { # e|y: what the closed server says about itself, one file for each database
  local d l w=$J/dogrula; l=$(dbler e); install -d -o postgres -g postgres -m 700 "$w"
  genel e | sort >"$w/genel.$1"; while IFS= read -r d <&3; do katalog e "$d" | sort >"$w/$(klasor "$d").$1"; done 3<<<"$l"
}
a_guncelle() {
  local e=/etc/postgresql/$V/$AD
  yaz kesinti_basladi "$(date +%s)"; [ -n "$(oku kesinti_basladi)" ] || hata "Sunucuda disk doldu"
  pg_ctlcluster "$V" "$AD" stop -m fast; ozel_ac; yaz xid "$(xid)"; kat_al e; ozel_kapat
  cp -a "$e/start.conf" "$e/start.conf.pgdbm-asil"; echo disabled >"$e/start.conf" # the package must not open it before we have looked
  yaz kurulum 1; aptla install -y -qq --no-remove $(kucuk_paketler "$PV") || { tail -15 "$J/apt.log" | gunluk; hata "Paket kurulumu başarısız: $(grep -m1 '^E:' "$J/apt.log" || true)"; }
  surum_ayni || hata "Kurulan sürüm istenen sürüm değil"; iz_al
}
a_kdogrula() {
  local d l w=$J/dogrula x; R=$J/rapor; : >"$R"; ozel_ac; l=$(dbler e); kat_al y; karsilastir '(sunucu)' "$w/genel.e" "$w/genel.y" >>"$R"
  while IFS= read -r d <&3; do
    x=$w/$(klasor "$d"); karsilastir "$d" "$x.e" "$x.y" >>"$R"; printf 'ozet\t%s\t%s\t\t%s\t\n' "$d" "$(awk -F'\t' '$1=="tablo"{n++} END{print n+0}' "$x.y")" "$(awk -F'\t' '$1=="sequence"{n++} END{print n+0}' "$x.y")" >>"$R"
    # the libraries of the extensions must load into the new server
    x=$(sql e "$d" -c "select distinct probin from pg_proc where probin like '\$libdir/%'")
    while IFS= read -r x; do [ -z "$x" ] || calis "$d: eklenti kitaplığı PostgreSQL $(oku yeni) ile açılmıyor" sql e "$d" -c "load '${x//\'/\'\'}'"; done <<<"$x"
  done 3<<<"$l"
  hepsi_var "$l"
  [ "$(xid)" = "$(oku xid)" ] || printf 'fark\t(sunucu)\tyazma\t-\tgüncelleme sırasında yazılmış\n' >>"$R"; ozel_kapat
  printf 'beklenen\t(sunucu)\tPostgreSQL sürümü\t-\teski: %s  |  yeni: %s. Küçük güncelleme veri dosyalarını değiştirmez; satırlar bu yüzden yeniden sayılmadı\n' "$(oku eski)" "$(oku yeni)" >>"$R"
  ! fark_var || hata "Denetim $(grep -c '^fark' "$R") fark buldu."
}
a_kac() { mv -f "/etc/postgresql/$V/$AD/start.conf.pgdbm-asil" "/etc/postgresql/$V/$AD/start.conf"; systemctl daemon-reload; pg_ctlcluster "$V" "$AD" start || hata "PostgreSQL $(oku yeni) $P portunda açılmadı"; sql e postgres -c 'select 1' >/dev/null; }
eski_paketler() { # back to the packages kept before; an update of the system may be holding the lock, so it is tried again
  local n e=/etc/postgresql/$V/$AD; [ -d "$J/eski-paket" ] && [ "$(dpkg-query -W -f '${Version} ${db:Status-Abbrev}' "postgresql-$V" | xargs)" != "$(oku eski_pv) ii" ] || return 0
  [ -e "$e/start.conf.pgdbm-asil" ] || cp -a "$e/start.conf" "$e/start.conf.pgdbm-asil"; echo disabled >"$e/start.conf"; pg_ctlcluster "$V" "$AD" stop -m fast 2>/dev/null || true
  for n in 1 2 3; do apt_bekle || true; dpkg --configure -a 2>&1 | gunluk || true
    if dpkg -i --force-downgrade --force-confold "$J"/eski-paket/*.deb 2>&1 | gunluk; then log "Önceki paketlere dönüldü: $(oku eski_pv)"; yaz kurulum ""; return 0; fi; sleep 5; done
  yaz hata "$(oku hata) Paketler önceki sürüme indirilemedi; sunucu kurulu olan sürümle açıldı."; log "Paketler önceki sürüme indirilemedi"
}

# ---------------------------------------------------------------- the way back, from any point
paket_onar() { # our own installation was cut short: dpkg finishes what it has begun, or the server's next update would be stuck
  if [ -n "$(oku kurulum)" ]; then apt_bekle || true; dpkg --configure -a 2>&1 | gunluk || true; yaz kurulum ""; fi; rm -f /etc/postgresql-common/createcluster.d/pgdbm-yukselt.conf
}
geri_al() { geri_al_ "$1" || return 1; } # called this way "set -e" is off inside: one step that fails must not keep the next ones from being done
geri_al_() { # neden
  rm -f "$J/pay"; yaz durum geri_aliniyor; log "Eski sunucuya dönülüyor: $1"; bekci_kapat
  local e=/etc/postgresql/$V/$AD x
  # written after the switch and not dumped: it is still in the new cluster's folder, say where
  if ! kucuk && [ -n "$(oku acildi)" ] && [ -z "$(oku gecis_sonrasi)" ]; then yaz dokum_yok "$(yeni_veri "$YV")"; log "Geçişten sonra yazılanların dökümü alınamadı; veriler $(yeni_veri "$YV") içinde duruyor."; fi
  deneme_kapat; ozel_kapat; if kucuk; then eski_paketler; fi; paket_onar
  if ! kucuk && [ -d "/etc/postgresql/$YV/$AD" ] && [ "$(cat "$(yayar pgdbm-yukselt)" 2>/dev/null)" = "$IS" ]; then
    pg_ctlcluster "$YV" "$AD" stop -m fast 2>/dev/null || pg_ctlcluster "$YV" "$AD" stop -m immediate 2>/dev/null || true
    echo disabled >"$(yayar start.conf)" || true
    [ "$(pg_conftool -s "$YV" "$AD" show port)" != "$P" ] || pg_conftool "$YV" "$AD" set port "$(oku yp)" || true
  fi
  # renames only: works on a full disk
  for x in postgresql.conf start.conf; do [ ! -e "$e/$x.pgdbm-asil" ] || mv -f "$e/$x.pgdbm-asil" "$e/$x"; done
  systemctl daemon-reload || true
  if ! eski_ac; then yaz durum eski_acilmadi; yaz hata "$(oku hata) Eski cluster açılamadı. Fiziksel yedek: $J/yedek/veri. Yol: $J/GERI-DONUS.txt"; log "Eski cluster açılamadı"; return 1; fi
  yeni_sil; acilis_kaldir; yaz bitti "$(date +%s)"; yaz durum geri_alindi; log "Veritabanı işlem öncesindeki hâlinde: PostgreSQL $(oku eski), $P portunda açık."
}
eski_ac() { # not just anyone on the port: the very cluster we came from. An update may be replacing its files right now, so it is tried again and again
  local x y s=0 u="postgresql@$V-$AD"; x=$("$B/pg_controldata" "$VERI" 2>/dev/null | sed -n 's/^Database system identifier: *//p' || true)
  while :; do
    if acik "$V" "$AD"; then y=$(sql e postgres -c 'select system_identifier from pg_control_system()' 2>/dev/null || true); if [ -n "$y" ] && [ "$y" = "${x:-$y}" ]; then return 0; fi
    elif [ $((s % 5)) = 0 ]; then
      [ "$s" = 0 ] || log "Eski PostgreSQL henüz açılmadı, yeniden deneniyor"
      ! acik_mi "$u" || systemctl stop "$u" || true; systemctl reset-failed "$u" 2>/dev/null || true # systemd may take a start it refused for a running server
      pg_ctlcluster "$V" "$AD" start 2>&1 | gunluk || true; s=$((s + 1)); continue
    fi
    s=$((s + 1)); [ "$s" -lt 300 ] || return 1; sleep 2
  done
}
kucuk() { [ "$V" = "$YV" ]; } # same major: 14.24 -> 14.25
acik_mi() { case $(systemctl show -p ActiveState --value "$1.service") in active | activating | deactivating | reloading) ;; *) return 1 ;; esac; }
geri_suruyor() { acik_mi "$BIRIM" || acik_mi "$BEKCI" || acik_mi "$(basename "$ACILIS" .service)"; }
# neden [hata]: under systemd as well, so a dropped session or a killed process can not leave it half done (see bitti)
geri_basla() {
  yaz geri_neden "$1"; yaz geri_hata "${2:-}"
  if kos geri_yap "$IS"; then while acik_mi "$BIRIM"; do sleep 0.2; done; else yaz hata "$(oku geri_hata)"; geri_al "$1" 9>&-; fi
  [ "$(oku durum)" = geri_alindi ] || son "$(oku hata)"
}
k_geri_yap() { yaz hata "$(oku geri_hata)"; geri_al "$(oku geri_neden)"; }
k_geri() { # is, sunucu adı
  is_ac "$1"; adi_dogru "$2"; kilit; local s; s=$(oku durum)
  [ "$s" != geri_alindi ] || son "İş zaten geri alındı"
  [ "$s" != geri_aliniyor ] || ! geri_suruyor || son "Eski sunucuya zaten dönülüyor"
  [ -d "/etc/postgresql/$V/$AD" ] || son "Eski cluster bu sunucuda yok"; baska_is_yok "$IS"
  # begun before and not finished: go on from there; a dump taken then is kept, not taken again
  case $s in geri_aliniyor | eski_acilmadi) geri_basla "yarım kalan geri dönüş sürdürülüyor"; return ;; esac
  # a job that is done can be taken back only while its own new cluster is still the one on the usual port
  if kucuk && [ -n "$(oku acildi)" ]; then surum_ayni || son "Bu güncellemeden sonra PostgreSQL $V paketi yeniden değişti. Bu iş geri alınamaz."; geri_basla "kullanıcı istedi"; return; fi
  [ -z "$(oku acildi)" ] || [ "$(pg_lsclusters -h | awk -v v="$YV" -v a="$AD" '$1==v && $2==a{print $3}')" = "$P" ] || son "Bu yükseltmeden sonra sunucu yeniden değişti; $P portunda artık $YV/$AD yok. Bu iş geri alınamaz."
  if [ "$s" = calisiyor ]; then yaz istek geri; systemctl stop "$BIRIM.service" || true; [ "$(oku durum)" = geri_alindi ] || geri_basla "kullanıcı istedi"; return; fi
  if [ -n "$(oku acildi)" ]; then kos geri_dok "$IS"; else geri_basla "kullanıcı istedi"; fi
}
k_geri_dok() { # after access was open: first keep what was written to the new cluster since
  local d l k=$J/gecis-sonrasi; YP=$P; l=$(dbler y); yaz istek geri; log "Geçişten sonra yazılanlar dökülüyor"
  kisitli_hba; pg_ctlcluster "$YV" "$AD" reload; sleep 1
  sql y postgres -c "select pg_terminate_backend(pid) from pg_stat_activity where backend_type='client backend' and pid<>pg_backend_pid()" >/dev/null
  rm -rf "$k"; install -d -o postgres -g postgres -m 700 "$k"; pg "$YB/pg_dumpall" -h "$YSOK" -p "$P" --globals-only >"$k/genel.sql"
  while IFS= read -r d <&3; do pg "$YB/pg_dump" -h "$YSOK" -p "$P" -d "$(kaynak_db "$d")" -Fd -j "$N" --create -f "$k/$(klasor "$d")" 2>&1 | gunluk; done 3<<<"$l"
  yaz gecis_sonrasi "$k"; geri_al "kullanıcı istedi"
}
# called by systemd whenever the job's process ends, however it ends
k_bitti() {
  is_ac "$1"
  if [ "$(oku durum)" = geri_aliniyor ]; then log "Geri dönüş yarıda kesildi, sürdürülüyor"; x=$(oku geri_neden); geri_al "${x:-kullanıcı istedi}"; exit 0; fi
  [ "$(oku durum)" = calisiyor ] || exit 0
  yarida "İş beklenmedik biçimde kesildi."
}
# the job can not go on: say why, then back to the state before it
yarida() { # reason if the job itself left none
  local h n; h=$(oku hata); [ -n "$h" ] || [ "$(bos "$KOK")" -gt 1048576 ] || h="Sunucuda disk doldu ($KOK)." # then the job could not write its reason
  if [ "$(oku istek)" = geri ]; then h="Kullanıcı durdurdu"; else h=${h:-$1}; n=$(degisen); [ -z "$n" ] || h="${h%.}.$n"; fi
  rm -f "$J/pay"; yaz hata "$h"; printf '%s\t%s\thata\t%s\n' "$(date +%s)" "$(oku adim)" "$(tek <<<"$h")" >>"$J/adimlar" || true
  if [ -n "$(oku kesinti_basladi)" ] || [ -n "$(oku acildi)" ]; then geri_al "$h"; else on_bitir hata; fi
}
on_bitir() { on_bitir_ "$1" || return 1; }
on_bitir_() { # durum: before the outage the live system was not touched; what we have put beside it goes away
  deneme_kapat; rm -rf "$J/deneme" "$J/prova" "$J/pay"; paket_onar; yeni_sil; acilis_kaldir
  if ! acik "$V" "$AD" "$P"; then log "Eski PostgreSQL bu iş durdurmadan kapanmış, açılıyor"; eski_ac || { yaz durum eski_acilmadi; yaz hata "$(oku hata) Eski cluster açılamadı."; return 1; }; fi
  yaz bitti "$(date +%s)"; yaz durum "$1"; log "Durdu. Veritabanına dokunulmadı; PostgreSQL $(oku eski) $P portunda çalışıyor."
}
k_bekci() {
  is_ac "$1"; exec 9>"$KOK/kilit"; flock -n 9 || exit 0; local n= s; s=$(oku durum)
  case $s in gecis_onayi | dis_test) ;; *) bekci_kapat; exit 0 ;; esac
  if [ "$s" = gecis_onayi ] && acik "$V" "$AD"; then n="Eski PostgreSQL onay beklenirken sunucuda yeniden başlatıldı."
  elif ! surum_ayni; then n="PostgreSQL $YV paketi bu sırada sunucuda değişti; doğrulanan sürüm bu değil."
  elif ! acik "$YV" "$AD"; then n="Yeni PostgreSQL bu sırada sunucuda durduruldu."
  elif [ "$(date +%s)" -ge "$(oku bekci)" ]; then [ "$s" = dis_test ] && n="Uygulama $TEST_DK dakika içinde deneme sonucu göndermedi." || n="$GECIS_DK dakika içinde geçiş onayı gelmedi."; fi
  [ -z "$n" ] || { n+=$(degisen); geri_basla "$n" "$n"; }
}
k_acilis() {
  is_ac "$1"; yaz acilis_no ""; case $(oku durum) in # only a start of the server calls this, so it is the reason, see degisen
    geri_aliniyor | eski_acilmadi) geri_al "$(oku geri_neden)" ;;
    calisiyor) yaz istek ""; yarida "Yükseltme yarım kaldı." ;;
    gecis_onayi | dis_test) yaz hata "Yükseltme onay beklerken yarım kaldı.$(degisen)"; geri_al "$(oku hata)" ;;
    kesinti_onayi) ;; # nothing has happened yet; a_kapi looks at everything again
    *) acilis_kaldir ;;
  esac
}
k_iptal() { # before the outage: just stop, nothing to undo on the live side
  is_ac "$1"; kilit; case $(oku durum) in kesinti_onayi) log "İptal edildi."; on_bitir iptal ;;
    calisiyor) [ -z "$(oku kesinti_basladi)" ] || son "Kesinti başladı; Geri Dön kullan"; yaz istek geri; systemctl stop "$BIRIM.service" ;; *) son "İptal edilecek iş yok" ;; esac
}
k_test_hatasi() { is_ac "$1"; kilit; [ "$(oku durum)" = dis_test ] || son "İş bu adımda değil"; geri_basla "dışarıdan bağlantı denemesi başarısız" "Dışarıdan bağlantı denemesi başarısız"; }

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
  hazirla | tasi | gecir | geri_dok | geri_yap) is_ac "$1"
    # once only: a service that is started again by others (needrestart after a library update) must not begin the work anew
    [ "$(oku izin)" = "$k" ] || exit 0; yaz izin ""; exec 2> >(gunluk); trap 'yakala $LINENO' ERR; SNAP=; "k_$k" ;;
  *) son "Bilinmeyen komut" ;;
esac
