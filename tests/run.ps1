# Güvenlik ve silme testleri. Geçici PostgreSQL kümeleri kurar, işi bitince siler.
# Gerçek veritabanına dokunmaz. Kullanım (depo kökünden):
#   powershell -ExecutionPolicy Bypass -File tests\run.ps1            # testler, dördü yan yana
#   powershell -ExecutionPolicy Bypass -File tests\run.ps1 -Ekran     # ek olarak ekran görüntüleri
#   powershell -ExecutionPolicy Bypass -File tests\run.ps1 -Sakla     # geçici klasörü silme
#   powershell -ExecutionPolicy Bypass -File tests\run.ps1 -Tek imp   # yalnız biri: yetki, sec2, imp, sec
param([switch]$Ekran, [switch]$Sakla, [string]$Tek, [string]$PgBin = $(if ($env:PGBIN) { $env:PGBIN } else { 'C:\Program Files\PostgreSQL\17\bin' }))
$ErrorActionPreference = 'Stop'
if ($Tek) { trap { Write-Host "HATA: $_"; exit 1 } }
$here = $PSScriptRoot; $root = Split-Path $here
$hepsi = 'yetki', 'sec2', 'imp', 'sec', 'ekran'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
foreach ($t in 'initdb', 'pg_ctl', 'psql', 'createdb') { if (-not (Test-Path "$PgBin\$t.exe")) { throw "$PgBin\$t.exe yok. -PgBin ile PostgreSQL bin klasörünü ver." } }

if (-not $Tek) {
    # each test has its own server, window and folder, so they run side by side
    Push-Location $root; try { cargo build; if ($LASTEXITCODE) { throw 'cargo build olmadı' }; cargo test --quiet; if ($LASTEXITCODE) { throw 'cargo test hata verdi' } } finally { Pop-Location }
    $is = foreach ($t in $hepsi | Where-Object { $_ -ne 'ekran' -or $Ekran }) {
        $ek = if ($Sakla) { ' -Sakla' } else { '' }
        $p = Start-Process powershell -ArgumentList "-NoProfile -ExecutionPolicy Bypass -Command `"& '$PSCommandPath' -Tek $t$ek -PgBin '$PgBin' *>&1 | Out-File -Encoding utf8 '$here\.cikti-$t.txt'; exit `$LASTEXITCODE`"" -PassThru -WindowStyle Hidden
        $null = $p.Handle # keeps the exit code readable
        [pscustomobject]@{ ad = $t; p = $p }
    }
    $bad = 0
    foreach ($i in $is) {
        $i.p.WaitForExit(); Write-Host "`n===== $($i.ad)"; Get-Content -Encoding UTF8 "$here\.cikti-$($i.ad).txt"; Remove-Item "$here\.cikti-$($i.ad).txt"
        if ($i.p.ExitCode) { $bad++ }
    }
    if ($bad) { Write-Host "`nSONUÇ: $bad test dosyası hata verdi" -ForegroundColor Red; exit 1 }
    Write-Host "`nSONUÇ: hepsi geçti" -ForegroundColor Green; exit 0
}

$no = [array]::IndexOf($hepsi, $Tek); if ($no -lt 0) { throw "Test yok: $Tek" }
$tmp = Join-Path $here ".calisma-$Tek"; $port = 55432 + $no; $dt = 9340 + $no
$env:PGBIN = $PgBin; $env:PGCLIENTENCODING = 'UTF8'; $env:PGPORT_TEST = $port; $env:DEVTOOLS_TEST = $dt
$env:PGPASSWORD = 'demo-yonetici-1' # the admin of a cluster that lives for a minute
if (Get-NetTCPConnection -LocalPort $port, $dt -State Listen -ErrorAction SilentlyContinue) { throw "$port ya da $dt portu dolu. Önceki test açık kalmış olabilir." }
if (Test-Path $tmp) {
    for ($attempt = 0; $attempt -lt 10; $attempt++) {
        Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
        if (-not (Test-Path $tmp)) { break }
        Start-Sleep -Seconds 2
    }
    if (Test-Path $tmp) { throw 'Önceki testin WebView2 dosyaları hâlâ kullanılıyor.' }
}
New-Item -ItemType Directory -Force "$tmp\lad" | Out-Null

function Invoke-Pg([string]$db, [string[]]$a) {
    & "$PgBin\psql.exe" -h 127.0.0.1 -p $port -U demo -d $db -q -v ON_ERROR_STOP=1 @a
    if ($LASTEXITCODE) { throw "psql hata verdi: $a" }
}
function Start-App {
    $env:LOCALAPPDATA = "$tmp\lad"; $env:WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS = "--remote-debugging-port=$dt"
    $p = Start-Process "$root\target\debug\pgdbmanager.exe" -PassThru
    $env:APP_TEST = $p.Id # whose password window the test answers
    $ErrorActionPreference = 'Continue'; & node "$here\hazir.mjs" $dt 2>&1 | ForEach-Object { Write-Host "$_" }; $up = -not $LASTEXITCODE; $ErrorActionPreference = 'Stop'
    if (-not $up) { Stop-App $p; throw "Uygulama açılmadı (DevTools $dt cevap vermedi)" }
    $n = @(Get-NetTCPConnection -State Listen -OwningProcess $p.Id -ErrorAction SilentlyContinue).Count
    Write-Host "Uygulamanın açtığı port sayısı: $n (0 olmalı)"
    if ($n) { $script:bad++ }
    return $p
}
function Stop-App($p) {
    # not Stop-Process or taskkill: they first ask for more than the program gives anybody
    try { [Diagnostics.Process]::GetProcessById($p.Id).Kill() } catch {}
    # WebView2 lingers a moment; next start must not find the old one on its port
    for ($i = 0; $i -lt 40; $i++) { if (-not (Get-NetTCPConnection -LocalPort $dt -State Listen -ErrorAction SilentlyContinue)) { break }; Start-Sleep -Milliseconds 250 }
}
function Invoke-Node([string]$f, [string[]]$a = @()) {
    # what node writes as an error is a line to show, not a reason to end here without a word
    $ErrorActionPreference = 'Continue'
    Push-Location $tmp; try { & node "$here\$f" @a 2>&1 | ForEach-Object { "$_" }; if ($LASTEXITCODE) { $script:bad++ } } finally { Pop-Location }
}

$bad = 0; $app = $null; $lock = $null
try {
    [IO.File]::WriteAllText("$tmp\pw", $env:PGPASSWORD)
    & "$PgBin\initdb.exe" -D "$tmp\pg" -U demo -A scram-sha-256 --pwfile="$tmp\pw" -E UTF8 --locale=C | Out-Null
    # pg_ctl via Start-Process: postgres would keep a pipe open and hang the script. log_statement: no password may show up in the log
    $pc = Start-Process "$PgBin\pg_ctl.exe" -ArgumentList '-D', "`"$tmp\pg`"", '-o', "`"-p $port -c listen_addresses=127.0.0.1 -c log_statement=ddl`"", '-l', "`"$tmp\pg.log`"", '-w', 'start' -PassThru -WindowStyle Hidden
    $pc.WaitForExit(); if ($pc.ExitCode) { throw "PostgreSQL açılmadı, bak: $tmp\pg.log" }
    foreach ($d in 'demo', 'big') { & "$PgBin\createdb.exe" -h 127.0.0.1 -p $port -U demo $d }
    Invoke-Pg demo @('-f', "$here\demo.sql", '-f', "$here\tk.sql", '-f', "$here\nd.sql", '-f', "$here\evil.sql", '-f', "$here\metadata.sql")
    Invoke-Pg big @('-f', "$here\big.sql")
    Invoke-Pg demo @('-c', "create role okur login password 'okur-parolasi-1'", '-c', 'grant usage on schema public to okur', '-c', 'create table kilitli(id int primary key, d int default 5)', '-c', 'grant select on all tables in schema public to okur')

    switch ($Tek) {
        'ekran' { foreach ($d in 'demo', 'big') { $app = Start-App; Invoke-Node shot.mjs @($d); Stop-App $app; $app = $null }; Write-Host "Ekran görüntüleri: $tmp" }
        # kullanıcılar ve yetkiler: ilk kurulum, tablo tablo yetki, parola korumaları. Eski sürümün açık ayar dosyası da devralınır
        'yetki' {
            New-Item -ItemType Directory "$tmp\lad\pgdbmanager" | Out-Null
            [IO.File]::WriteAllText("$tmp\lad\pgdbmanager\ayar.json", "{`"conn`":{`"host`":`"127.0.0.1`",`"port`":$port,`"db`":`"demo`",`"user`":`"postgres`",`"ssl`":`"prefer`"}}")
            foreach ($a in '1', '2') { $app = Start-App; Invoke-Node yetki.mjs @($a); Stop-App $app; $app = $null }
        }
        # salt okur rol, kilitli tablo, yazdır, filtre
        'sec2' {
            $lock = Start-Process "$PgBin\psql.exe" -ArgumentList '-h', '127.0.0.1', '-p', $port, '-U', 'demo', '-d', 'demo', '-c', '"begin; lock table kilitli; select pg_sleep(90)"' -PassThru -WindowStyle Hidden
            Start-Sleep 2; $app = Start-App; Invoke-Node sec2.mjs
        }
        # veri aktarımı: her dosya türü ekrandan, sonuç psql ile okunur
        'imp' { $app = Start-App; Invoke-Node imp.mjs }
        # injection, XSS, gerçek silme ve geri alma
        'sec' { $app = Start-App; Invoke-Node sec.mjs }
    }
} finally {
    if ($app) { Stop-App $app }
    if ($lock) { Stop-Process $lock -Force -ErrorAction SilentlyContinue }
    if (Test-Path "$tmp\pg") { & "$PgBin\pg_ctl.exe" -D "$tmp\pg" -m fast stop | Out-Null }
    if (-not $Sakla -and -not $Ekran -and $Tek -ne 'ekran') { Start-Sleep 1; Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue }
}
if ($bad) { Write-Host "`nSONUÇ: $Tek hata verdi"; exit 1 }
Write-Host "`nSONUÇ: $Tek geçti"; exit 0
