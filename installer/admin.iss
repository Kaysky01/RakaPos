; Installer Admin: menu utama (katalog, transaksi, order, laporan, akun).
; Tipe "Komputer utama" sekaligus memasang Server RAKA POS (butuh MySQL yang sudah terpasang di komputer ini):
;   - membuat .env server dari isian koneksi MySQL (JWT_SECRET dibuat acak oleh server saat pertama jalan),
;   - menjalankan migrasi database (database raka_pos dibuat otomatis),
;   - mendaftarkan server sebagai tugas terjadwal yang jalan saat komputer menyala, walau aplikasi tidak dibuka,
;   - membuka port 8080 di firewall untuk jaringan toko (LAN) supaya komputer kasir/penjualan bisa terhubung.
; Login pertama: admin / admin123 -> segera ganti di Setting Daftar Akun.

#define AppId "{{24FDC68E-5DD2-4C40-A6A7-48DB1DF7AF87}"
#define AppName "RAKA POS Admin"
#define AppExe "menu_kasir.exe"
#define AppDir "menu_kasir"
#define AppFolder "Admin"
#define OutputName "RakaPOS-Admin-Setup"
#define Task "RAKA POS Server"
#define Port "8080"

#include "common.iss"

[Types]
; Pilihan pertama = bawaan. Server toko ada di VPS, jadi bawaannya aplikasi saja.
Name: "klien"; Description: "Admin saja (server online)"
Name: "utama"; Description: "Komputer utama: Admin + Server (MySQL sudah terpasang)"

[Components]
Name: "app"; Description: "Aplikasi Admin"; Types: utama klien; Flags: fixed
Name: "server"; Description: "Server RAKA POS (pasang di SATU komputer saja)"; Types: utama

[Files]
Source: "dist\server\raka-server.exe"; DestDir: "{app}\server"; Components: server; Flags: ignoreversion
Source: "..\backend\db\migrations\*.sql"; DestDir: "{app}\server\db\migrations"; Components: server; Flags: ignoreversion
Source: "dist\server\raka-migrate.exe"; DestDir: "{app}\server"; Components: server; Flags: ignoreversion; AfterInstall: TulisEnv

[Run]
; .env berisi password MySQL: hanya SYSTEM dan Administrators yang boleh membaca.
Filename: "icacls.exe"; Parameters: """{app}\server\.env"" /inheritance:r /grant:r *S-1-5-18:F *S-1-5-32-544:F"; Flags: runhidden waituntilterminated; Components: server
Filename: "{app}\server\raka-migrate.exe"; WorkingDir: "{app}\server"; StatusMsg: "Menyiapkan database..."; Flags: runhidden waituntilterminated; Components: server
Filename: "schtasks.exe"; Parameters: "/Create /F /TN ""{#Task}"" /SC ONSTART /RU SYSTEM /RL HIGHEST /TR ""\""{app}\server\raka-server.exe\"""""; Flags: runhidden waituntilterminated; Components: server
Filename: "netsh.exe"; Parameters: "advfirewall firewall delete rule name=""{#Task}"""; Flags: runhidden waituntilterminated; Components: server
Filename: "netsh.exe"; Parameters: "advfirewall firewall add rule name=""{#Task}"" dir=in action=allow protocol=TCP localport={#Port} profile=private,domain"; Flags: runhidden waituntilterminated; Components: server
Filename: "schtasks.exe"; Parameters: "/Run /TN ""{#Task}"""; StatusMsg: "Menjalankan server..."; Flags: runhidden waituntilterminated; Components: server
Filename: "{app}\{#AppExe}"; Description: "Jalankan {#AppName}"; Flags: nowait postinstall skipifsilent

[UninstallRun]
Filename: "schtasks.exe"; Parameters: "/End /TN ""{#Task}"""; Flags: runhidden; RunOnceId: "StopServer"
Filename: "schtasks.exe"; Parameters: "/Delete /F /TN ""{#Task}"""; Flags: runhidden; RunOnceId: "HapusTask"
Filename: "taskkill.exe"; Parameters: "/F /IM raka-server.exe"; Flags: runhidden; RunOnceId: "KillServer"
Filename: "netsh.exe"; Parameters: "advfirewall firewall delete rule name=""{#Task}"""; Flags: runhidden; RunOnceId: "HapusFirewall"

[Code]
var
  DbPage: TInputQueryWizardPage;

procedure InitializeWizard;
begin
  DbPage := CreateInputQueryPage(wpSelectComponents,
    'Koneksi MySQL', 'Server RAKA POS menyimpan data di MySQL komputer ini',
    'Isi akun MySQL yang sudah terpasang (mis. Laragon: user root, password kosong). Database raka_pos dibuat otomatis.');
  DbPage.Add('Alamat MySQL (host:port):', False);
  DbPage.Add('User MySQL:', False);
  DbPage.Add('Password MySQL:', True);
  DbPage.Values[0] := '127.0.0.1:3306';
  DbPage.Values[1] := 'root';
  DbPage.Values[2] := '';
end;

function EnvFile: String;
begin
  Result := ExpandConstant('{app}\server\.env');
end;

// Halaman MySQL hanya untuk komputer utama yang belum punya konfigurasi (upgrade memakai .env lama).
function ShouldSkipPage(PageID: Integer): Boolean;
begin
  Result := (PageID = DbPage.ID) and ((not WizardIsComponentSelected('server')) or FileExists(EnvFile));
end;

function NextButtonClick(CurPageID: Integer): Boolean;
begin
  Result := True;
  if (CurPageID = DbPage.ID) and ((Trim(DbPage.Values[0]) = '') or (Trim(DbPage.Values[1]) = '')) then
  begin
    MsgBox('Alamat dan user MySQL wajib diisi.', mbError, MB_OK);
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
         'DATABASE_URL=' + Trim(DbPage.Values[1]) + ':' + DbPage.Values[2] + '@tcp(' + Trim(DbPage.Values[0]) +
         ')/raka_pos?parseTime=true&charset=utf8mb4' + #13#10;
  if not SaveStringToFile(EnvFile, Isi, False) then
    MsgBox('Gagal menulis ' + EnvFile, mbError, MB_OK);
end;
