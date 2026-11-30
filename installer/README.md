# Installer RAKA POS

Tiga installer, satu per jenis komputer. Setiap aplikasi hanya bisa dibuka akun dengan peran yang sesuai
(dicek di server, bukan hanya di aplikasi). Admin boleh membuka ketiganya.

| Installer | Untuk | Peran yang boleh login |
|---|---|---|
| `RakaPOS-Admin-Setup.exe` | Komputer owner/admin: katalog, transaksi, order, nota sales, akun | admin |
| `RakaPOS-Kasir-Setup.exe` | Komputer kasir: terima nota, bayar, batal, pengeluaran | kasir, admin |
| `RakaPOS-Penjualan-Setup.exe` | Komputer penjualan + layar pelanggan | penjualan, admin |

## Membuat installer

Butuh Go, Flutter, dan [Inno Setup 6](https://jrsoftware.org/isdl.php).

```powershell
powershell -ExecutionPolicy Bypass -File installer\build.ps1
```

Hasilnya di `installer\output\`. Pakai `-    TanpaInstaller` untuk hanya build aplikasi dan server.

## Memasang di toko

1. **Komputer utama** (yang ada MySQL): jalankan installer Admin, pilih *Komputer utama: Admin + Server*.
   Isi akun MySQL. Server terpasang sebagai tugas terjadwal "RAKA POS Server" yang jalan saat komputer menyala,
   dan port 8080 dibuka untuk jaringan toko.
2. Login Admin pertama: `admin` / `admin123`, lalu langsung ganti password di **Setting Daftar Akun**
   dan buat akun untuk kasir dan karyawan penjualan.
3. **Komputer kasir / penjualan**: jalankan installer masing-masing. Di layar login klik **Ubah** pada baris
   *Server* dan isi IP komputer utama, mis. `192.168.1.10:8080`.

Konfigurasi server ada di `C:\Program Files\RAKA POS\Admin\server\.env` (hanya bisa dibaca Administrator).
