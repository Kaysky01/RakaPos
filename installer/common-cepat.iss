; Bagian bersama installer sekali klik (admin-cepat.iss, kasir-cepat.iss, penjualan-cepat.iss): tanpa izin Administrator (tidak ada UAC), tanpa halaman, aplikasi langsung terbuka.
; Terpasang untuk pengguna Windows yang sedang login saja. Ikon Desktop membuka aplikasi lewat cmd, karena ada PC
; yang Explorer-nya tidak mau membuka exe aplikasi secara langsung (lewat cmd bisa).
; Sengaja tanpa MinVersion: di mode kompatibilitas Windows 8 installer biasa menolak PC Windows 10.

[Setup]
AppId={#AppId}
AppName={#AppName}
AppVersion=1.0.0
AppPublisher=RAKA POS
PrivilegesRequired=lowest
DefaultDirName={localappdata}\Programs\RAKA POS\{#AppFolder}
DisableDirPage=yes
DisableProgramGroupPage=yes
DisableReadyPage=yes
DisableFinishedPage=yes
OutputDir=output
OutputBaseFilename=RakaPOS-{#AppFolder}-Cepat
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
CloseApplications=force
SetupIconFile=..\frontend\apps\{#AppDir}\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#AppExe}

[Files]
Source: "..\frontend\apps\{#AppDir}\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "dist\vcrt\*.dll"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{userdesktop}\{#Ikon}"; Filename: "{cmd}"; Parameters: "/c start """" ""{app}\{#AppExe}"""; WorkingDir: "{app}"; IconFilename: "{app}\{#AppExe}"; Flags: runminimized
Name: "{userprograms}\{#Ikon}"; Filename: "{cmd}"; Parameters: "/c start """" ""{app}\{#AppExe}"""; WorkingDir: "{app}"; IconFilename: "{app}\{#AppExe}"; Flags: runminimized

[Run]
Filename: "{app}\{#AppExe}"; WorkingDir: "{app}"; Flags: nowait
