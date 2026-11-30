# Asumsi Bisnis RAKA POS

Dokumen ini mencatat asumsi dan keputusan desain untuk sistem RAKA POS. Diperbarui saat ada klarifikasi dari pemilik bisnis.

## Keamanan & Akses

### Siapa yang boleh melihat keuntungan dan harga modal?

**Status:** ⏳ PERLU KLARIFIKASI

- Harga modal dan keuntungan hanya terlihat untuk:
  - Admin toko
  - Pemilik toko
  - Kepala gudang (optional)

**Pertanyaan:**
- Apakah kasir bisa melihat harga modal?
- Apakah manajer toko bisa melihat keuntungan per transaksi?

### Siapa yang bisa membuat order barang ke sales?

**Asumsi saat ini:**
- Hanya admin/kepala gudang yang bisa membuat order ke sales
- Kasir tidak bisa membuat order

## Perhitungan & Rumus

### Rumus Stok Ideal Otomatis

**Asumsi saat ini:**
```
Rata-rata penjualan = (penjualan bulan 1 + bulan 2 + bulan 3) / 3
Stok ideal = Rata-rata × (1 + persentase cadangan)

Contoh:
- Penjualan 3 bulan: 10, 12, 8
- Rata-rata: 10
- Persentase cadangan: 40%
- Stok ideal: 10 × 1.4 = 14
```

**Pertanyaan:**
- Berapa persen cadangan yang standard? (10%, 20%, 40%?)
- Apakah persentase bisa berbeda per barang?
- Berapa bulan lookback? (1, 2, 3?)

### Rumus Point Karyawan

**Status:** ⏳ PERLU KLARIFIKASI

**Pertanyaan:**
- Berapa nominal rupiah per 1 point?
- Contoh konkret: transaksi Rp 100.000 keuntungan → berapa point?
- Apakah point bisa ditukar ke uang atau bonus?

### Aturan Potong Gaji

**Status:** ⏳ PERLU KLARIFIKASI

**Pertanyaan:**
- Jika gaji bulanan Rp 5.000.000 dan gaji 2 minggu = Rp 2.500.000, apakah ada pembulatan?
- Apakah ada potongan untuk keterlambatan? Berapa?
- Apakah BPJS dan pajak sudah dikurangi di backend atau manual?

## Format Data

### Format Nomor Nota

**Asumsi saat ini:**
- Format: `YYYYMMDD-HHMMSS-STOREID`
- Contoh: `20240115-143022-TK001`

**Pertanyaan:**
- Apakah ada prefix khusus? (misal "INV-" untuk invoice)
- Apakah nomor nota wajib unik global atau per toko?

### Format Kode Barcode

**Asumsi saat ini:**
- Kode barcode auto-generated: `CODE128` format
- Panjang minimum: 8 karakter
- Dapat diubah manual oleh admin

**Pertanyaan:**
- Apakah barcode harus unique global atau per toko?
- Barcode mana yang digunakan untuk FIFO: nomor batch atau product barcode?

### Kode Modal (Price Hiding Code)

**Asumsi saat ini:**
- Hanya tersimpan untuk display di kasir
- Bisa ditambahkan huruf acak untuk obfuscation
- Mapping: `code_modal` ↔ `harga_modal`

**Contoh:**
```
Harga modal Rp 50.000
Kode modal: "A50K" atau dengan random: "A50KxY2"
```

**Pertanyaan:**
- Apakah kode modal wajib untuk semua produk?
- Siapa yang set kode modal pertama kali?

## Fitur Transaksi

### Hapus Transaksi

**Asumsi saat ini:**
- Hapus transaksi = menghapus baris dari tabel, tidak mengembalikan stok
- Omset berkurang, keuntungan berkurang
- Catatan: transaksi siapa yang menghapus dan kapan

**Pertanyaan:**
- Apakah ada audit log untuk penghapusan transaksi?
- Apakah hanya admin yang bisa hapus transaksi?

### Retur Customer

**Asumsi saat ini:**
- Retur TIDAK menghapus transaksi asal
- Retur membuat catatan tersendiri dengan referensi ke transaksi asal
- Stok bertambah, saldo kas bertambah atau hutang berkurang
- Retur bisa partial (tidak harus semua barang dikembalikan)

**Pertanyaan:**
- Apakah retur bisa untuk transaksi yang sudah 30 hari lalu?
- Apakah ada maksimal retur per transaksi?

## Hutang & Pembayaran

### Bon Customer (Hutang Jangka Pendek)

**Asumsi saat ini:**
- Jatuh tempo dalam hitungan hari (default 7 hari)
- Pembayaran bisa bertahap (cash + transfer)
- Otomatis menghitung sisa hutang

**Pertanyaan:**
- Apakah ada bunga atau biaya admin untuk hutang?
- Apakah ada reminder otomatis ketika jatuh tempo?

## Hardware

### ESC/POS untuk Buka Laci

**Asumsi saat ini:**
- Perintah ESC/POS: `\x1B\x70\x00\x19\x19`
- Dipicu saat checkout selesai atau tombol "Enter" ditekan

**Pertanyaan:**
- Apakah printer thermal sudah support ESC/POS?
- Timeout maksimal untuk tunggu laci terbuka?

### Cetak Label Barcode

**Asumsi saat ini:**
- Printer TSC/Zebra atau PDF
- Label size: 40mm × 25mm (standard)
- Format: barcode + nama produk + harga modal (jika ada hak akses)

**Pertanyaan:**
- Berapa ukuran label yang tepat?
- Apakah harga pasaran juga dicetak di label?

## Antar Toko

### Order Kirim dari Pusat ke Cabang

**Asumsi saat ini:**
- Pusat melihat stok semua cabang
- Pusat membuat "order kirim" → cabang menerima dengan scan barcode
- Barang yang tidak di-scan tidak masuk ke stok cabang
- Retur barang dari cabang ke pusat membuat "order retur"

**Pertanyaan:**
- Apakah ada biaya/ongkos kirim antar toko?
- Apakah pusat bisa melihat real-time stok cabang atau update setiap hari?

## Laporan & Pembukuan

### Pembukuan vs Laporan Lengkap

**Asumsi saat ini:**
- **Pembukuan (Harian):** Omset (tanpa keuntungan), pengeluaran, retur, uang kas
- **Laporan Lengkap:** Omset, keuntungan, pendapatan cash/transfer/bon, pengeluaran, pendapatan bersih
- Permission berbeda untuk akses keuntungan

**Pertanyaan:**
- Format pembukuan yang diinginkan (template Excel)?
- Siapa saja yang bisa akses pembukuan?

## Status Pengembangan

| Modul | Status | Notes |
|-------|--------|-------|
| Struktur Repo | ✅ Selesai | |
| Auth & JWT | ✅ Selesai | |
| Migrasi Database | ✅ Selesai | |
| Katalog | ⏳ Phase 2 | |
| Stok & FIFO | ⏳ Phase 3 | |
| Kasir & Checkout | ⏳ Phase 4 | |
| Uang & Pembukuan | ⏳ Phase 5 | |
| Retur | ⏳ Phase 6 | |
| Laporan | ⏳ Phase 7 | |
| Order Produk | ⏳ Phase 8 | |
| Layar Pembeli | ⏳ Phase 9 | |
| Karyawan | ⏳ Phase 10 | |
| Antar Toko | ⏳ Phase 11 | |
| Setting & Hardening | ⏳ Phase 12 | |
