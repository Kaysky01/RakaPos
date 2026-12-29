; Pengaturan bersama ketiga installer RAKA POS. Di-include oleh admin.iss, kasir.iss, penjualan.iss
; setelah mendefinisikan AppId, AppName, AppExe, AppDir, AppFolder dan OutputName.

#define AppVersion "1.0.0"
#define Publisher "RAKA POS"

[Setup]
AppId={#AppId}
AppName={#AppName}
AppVersion={#AppVersion}
AppPublisher={#Publisher}
DefaultDirName={autopf}\RAKA POS\{#AppFolder}
DefaultGroupName=RAKA POS
DisableProgramGroupPage=yes
OutputDir=output
OutputBaseFilename={#OutputName}
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
PrivilegesRequired=admin
; Flutter butuh Windows 10 ke atas: di Windows lama installer menolak dengan pesan jelas.
MinVersion=10.0
SetupIconFile=..\frontend\apps\{#AppDir}\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#AppExe}
CloseApplications=yes

[Tasks]
Name: "desktopicon"; Description: "Buat ikon di Desktop"; GroupDescription: "Ikon tambahan:"

[Files]
Source: "..\frontend\apps\{#AppDir}\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "dist\vcrt\*.dll"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{group}\{#AppName}"; Filename: "{app}\{#AppExe}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExe}"; Tasks: desktopicon
Name: "{group}\Uninstall {#AppName}"; Filename: "{uninstallexe}"
