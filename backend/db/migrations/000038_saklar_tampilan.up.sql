-- Saklar tampilan (PDF Pengaturan Umum hal. 61, 72): sembunyikan total nilai di katalog & transaksi,
-- nonaktifkan kolom stok ideal di Order Produk, sembunyikan stok sistem saat stok opname.
ALTER TABLE stores
    ADD COLUMN tampil_nilai_katalog TINYINT(1) NOT NULL DEFAULT 1,
    ADD COLUMN tampil_nilai_transaksi TINYINT(1) NOT NULL DEFAULT 1,
    ADD COLUMN tampil_stok_ideal_order TINYINT(1) NOT NULL DEFAULT 1,
    ADD COLUMN opname_sembunyi_stok TINYINT(1) NOT NULL DEFAULT 1;
