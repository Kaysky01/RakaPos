; Installer Kasir: komputer kasir yang menerima nota dari komputer penjualan.
; Login dengan akun yang punya panel Kasir. Alamat server diisi di layar login ("Server: ... Ubah").
;
; Tipe "Kasir + Server lokal" sekaligus memasang server cadangan offline (butuh MySQL yang sudah terpasang):
;   - .env berisi MODE=lokal, alamat server online, dan kunci server lokal (dibuat di Menu Admin > Server Lokal),
;   - server menyalin data toko ini dari server online setiap 2 menit, ke database raka_pos di komputer ini,
;   - jalan otomatis saat komputer menyala; port 8080 dibuka untuk jaringan toko.

#define AppId "{{4306BEAE-C1BF-428E-ABCF-4FB0C6B2401F}"
#define AppName "RAKA POS Kasir"
#define AppExe "kasir.exe"
#define AppDir "kasir"
#define AppFolder "Kasir"
#define OutputName "RakaPOS-Kasir-Setup"
#define Task "RAKA POS Server Lokal"
#define Port "8080"

#include "common.iss"

[Types]
Name: "kasir"; Description: "Kasir saja"
Name: "lokal"; Description: "Kasir + Server lokal (cadangan saat internet mati, MySQL sudah terpasang)"

[Components]
Name: "app"; Description: "Aplikasi Kasir"; Types: kasir lokal; Flags: fixed
Name: "server"; Description: "Server lokal RAKA POS (satu komputer per toko)"; Types: lokal

[Files]
Source: "dist\server\raka-server.exe"; DestDir: "{app}\server"; Components: server; Flags: ignoreversion
Source: "..\backend\db\migrations\*.sql"; DestDir: "{app}\server\db\migrations"; Components: server; Flags: ignoreversion
Source: "dist\server\raka-migrate.exe"; DestDir: "{app}\server"; Components: server; Flags: ignoreversion; AfterInstall: TulisEnv

[Run]
; .env berisi password MySQL dan kunci server lokal: hanya SYSTEM dan Administrators yang boleh membaca.
Filename: "icacls.exe"; Parameters: """{app}\server\.env"" /inheritance:r /grant:r *S-1-5-18:F *S-1-5-32-544:F"; Flags: runhidden waituntilterminated; Components: server
Filename: "{app}\server\raka-migrate.exe"; WorkingDir: "{app}\server"; StatusMsg: "Menyiapkan database lokal..."; Flags: runhidden waituntilterminated; Components: server
Filename: "schtasks.exe"; Parameters: "/Create /F /TN ""{#Task}"" /SC ONSTART /RU SYSTEM /RL HIGHEST /TR ""\""{app}\server\raka-server.exe\"""""; Flags: runhidden waituntilterminated; Components: server
Filename: "netsh.exe"; Parameters: "advfirewall firewall delete rule name=""{#Task}"""; Flags: runhidden waituntilterminated; Components: server
Filename: "netsh.exe"; Parameters: "advfirewall firewall add rule name=""{#Task}"" dir=in action=allow protocol=TCP localport={#Port} profile=private,domain"; Flags: runhidden waituntilterminated; Components: server
Filename: "schtasks.exe"; Parameters: "/Run /TN ""{#Task}"""; StatusMsg: "Menjalankan server lokal..."; Flags: runhidden waituntilterminated; Components: server
Filename: "{app}\{#AppExe}"; Description: "Jalankan {#AppName}"; Flags: nowait postinstall skipifsilent

[UninstallRun]
Filename: "schtasks.exe"; Parameters: "/End /TN ""{#Task}"""; Flags: runhidden; RunOnceId: "StopServer"
Filename: "schtasks.exe"; Parameters: "/Delete /F /TN ""{#Task}"""; Flags: runhidden; RunOnceId: "HapusTask"
Filename: "taskkill.exe"; Parameters: "/F /IM raka-server.exe"; Flags: runhidden; RunOnceId: "KillServer"
Filename: "netsh.exe"; Parameters: "advfirewall firewall delete rule name=""{#Task}"""; Flags: runhidden; RunOnceId: "HapusFirewall"

[Code]
var
  DbPage: TInputQueryWizardPage;
  SinkronPage: TInputQueryWizardPage;

procedure InitializeWizard;
begin
  DbPage := CreateInputQueryPage(wpSelectComponents,
    'Koneksi MySQL', 'Server lokal menyimpan salinan data toko di MySQL komputer ini',
    'Isi akun MySQL yang sudah terpasang (mis. Laragon: user root, password kosong). Database raka_pos dibuat otomatis.');
  DbPage.Add('Alamat MySQL (host:port):', False);
  DbPage.Add('User MySQL:', False);
  DbPage.Add('Password MySQL:', True);
  DbPage.Values[0] := '127.0.0.1:3306';
  DbPage.Values[1] := 'root';
  DbPage.Values[2] := '';

  SinkronPage := CreateInputQueryPage(DbPage.ID,
    'Server online', 'Server lokal menyalin data toko ini dari server online',
    'Kunci server lokal dibuat di aplikasi Admin: Pengaturan Umum > Server Lokal > Buat Kunci (saat membuka toko ini).');
  SinkronPage.Add('Alamat server online:', False);
  SinkronPage.Add('Kunci server lokal (RKS-...):', False);
  SinkronPage.Values[0] := 'https://rakapos.my.id';
  SinkronPage.Values[1] := '';
end;

function EnvFile: String;
begin
  Result := ExpandConstant('{app}\server\.env');
end;

// Halaman MySQL & server online hanya saat memasang server lokal pertama kali (upgrade memakai .env lama).
function ShouldSkipPage(PageID: Integer): Boolean;
begin
  Result := ((PageID = DbPage.ID) or (PageID = SinkronPage.ID)) and
            ((not WizardIsComponentSelected('server')) or FileExists(EnvFile));
end;

function NextButtonClick(CurPageID: Integer): Boolean;
begin
  Result := True;
  if (CurPageID = DbPage.ID) and ((Trim(DbPage.Values[0]) = '') or (Trim(DbPage.Values[1]) = '')) then
  begin
    MsgBox('Alamat dan user MySQL wajib diisi.', mbError, MB_OK);
    Result := False;
  end;
  if (CurPageID = SinkronPage.ID) and ((Trim(SinkronPage.Values[0]) = '') or (Pos('RKS-', Trim(SinkronPage.Values[1])) <> 1)) then
  begin
    MsgBox('Isi alamat server online dan kunci server lokal (diawali RKS-).', mbError, MB_OK);
    Result := False;
  end;
end;

// Server lama harus berhenti dulu supaya exe-nya bisa ditimpa saat upgrade.
function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  Kode: Integer;
begin
  Exec('schtasks.exe', '/End /TN "{#Task}"', '', SW_HIDE, ewWaitUntilTerminated, Kode);
  Exec('taskkill.exe', '/F /IM raka-server.exe', '', SW_HIDE, ewWaitUntilTerminated, Kode);
  Result := '';
end;

procedure TulisEnv;
var
  Isi: String;
begin
  if FileExists(EnvFile) then
    Exit;
  Isi := 'PORT={#Port}' + #13#10 +
         'ENV=production' + #13#10 +
         'MODE=lokal' + #13#10 +
         'SINKRON_URL=' + Trim(SinkronPage.Values[0]) + #13#10 +
         'SINKRON_KUNCI=' + Trim(SinkronPage.Values[1]) + #13#10 +
         'DATABASE_URL=' + Trim(DbPage.Values[1]) + ':' + DbPage.Values[2] + '@tcp(' + Trim(DbPage.Values[0]) +
         ')/raka_pos?parseTime=true&charset=utf8mb4' + #13#10;
  if not SaveStringToFile(EnvFile, Isi, False) then
    MsgBox('Gagal menulis ' + EnvFile, mbError, MB_OK);
end;
