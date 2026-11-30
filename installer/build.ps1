# Membangun ketiga installer RAKA POS: Admin (+ server), Kasir, Penjualan.
# Pemakaian (dari folder mana saja):  powershell -ExecutionPolicy Bypass -File installer\build.ps1
# Butuh: Go, Flutter, dan Inno Setup 6 (https://jrsoftware.org/isdl.php) untuk membuat setup.exe.

param(
    # Hanya build aplikasi & server tanpa membuat setup.exe
    [switch]$TanpaInstaller
)

$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$dist = Join-Path $PSScriptRoot 'dist'

function Jalankan([string]$dir, [scriptblock]$aksi) {
    Push-Location $dir
    try {
        & $aksi
        if ($LASTEXITCODE) { throw "Gagal di $dir (exit $LASTEXITCODE)" }
    } finally {
        Pop-Location
    }
}

Write-Host '== Server (Go)' -ForegroundColor Cyan
New-Item -ItemType Directory -Force "$dist\server" | Out-Null
Jalankan "$root\backend" {
    $env:CGO_ENABLED = '0'
    go build -trimpath -ldflags '-s -w' -o "$dist\server\raka-server.exe" ./cmd/server
    go build -trimpath -ldflags '-s -w' -o "$dist\server\raka-migrate.exe" ./cmd/migrate
}

foreach ($app in 'menu_kasir', 'kasir', 'penjualan') {
    Write-Host "== Aplikasi $app (Flutter release)" -ForegroundColor Cyan
    Jalankan "$root\frontend\apps\$app" { flutter build windows --release }
}

# Runtime Visual C++ disertakan di samping exe supaya aplikasi jalan di komputer kasir yang belum punya VC++ Redistributable.
Write-Host '== Runtime VC++' -ForegroundColor Cyan
New-Item -ItemType Directory -Force "$dist\vcrt" | Out-Null
foreach ($dll in 'msvcp140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll') {
    Copy-Item "$env:SystemRoot\System32\$dll" "$dist\vcrt\" -Force
}

if ($TanpaInstaller) { return }

$iscc = @(
    "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe",
    "$env:ProgramFiles\Inno Setup 6\ISCC.exe",
    "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe"
) | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $iscc) {
    throw 'Inno Setup 6 tidak ditemukan. Pasang dari https://jrsoftware.org/isdl.php lalu jalankan ulang.'
}

foreach ($iss in 'admin', 'kasir', 'penjualan') {
    Write-Host "== Installer $iss" -ForegroundColor Cyan
    & $iscc /Q "$PSScriptRoot\$iss.iss"
    if ($LASTEXITCODE) { throw "ISCC gagal untuk $iss.iss" }
}
Write-Host "Selesai. Installer ada di $PSScriptRoot\output" -ForegroundColor Green
