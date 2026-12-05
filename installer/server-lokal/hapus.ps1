# Lepas Server Lokal RAKA POS dari komputer ini (lewat hapus.bat). Data MySQL tidak dihapus.
$task = 'RAKA POS Server Lokal'
$layananDb = 'RakaPOSMySQL'
$tujuan = 'C:\RakaPOS\ServerLokal'

schtasks /End /TN $task 2>$null | Out-Null
Unregister-ScheduledTask -TaskName $task -Confirm:$false -ErrorAction SilentlyContinue
Get-Process raka-server -ErrorAction SilentlyContinue | Stop-Process -Force
if (Get-Service $layananDb -ErrorAction SilentlyContinue) {
    Stop-Service $layananDb -Force -ErrorAction SilentlyContinue
    & "$tujuan\mysql\bin\mysqld.exe" --remove $layananDb | Out-Null
}
netsh advfirewall firewall delete rule name=$task 2>$null | Out-Null
Write-Host 'Server lokal dilepas. Data (folder data) tidak dihapus.'
Write-Host 'Jangan lupa cabut kuncinya di aplikasi Admin: Pengaturan Umum > Server Lokal > Cabut.'
Read-Host 'Tekan Enter untuk menutup'
