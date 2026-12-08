# Pasang / perbarui Server Lokal RAKA POS (cadangan saat internet mati) - sekali klik lewat pasang.bat.
# Yang dikerjakan:
#   1. salin server + MySQL bawaan ke C:\RakaPOS\ServerLokal (tanpa spasi: aman untuk layanan Windows),
#   2. siapkan MySQL sendiri (port 3307, hanya bisa diakses komputer ini, password acak) sebagai layanan Windows,
#   3. tulis .env (kunci server lokal ditanyakan sekali), siapkan database,
#   4. daftarkan server agar hidup otomatis saat komputer menyala dan dinyalakan ulang kalau sempat mati,
#   5. buka port 8080 untuk komputer lain di jaringan toko.
# Jalankan ulang file versi baru untuk memperbarui: data & pengaturan lama tetap.

$ErrorActionPreference = 'Stop'
$sumber = $PSScriptRoot
$tujuan = 'C:\RakaPOS\ServerLokal'
$task = 'RAKA POS Server Lokal'
$layananDb = 'RakaPOSMySQL'
$portDb = 3307
$portServer = 8080

function Judul([string]$t) { Write-Host ''; Write-Host "== $t" -ForegroundColor Cyan }
function Gagal([string]$t) { Write-Host ''; Write-Host "GAGAL: $t" -ForegroundColor Red; Read-Host 'Tekan Enter untuk menutup'; exit 1 }
# PowerShell 5.1 menganggap tulisan stderr program luar (walau 2>$null) sebagai error fatal saat ErrorAction=Stop.
function Diam([scriptblock]$b) {
    $lama = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try { & $b 2>$null | Out-Null } finally { $ErrorActionPreference = $lama }
}

try {
    Write-Host 'RAKA POS - Server Lokal (cadangan saat internet mati)' -ForegroundColor Green
    $env_ = Join-Path $tujuan '.env'
    $pertama = -not (Test-Path $env_)

    # 1. Kunci server lokal (hanya saat pertama kali).
    if ($pertama) {
        Write-Host ''
        Write-Host 'Kunci dibuat di aplikasi Admin (internet nyala, buka toko ini):'
        Write-Host '  Pengaturan Umum > Server Lokal > Buat Kunci'
        do {
            $kunci = (Read-Host 'Tempel kunci server lokal (RKS-...)').Trim()
        } until ($kunci -like 'RKS-*')
        $online = (Read-Host 'Alamat server online [Enter = https://rakapos.my.id]').Trim()
        if (-not $online) { $online = 'https://rakapos.my.id' }
    } else {
        # Pasang ulang: kunci lama dipakai lagi, kecuali sudah dicabut di Admin dan diganti kunci baru.
        Write-Host ''
        Write-Host 'Kunci lama dicabut? Buat kunci baru di Admin: Pengaturan Umum > Server Lokal > Buat Kunci'
        do {
            $kunciBaru = (Read-Host 'Kunci baru (RKS-...) [Enter = tetap pakai kunci lama]').Trim()
        } until (-not $kunciBaru -or $kunciBaru -like 'RKS-*')
    }

    Judul 'Menghentikan server lama (kalau ada)'
    if (Get-ScheduledTask -TaskName $task -ErrorAction SilentlyContinue) { Stop-ScheduledTask -TaskName $task }
    Get-Process raka-server -ErrorAction SilentlyContinue | Stop-Process -Force
    Start-Sleep -Seconds 1

    Judul "Menyalin file ke $tujuan"
    New-Item -ItemType Directory -Force $tujuan, "$tujuan\db\migrations", "$tujuan\log" | Out-Null
    Copy-Item "$sumber\raka-server.exe", "$sumber\raka-migrate.exe", "$sumber\hapus.bat", "$sumber\hapus.ps1", "$sumber\BACA-DULU.txt" $tujuan -Force
    Copy-Item "$sumber\db\migrations\*.sql" "$tujuan\db\migrations" -Force
    $mysql = Join-Path $tujuan 'mysql'
    $layananAda = [bool](Get-Service $layananDb -ErrorAction SilentlyContinue)
    if ($layananAda) { Stop-Service $layananDb -Force }
    Copy-Item "$sumber\mysql" $tujuan -Recurse -Force

    # 2. MySQL bawaan.
    Judul "Menyiapkan MySQL (port $portDb, hanya untuk komputer ini)"
    $data = Join-Path $tujuan 'data'
    $ini = Join-Path $tujuan 'my.ini'
    $garis = { param($p) $p -replace '\\', '/' }
    @"
[mysqld]
basedir=$(& $garis $mysql)
datadir=$(& $garis $data)
port=$portDb
bind-address=127.0.0.1
mysqlx=OFF
character-set-server=utf8mb4
collation-server=utf8mb4_unicode_ci
innodb_buffer_pool_size=128M
max_connections=60
log-error=$(& $garis "$tujuan\log\mysql.log")
"@ | Set-Content -Encoding ASCII $ini
    if (-not (Test-Path $data)) {
        & "$mysql\bin\mysqld.exe" "--defaults-file=$ini" --initialize-insecure
        if ($LASTEXITCODE) { Gagal "MySQL tidak bisa disiapkan (lihat $tujuan\log\mysql.log)" }
    }
    if (-not $layananAda) {
        & "$mysql\bin\mysqld.exe" --install $layananDb "--defaults-file=$ini"
        if ($LASTEXITCODE) { Gagal 'Layanan MySQL tidak bisa didaftarkan' }
    }
    Set-Service $layananDb -StartupType Automatic
    Start-Service $layananDb
    $siap = $false
    foreach ($i in 1..30) {
        Diam { & "$mysql\bin\mysqladmin.exe" "--host=127.0.0.1" "-P$portDb" -uroot ping }
        if ($LASTEXITCODE -eq 0) { $siap = $true; break }
        # Setelah password diatur, ping tanpa password ditolak tapi tetap tanda MySQL sudah jalan.
        $tcp = Test-NetConnection 127.0.0.1 -Port $portDb -WarningAction SilentlyContinue
        if ($tcp.TcpTestSucceeded) { $siap = $true; break }
        Start-Sleep -Seconds 1
    }
    if (-not $siap) { Gagal "MySQL tidak menyala (lihat $tujuan\log\mysql.log)" }

    # 3. Password acak + .env (hanya saat pertama kali; pemasangan ulang memakai .env lama).
    if ($pertama) {
        Judul 'Mengamankan MySQL & menulis pengaturan'
        $acak = New-Object byte[] 16
        [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($acak)
        $sandi = ($acak | ForEach-Object { $_.ToString('x2') }) -join ''
        & "$mysql\bin\mysql.exe" "--host=127.0.0.1" "-P$portDb" -uroot -e "ALTER USER 'root'@'localhost' IDENTIFIED BY '$sandi'; CREATE DATABASE IF NOT EXISTS raka_pos CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;"
        if ($LASTEXITCODE) { Gagal 'Password MySQL tidak bisa diatur' }
        @"
PORT=$portServer
ENV=production
MODE=lokal
SINKRON_URL=$online
SINKRON_KUNCI=$kunci
DATABASE_URL=root:$sandi@tcp(127.0.0.1:$portDb)/raka_pos?parseTime=true&charset=utf8mb4
"@ | Set-Content -Encoding ASCII $env_
    }
    if ($kunciBaru) {
        $isi = @(Get-Content $env_ | Where-Object { $_ -notlike 'SINKRON_KUNCI=*' }) + "SINKRON_KUNCI=$kunciBaru"
        $isi | Set-Content -Encoding ASCII $env_
        Write-Host 'Kunci server lokal diganti.'
    }
    # .env berisi password MySQL & kunci server lokal: hanya SYSTEM dan Administrators.
    icacls $env_ /inheritance:r /grant:r '*S-1-5-18:F' '*S-1-5-32-544:F' | Out-Null

    Judul 'Menyiapkan database'
    Push-Location $tujuan
    try { & "$tujuan\raka-migrate.exe" } finally { Pop-Location }
    if ($LASTEXITCODE) { Gagal 'Database tidak bisa disiapkan' }

    # 4. Server hidup otomatis saat komputer menyala; dinyalakan ulang tiap 1 menit kalau sempat mati.
    Judul 'Mendaftarkan server agar hidup otomatis'
    $aksi = New-ScheduledTaskAction -Execute "$tujuan\raka-server.exe" -WorkingDirectory $tujuan
    $pemicu = New-ScheduledTaskTrigger -AtStartup
    $atur = New-ScheduledTaskSettingsSet -RestartCount 999 -RestartInterval (New-TimeSpan -Minutes 1) `
        -ExecutionTimeLimit (New-TimeSpan -Seconds 0) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable
    $prinsipal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
    Register-ScheduledTask -TaskName $task -Action $aksi -Trigger $pemicu -Settings $atur -Principal $prinsipal -Force | Out-Null

    # 5. Port untuk komputer kasir/penjualan lain di jaringan toko.
    Judul "Membuka port $portServer untuk jaringan toko"
    Diam { netsh advfirewall firewall delete rule name=$task }
    netsh advfirewall firewall add rule name=$task dir=in action=allow protocol=TCP localport=$portServer profile=private,domain | Out-Null

    Judul 'Menjalankan server lokal'
    Start-ScheduledTask -TaskName $task
    $status = $null
    foreach ($i in 1..60) {
        try {
            $status = (Invoke-RestMethod "http://127.0.0.1:$portServer/api/v1/lokal/status" -TimeoutSec 3).data
            if ($status.terakhir_ok -or $status.error) { break }
        } catch {}
        Start-Sleep -Seconds 2
    }
    Write-Host ''
    if ($status -and $status.terakhir_ok) {
        Write-Host "SELESAI. Server lokal jalan untuk toko: $($status.toko_nama)" -ForegroundColor Green
        Write-Host "Data terakhir disalin: $($status.terakhir_ok)"
    } elseif ($status) {
        Write-Host 'Server lokal jalan, tapi belum bisa menyalin data:' -ForegroundColor Yellow
        Write-Host "  $($status.error)"
        Write-Host '  Cek internet, alamat server online, dan kunci (di Admin > Server Lokal).'
    } else {
        Write-Host "Server lokal belum menjawab. Cek $tujuan\log dan coba jalankan pasang.bat lagi." -ForegroundColor Yellow
    }
    $ip = (Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
        Where-Object { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254.*' } | Select-Object -First 1).IPAddress
    Write-Host ''
    Write-Host 'Langkah terakhir di SETIAP komputer toko: layar login > Cadangan offline > Atur, isi:'
    Write-Host "  komputer ini      : 127.0.0.1:$portServer"
    if ($ip) { Write-Host "  komputer lain LAN : ${ip}:$portServer" }
    Write-Host 'lalu login sekali saat internet nyala.'
    Read-Host 'Tekan Enter untuk menutup'
} catch {
    Gagal $_.Exception.Message
}
