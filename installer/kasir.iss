; Installer Kasir: komputer kasir yang menerima nota dari komputer penjualan.
; Login dengan akun peran Kasir (atau Admin). Alamat server diisi di layar login ("Server: ... Ubah").

#define AppId "{{4306BEAE-C1BF-428E-ABCF-4FB0C6B2401F}"
#define AppName "RAKA POS Kasir"
#define AppExe "kasir.exe"
#define AppDir "kasir"
#define AppFolder "Kasir"
#define OutputName "RakaPOS-Kasir-Setup"

#include "common.iss"

[Run]
Filename: "{app}\{#AppExe}"; Description: "Jalankan {#AppName}"; Flags: nowait postinstall skipifsilent
