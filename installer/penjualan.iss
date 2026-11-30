; Installer Penjualan: komputer penjualan (Komputer 1..N) + layar pelanggan di monitor kedua.
; Login dengan akun peran Penjualan (atau Admin). Alamat server diisi di layar login ("Server: ... Ubah").

#define AppId "{{33368235-A2FA-4073-AABE-BFE72E61FB72}"
#define AppName "RAKA POS Penjualan"
#define AppExe "penjualan.exe"
#define AppDir "penjualan"
#define AppFolder "Penjualan"
#define OutputName "RakaPOS-Penjualan-Setup"

#include "common.iss"

[Run]
Filename: "{app}\{#AppExe}"; Description: "Jalankan {#AppName}"; Flags: nowait postinstall skipifsilent
