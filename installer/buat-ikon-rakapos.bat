@echo off
rem Untuk PC yang Explorer-nya tidak mau membuka RAKA POS (diklik diam saja, lewat cmd bisa).
rem Membuat ikon Desktop "Buka RAKA POS ..." yang membuka aplikasi lewat cmd, mengetesnya, dan mencatat
rem setelan Explorer (hanya dibaca) ke hasil-ikon.txt.
setlocal
if not defined RAKA_DIR set "RAKA_DIR=%ProgramFiles%\RAKA POS"
set "HASIL=%~dp0hasil-ikon.txt"
title Ikon RAKA POS
echo.
echo  Membuat ikon di Desktop, tunggu sekitar 30 detik...
echo.
powershell -NoProfile -Command "$q=[string][char]34; $desk=[Environment]::GetFolderPath('Desktop'); $w=New-Object -ComObject WScript.Shell; $ada=$false; foreach($a in @(@('Admin','menu_kasir'),@('Kasir','kasir'),@('Penjualan','penjualan'))){ $x=Join-Path $env:RAKA_DIR ($a[0]+'\'+$a[1]+'.exe'); if(-not (Test-Path -LiteralPath $x)){ continue }; $ada=$true; $lnk=Join-Path $desk ('Buka RAKA POS '+$a[0]+'.lnk'); $s=$w.CreateShortcut($lnk); $s.TargetPath=Join-Path $env:SystemRoot 'System32\cmd.exe'; $s.Arguments='/c start '+$q+$q+' '+$q+$x+$q; $s.WorkingDirectory=Split-Path $x; $s.IconLocation=$x+',0'; $s.WindowStyle=7; $s.Save(); '== '+$a[0]; foreach($t in @(@('langsung lewat Explorer',$x),@('ikon baru lewat Explorer',$lnk))){ $lama=@(Get-Process $a[1] -ErrorAction SilentlyContinue | ForEach-Object { $_.Id }); Start-Process explorer.exe -ArgumentList ($q+$t[1]+$q); Start-Sleep 8; $p=@(Get-Process $a[1] -ErrorAction SilentlyContinue | Where-Object { $lama -notcontains $_.Id }); $t[0]+': '+$(if($p.Count){'TERBUKA jendela='+$p[0].MainWindowHandle}else{'TIDAK terbuka'}); if($t[1] -eq $x){ $p | ForEach-Object { Stop-Process -Id $_.Id } } } }; if(-not $ada){ 'Aplikasi belum terpasang di '+$env:RAKA_DIR }" > "%HASIL%" 2>&1
powershell -NoProfile -Command "''; '== Setelan Explorer'; foreach($k in 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Policies\Explorer','HKLM:\Software\Microsoft\Windows\CurrentVersion\Policies\Explorer','HKCU:\Software\Classes\.exe','HKCU:\Software\Classes\exefile\shell\open\command','HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\FileExts\.exe\UserChoice','HKLM:\Software\Policies\Microsoft\Windows\System','HKLM:\Software\Microsoft\Windows\CurrentVersion\Explorer\ShellExecuteHooks','HKLM:\Software\Microsoft\Windows NT\CurrentVersion\Image File Execution Options\menu_kasir.exe'){ if(Test-Path $k){ $k; (Get-ItemProperty $k).PSObject.Properties | Where-Object { $_.Name -notlike 'PS*' } | ForEach-Object { '   '+$_.Name+' = '+$_.Value } } }; 'exefile: '+(cmd /c ftype exefile); 'SmartScreen: '+(Get-ItemProperty 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Explorer' -ErrorAction SilentlyContinue).SmartScreenEnabled; 'Explorer mulai: '+((Get-Process explorer -ErrorAction SilentlyContinue | ForEach-Object { $_.StartTime }) -join ', '); '== selesai'" >> "%HASIL%" 2>&1
type "%HASIL%"
echo.
echo  Selesai. Buka aplikasi dari ikon "Buka RAKA POS ..." di Desktop.
pause
