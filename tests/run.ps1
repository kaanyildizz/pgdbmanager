# Güvenlik ve silme testleri. Geçici bir PostgreSQL kümesi kurar, işi bitince siler.
# Gerçek veritabanına dokunmaz. Kullanım (depo kökünden):
#   powershell -ExecutionPolicy Bypass -File tests\run.ps1            # testler
#   powershell -ExecutionPolicy Bypass -File tests\run.ps1 -Ekran     # ek olarak ekran görüntüleri
#   powershell -ExecutionPolicy Bypass -File tests\run.ps1 -Sakla     # geçici klasörü silme
param([switch]$Ekran, [switch]$Sakla, [string]$PgBin = $(if ($env:PGBIN) { $env:PGBIN } else { 'C:\Program Files\PostgreSQL\17\bin' }))
$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot; $root = Split-Path $here
$tmp = Join-Path $here '.calisma'
$port = 55432
$env:PGBIN = $PgBin; $env:PGCLIENTENCODING = 'UTF8'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
foreach ($t in 'initdb', 'pg_ctl', 'psql', 'createdb') { if (-not (Test-Path "$PgBin\$t.exe")) { throw "$PgBin\$t.exe yok. -PgBin ile PostgreSQL bin klasörünü ver." } }
if (Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue) { throw "$port portu dolu. Önceki test açık kalmış olabilir." }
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
    $env:LOCALAPPDATA = "$tmp\lad"; $env:WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS = '--remote-debugging-port=9333'
    $p = Start-Process "$root\target\debug\pgdbmanager.exe" -PassThru
    $up = $false
    for ($i = 0; $i -lt 120 -and -not $up; $i++) { try { $up = @(Invoke-RestMethod http://127.0.0.1:9333/json | Where-Object { $_.type -eq 'page' -and $_.url -like 'http://app.localhost*' }).Count -gt 0 } catch {}; if (-not $up) { Start-Sleep -Milliseconds 500 } }
    if (-not $up) { throw 'Uygulama açılmadı (DevTools 9333 cevap vermedi)' }
    Start-Sleep 2
    $n = @(Get-NetTCPConnection -State Listen -OwningProcess $p.Id -ErrorAction SilentlyContinue).Count
    Write-Host "Uygulamanın açtığı port sayısı: $n (0 olmalı)"
    if ($n) { $script:bad++ }
    return $p
}
function Stop-App($p) {
    Stop-Process $p -Force -ErrorAction SilentlyContinue
    # WebView2 lingers a moment; next start must not find the old one on port 9333
    for ($i = 0; $i -lt 40; $i++) { if (-not (Get-NetTCPConnection -LocalPort 9333 -State Listen -ErrorAction SilentlyContinue)) { break }; Start-Sleep -Milliseconds 250 }
}
function Invoke-Node([string]$f, [string[]]$a = @()) {
    Push-Location $tmp; try { & node "$here\$f" @a; if ($LASTEXITCODE) { $script:bad++ } } finally { Pop-Location }
}

$bad = 0; $app = $null
try {
    & "$PgBin\initdb.exe" -D "$tmp\pg" -U demo -A trust -E UTF8 --locale=C | Out-Null
    # pg_ctl via Start-Process: postgres would keep a pipe open and hang the script
    $pc = Start-Process "$PgBin\pg_ctl.exe" -ArgumentList '-D', "`"$tmp\pg`"", '-o', "`"-p $port -c listen_addresses=127.0.0.1`"", '-l', "`"$tmp\pg.log`"", '-w', 'start' -PassThru -WindowStyle Hidden
    $pc.WaitForExit(); if ($pc.ExitCode) { throw 'PostgreSQL açılmadı, bak: tests\.calisma\pg.log' }
    foreach ($d in 'demo', 'big') { & "$PgBin\createdb.exe" -h 127.0.0.1 -p $port -U demo $d }
    Invoke-Pg demo @('-f', "$here\demo.sql", '-f', "$here\tk.sql", '-f', "$here\nd.sql", '-f', "$here\evil.sql", '-f', "$here\metadata.sql")
    Invoke-Pg big @('-f', "$here\big.sql")
    Invoke-Pg demo @('-c', 'create role okur login', '-c', 'grant usage on schema public to okur', '-c', 'create table kilitli(id int primary key, d int default 5)', '-c', 'grant select on all tables in schema public to okur')

    Push-Location $root; try { cargo build; if ($LASTEXITCODE) { throw 'cargo build olmadı' } } finally { Pop-Location }

    if ($Ekran) {
        foreach ($d in 'demo', 'big') { $app = Start-App; Invoke-Node shot.mjs @($d); Stop-App $app; $app = $null }
        Write-Host "Ekran görüntüleri: $tmp"
    }
    # 1) salt okur rol, kilitli tablo, yazdır, filtre
    $lock = Start-Process "$PgBin\psql.exe" -ArgumentList '-h', '127.0.0.1', '-p', $port, '-U', 'demo', '-d', 'demo', '-c', '"begin; lock table kilitli; select pg_sleep(90)"' -PassThru -WindowStyle Hidden
    Start-Sleep 2
    $app = Start-App; Invoke-Node sec2.mjs; Stop-App $app; $app = $null
    Stop-Process $lock -Force -ErrorAction SilentlyContinue
    # 2) veri aktarımı: her dosya türü ekrandan, sonuç psql ile okunur
    $app = Start-App; Invoke-Node imp.mjs; Stop-App $app; $app = $null
    # 3) injection, XSS, gerçek silme ve geri alma
    $app = Start-App; Invoke-Node sec.mjs; Stop-App $app; $app = $null
} finally {
    if ($app) { Stop-App $app }
    if (Test-Path "$tmp\pg") { & "$PgBin\pg_ctl.exe" -D "$tmp\pg" -m fast stop | Out-Null }
    if (-not $Sakla -and -not $Ekran) { Start-Sleep 1; Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue }
}
if ($bad) { Write-Host "`nSONUÇ: $bad test dosyası hata verdi" -ForegroundColor Red; exit 1 }
Write-Host "`nSONUÇ: hepsi geçti" -ForegroundColor Green
