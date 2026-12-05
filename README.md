# RAKA POS

Sistem kasir (point of sale) untuk toko sparepart mobil dengan banyak toko: satu pemilik, beberapa **toko pusat**,
masing-masing dengan **cabang**. Server di internet (VPS) menjadi pusat data; setiap toko bisa punya **server lokal**
sebagai cadangan supaya penjualan tetap jalan saat internet mati.

- **Backend**: Go (Gin) + MySQL 8 — `backend/`
- **Aplikasi**: Flutter Windows, tiga aplikasi dari satu kode — `frontend/apps/`
- **Installer & deploy**: `installer/` (paket aplikasi, server lokal, panduan VPS)
- Mockup PDF di root (`APLIKASI KASIR RAKA final 1.pdf`) adalah acuan fitur; keputusan bisnis yang belum pasti
  dicatat di `docs/ASUMSI.md`.

---

## 1. Gambaran besar

```
                         ┌──────────────────────────────┐
                         │  Server online (VPS)         │
                         │  raka-server + MySQL         │
                         │  https://rakapos.my.id       │
                         └──────┬───────────────▲───────┘
            internet nyala:     │               │  tarik data toko (2 menit sekali)
            semua aplikasi ─────┘               │  kirim transaksi offline
                                                │
  ┌──────────────── Toko (mis. Cabang A1) ──────┴─────────────────────────────┐
  │                                                                           │
  │   Komputer Penjualan ──┐        Komputer Kasir                            │
  │   (+ layar pelanggan)  ├──LAN──► Server lokal (raka-server MODE=lokal     │
  │   Komputer Admin ──────┘         + MySQL bawaan) ◄── dipakai saat offline │
  └───────────────────────────────────────────────────────────────────────────┘
```

### Tiga aplikasi

| Aplikasi | Folder | Untuk | Butuh panel |
|---|---|---|---|
| **Admin** (Menu Utama) | `frontend/apps/menu_kasir` | katalog, stok, order, laporan, pembukuan, akun, pengaturan | minimal satu panel selain Kasir/Penjualan |
| **Kasir** | `frontend/apps/kasir` | terima nota dari penjualan, pembayaran, batal, pengeluaran, cetak bon | Kasir |
| **Penjualan** | `frontend/apps/penjualan` | susun keranjang (scan barcode), kirim ke kasir, bayar bon, retur; `--pelanggan <terminal>` = layar pelanggan di monitor kedua | Penjualan |

Kode bersama ada di `frontend/apps/menu_kasir/lib` (aplikasi Kasir & Penjualan mengimpornya).

---

## 2. Database: satu untuk semua toko

Semua pusat dan cabang memakai **satu database MySQL di server online** (`raka_pos`). Tidak ada database terpisah
per cabang; data dibedakan dengan kolom **`store_id`**:

```
raka_pos (VPS) — satu untuk semua toko
 ├─ stores                 Pusat A, Cabang A1, Cabang A2, Pusat B, ...
 ├─ produk, merk, mobil…   store_id = toko PUSAT → katalog dipakai pusat + cabangnya
 ├─ stok_masuk             store_id = toko pemilik stok (tiap toko sendiri)
 ├─ penjualan, kas, pengeluaran, customer   store_id = toko masing-masing
 └─ users, akses_toko, akses_panel          siapa boleh buka toko mana, panel apa
```

Server lokal (kalau dipasang) punya MySQL sendiri di komputer kasir yang berisi **salinan sebagian**: hanya katalog
pusatnya, data toko itu, dan akun yang punya akses ke toko itu. Server online tetap sumber kebenaran; salinan lokal
selalu disamakan kembali (lihat bagian 6).

---

## 3. Toko, katalog, dan stok

- **Pemilik** (satu akun, `users.pemilik = 1`) boleh membuka semua toko dan semua menu.
- **Regional** (`kelompok_toko`) = satu **toko pusat** + cabang-cabangnya. Toko dikelola pemilik di
  *Admin > Pengaturan Umum > Kelola Toko* (tambah pusat, tambah cabang, nonaktifkan).
- **Katalog** (nama produk, mobil, merk, sales, rak, produk, harga pasaran, aturan barcode, kode harga) **milik
  pusat** dan dipakai bersama cabangnya. Pusat lain = katalog lain.
- **Stok, nota, kas, customer, pengeluaran: milik masing-masing toko.**
- Di kode: `api.StoreID(c)` = toko yang sedang dibuka, `api.KatalogID(c)` = pusat pemilik katalognya.

### Mengisi stok cabang

1. **Order untuk cabang** — di *Order Produk*, pusat memilih "Barang masuk ke: Cabang X". Saat barang sampai,
   stok masuk ke cabang; nota sales (hutang ke sales) tetap di toko yang mengorder.
2. **Antar Toko** — pusat membuat surat kirim; stok pusat langsung berkurang (FIFO per batch). Cabang menekan
   **Terima** (jumlah bisa dikoreksi kalau kurang) → stok cabang bertambah dengan modal & barcode yang sama.
   Belum diterima → pusat bisa **Batal** dan stok kembali. Hanya pusat → cabangnya sendiri (cabang ke cabang tidak boleh).

### Melihat semua toko

- *Katalog Produk > Stok per toko*: stok setiap toko satu regional berdampingan (0 ditandai merah).
- *Laporan > Per Toko*: perbandingan pendapatan, laba, kas, nilai stok per toko + total.
- **Semua Toko** (khusus pemilik, dipilih dari pemilih toko di bar atas): ringkasan seluruh toko, stok per regional,
  dan kiriman antar toko.

---

## 4. Akun & hak akses (panel)

Akses diberikan **per akun per toko**: toko mana yang boleh dibuka, dan **panel** (kelompok menu) apa di toko itu.
Peran (Admin / Kasir / Penjualan) hanya template awal; panel bisa dicentang bebas di
*Admin > Pengaturan Umum > Setting Daftar Akun > Akses*.

| Panel | Isi |
|---|---|
| `penjualan` | layar penjualan, customer, bayar bon, retur customer |
| `kasir` | antrian nota, bayar/batal, pengeluaran, cetak bon |
| `laporan`, `pembukuan`, `transaksi`, `hutang_customer` | menu dengan nama yang sama |
| `katalog` | produk, harga pasaran, stok ideal, stok opname, stok minus |
| `order`, `nota_sales`, `antar_toko`, `karyawan` | menu dengan nama yang sama |
| `pengaturan` | pengaturan toko, setting penjualan/kode, server lokal |
| `kelola_akun` | akun & akses di toko itu, riwayat perubahan, data offline |

Aturan penting (ditegakkan di server, bukan hanya di aplikasi):

- Setiap request dicek ulang: akun aktif, toko aktif, dan akun masih punya akses ke toko di tokennya — mencabut akses
  atau menonaktifkan akun/toko langsung berlaku.
- Setiap route dipetakan ke panelnya di `backend/internal/middleware/izin.go`. Route yang tidak dipetakan hanya untuk
  pemilik; **test gagal** kalau ada route baru yang belum diputuskan izinnya.
- Admin toko (bukan pemilik) hanya bisa memberi panel yang ia punya sendiri, hanya di toko yang sedang dibuka, dan
  tidak bisa mengubah / menghapus akun yang juga punya akses ke toko lain (mencegah ambil alih akun lintas toko).
- Login: akun dengan beberapa toko memilih toko sekali; pilihan diingat per komputer. Pindah toko lewat bar atas
  (token baru, akses dicek ulang).

---

## 5. Alur transaksi harian

1. **Penjualan** menyusun keranjang (scan barcode / cari), pilih customer & metode (cash / transfer / bon), lalu
   **Kirim**. Stok dikurangi FIFO saat nota dibuat. Nota cash/transfer dicetak di komputer penjualan.
2. **Kasir** melihat antrian, menerima pembayaran (**Bayar**) atau **Batal** (stok kembali). Nota bon dan bukti
   bayar bon dicetak di komputer kasir.
3. **Bayar bon** dari layar penjualan; bukti dicetak otomatis di komputer kasir (antrian cetak di server).
4. **Order ke sales** → *Sudah Diorder* → barang sampai (stok masuk + barcode) → **Nota Sales** (hutang ke sales).

### Riwayat perubahan

Setiap edit & hapus data (katalog, harga, stok, customer, pengaturan, akun, akses, nota yang dihapus, dll.)
dicatat: **siapa, kapan, dari komputer mana, nilai lama → baru** (*Pengaturan Umum > Riwayat Perubahan*).
Dikerjakan oleh middleware `backend/internal/riwayat`; route edit baru wajib didaftarkan di `sasaran.go`
(atau `dilewati` dengan alasan) — dicek test. Aplikasi mengirim nama komputer di header `X-Perangkat`
(hanya ASCII; karakter lain membuat request Dart gagal).

---

## 6. Mode offline (server lokal)

### Cara kerja

1. **Normal**: semua aplikasi memakai server online. Server lokal di komputer kasir menyalin data toko itu setiap
   2 menit (katalog pusatnya, stok, customer, nota, bon, akun yang punya akses ke toko itu) — hanya yang berubah,
   lewat kolom `sinkron_at` (diperbarui MySQL otomatis) dan pencocokan daftar ID untuk data yang dihapus.
2. **Internet mati**: aplikasi otomatis pindah ke server lokal (tanda oranye **MODE OFFLINE**). Yang boleh:
   **Penjualan (kirim nota), Kasir (bayar/batal), Bayar Bon, Pengeluaran, tambah customer**. Yang lain ditolak
   ("tidak tersedia saat offline"). Nota offline bernomor **`L` + tanggal** (mis. `L261205-0001`).
   Setiap transaksi offline dicatat di antrian (`antrian_offline`): isi, siapa, komputer, waktu.
3. **Internet kembali**: server lokal mengirim antrian **berurutan** ke server online, yang **memutar ulang**
   setiap transaksi dengan aturan bisnis yang sama atas nama karyawan aslinya, lalu menyamakan **nomor nota dan
   waktu** dengan yang terjadi di toko (laporan harian tetap benar). Item yang sudah diterima tidak diproses dua
   kali. Setelah antrian habis, data transaksi di server lokal dimuat ulang dari online (tidak ada data dobel).
   Aplikasi kembali ke server online sendiri (dicek tiap 15 detik).

### Yang perlu diputuskan manusia

*Admin > Pengaturan Umum > Data Offline* (juga tombol oranye "N data offline perlu dicek" + popup):

- **Transaksi offline ditolak** server online (mis. bon sudah lunas di komputer lain, akses akun dicabut):
  **Coba lagi** atau **Lewati** (keputusan tercatat).
- **Stok minus**: penjualan offline tetap dicatat walau stok online ternyata kurang (barang sudah keluar);
  stok jadi minus dan ditandai untuk dicek / stok opname.

Edit katalog, harga, dan akun dikunci saat offline, jadi bentrok edit data tidak mungkin terjadi.

### Memasang

1. *Admin > Pengaturan Umum > Server Lokal > Buat Kunci* (satu server lokal per toko; kunci hanya tampil sekali).
2. Di komputer kasir: ekstrak `RakaPOS-ServerLokal.zip`, klik dua kali **`pasang.bat`**, tempel kunci.
   MySQL ikut di paket (port 3307, hanya untuk komputer itu, password acak, layanan Windows `RakaPOSMySQL`);
   server terpasang di `C:\RakaPOS\ServerLokal`, hidup otomatis saat komputer menyala dan dinyalakan ulang kalau
   sempat mati. Jalankan `pasang.bat` versi baru untuk memperbarui (data tetap).
3. Di setiap komputer toko: layar login > **Cadangan offline > Atur** = IP komputer kasir (mis. `192.168.1.20:8080`),
   lalu login sekali saat internet nyala.

Status server lokal: `http://<ip-kasir>:8080/api/v1/lokal/status`. Detail: `installer/server-lokal/BACA-DULU.txt`.

### Keamanan

- Server lokal memakai **kunci** (hash SHA-256 disimpan di `server_lokal`), bukan akun user; kunci bisa dicabut.
- Server online hanya memutar ulang **jenis transaksi offline yang diizinkan**, dan alamat/metodenya harus persis
  cocok (`sinkron.CocokRute`); selain itu masuk daftar masalah.
- Menjual melebihi stok hanya mungkin lewat putar ulang internal (penanda acak per proses, `api.PutarUlangOffline`).

---

## 7. Struktur kode

```
backend/
  cmd/server            main + setupRouter; test integrasi (akses, antar toko, riwayat, sinkron, offline)
  cmd/migrate           migrasi database (db/migrations/*.sql, naik/turun)
  internal/api          respons JSON, error, helper konteks (StoreID, KatalogID, Pemilik, PunyaPanel)
  internal/auth         login, pilih/pindah toko, akun, akses & panel (panel.go = daftar panel)
  internal/middleware   auth per request, izin panel (izin.go), mode lokal, gzip, keamanan, rate limit
  internal/katalog      produk, merk, stok, barcode, harga pasaran, stok ideal, stok opname, import Excel
  internal/penjualan    nota, kasir, customer, toko, karyawan, iklan, layar pelanggan
  internal/order        order sales, terima barang, nota sales, retur sales, antar toko
  internal/laporan      laporan, pembukuan, hutang & retur customer, per toko, semua toko
  internal/toko         kelompok toko & kelola toko (pemilik)
  internal/riwayat      riwayat perubahan (middleware potret sebelum/sesudah)
  internal/sinkron      server lokal: tarik data, kirim antrian, putar ulang, masalah & stok minus
  db/migrations         000001 … 000031

frontend/apps/menu_kasir/lib
  services/api_service.dart   HTTP, token, server cadangan (failover offline), X-Perangkat
  providers/auth_provider.dart login, pilih/pindah toko
  shell/                       sidebar & bar atas, menu.dart (menu ↔ panel), pemilih toko
  routes/router.dart           rute + penjaga panel
  <fitur>/                     katalog, order, laporan, pembukuan, penjualan, kasir, antar_toko,
                               semua_toko, pengaturan (kelola toko, akun, riwayat, server lokal, data offline), …
frontend/apps/kasir, frontend/apps/penjualan   main.dart masing-masing aplikasi

installer/
  build.ps1            build server + 3 aplikasi (+ installer Inno Setup kalau terpasang)
  *.iss                installer Admin / Kasir (opsi + server lokal) / Penjualan
  server-lokal/        pasang.bat/.ps1, hapus.bat/.ps1, BACA-DULU.txt (paket server lokal sekali klik)
  vps/                 panduan & skrip deploy VPS (deploy.sh, Caddyfile, service)
```

---

## 8. Menjalankan di komputer pengembangan

Butuh: Go (sesuai `backend/go.mod`), Flutter (Windows desktop), MySQL 8 (mis. Laragon).

```powershell
# 1. Backend: isi backend/.env
#    DATABASE_URL=root:@tcp(127.0.0.1:3306)/raka_pos?parseTime=true&charset=utf8mb4
#    PORT=8080   (JWT_SECRET dibuat otomatis kalau kosong/lemah)
cd backend
go run ./cmd/migrate          # buat database & jalankan semua migrasi
go run ./cmd/server           # http://127.0.0.1:8080

# 2. Aplikasi (di layar login: Server > Ubah > 127.0.0.1:8080)
cd frontend/apps/menu_kasir;  flutter run -d windows
cd frontend/apps/kasir;       flutter run -d windows
cd frontend/apps/penjualan;   flutter run -d windows
```

Login awal instalasi baru: `admin` / `admin123` (pemilik) — langsung ganti password.

Menjalankan server sebagai **server lokal** untuk mencoba mode offline: `.env` tambah `MODE=lokal`,
`SINKRON_URL=<server online>`, `SINKRON_KUNCI=RKS-...`, `SINKRON_DETIK=15` (opsional), dan pakai database terpisah.
**Jangan menguji di database utama** — pakai salinan.

### Tes

```powershell
cd backend;  go vet ./...;  go test ./...        # test integrasi butuh MySQL lokal (dilewati kalau tidak ada)
cd frontend/apps/menu_kasir;  dart analyze lib;  flutter test
```

Test integrasi membuat toko/akun/data uji sendiri dan menghapusnya di akhir. Test yang menjaga aturan:
`TestIzinLengkap` (setiap route punya izin panel), `TestRiwayatLengkap` (setiap route tulis dicatat atau
sengaja dilewati), `TestRuteBalikSamaDenganAntrian` (rute offline = rute yang bisa diputar ulang),
`TestSinkronBalik` (satu putaran penuh offline → online).

---

## 9. Build & rilis

```powershell
powershell -ExecutionPolicy Bypass -File installer\build.ps1 -TanpaInstaller   # server + 3 aplikasi
```

Hasil: `installer/dist/server` (raka-server.exe, raka-migrate.exe) dan `frontend/apps/*/build/windows/x64/runner/Release`.
Dengan Inno Setup 6 terpasang (tanpa `-TanpaInstaller`) dibuat juga `installer/output/*-Setup.exe`.
Paket zip per aplikasi dan `RakaPOS-ServerLokal.zip` ada di `installer/output/`.

### Update server online (VPS)

Lihat `installer/vps/README.md`. Ringkasnya: backup database → push → di VPS `bash /opt/rakapos/repo/installer/vps/deploy.sh`
(build, **migrasi otomatis**, restart). Migrasi baru sejak multi toko & mode offline: **000021–000031**
(000029 menambah kolom `sinkron_at` ke 27 tabel — jalankan di luar jam ramai).

Aplikasi lama tetap bisa login ke server baru; fitur baru (pilih toko, mode offline, dll.) muncul setelah
aplikasinya diganti.

---

## 10. Migrasi penting

| Migrasi | Isi |
|---|---|
| 000011 | kelompok toko (regional), stok per toko |
| 000025–000026 | akses per toko & panel, pemilik, toko aktif/nonaktif |
| 000027 | order untuk cabang, antar toko (surat kirim) |
| 000028 | riwayat perubahan |
| 000029 | `sinkron_at` + kunci server lokal |
| 000030 | antrian transaksi offline |
| 000031 | sinkron balik: penerimaan, masalah, stok minus, peta ID |
