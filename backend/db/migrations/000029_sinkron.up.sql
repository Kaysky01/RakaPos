-- Salinan data untuk server lokal (mode offline).
-- sinkron_at diperbarui MySQL sendiri setiap baris berubah, jadi server lokal cukup menarik baris yang
-- sinkron_at-nya lebih baru dari tarikan terakhir. Data yang dihapus permanen dicocokkan lewat daftar ID
-- (tanpa trigger, supaya migrasi tidak butuh hak SUPER di MySQL VPS).

ALTER TABLE stores
    ADD COLUMN sinkron_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3),
    ADD KEY idx_stores_sinkron (sinkron_at);

ALTER TABLE kelompok_toko
    ADD COLUMN sinkron_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3),
    ADD KEY idx_kelompok_toko_sinkron (sinkron_at);

ALTER TABLE users
    ADD COLUMN sinkron_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3),
    ADD KEY idx_users_sinkron (sinkron_at);

ALTER TABLE akses_toko
    ADD COLUMN sinkron_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3),
    ADD KEY idx_akses_toko_sinkron (sinkron_at);

ALTER TABLE akses_panel
    ADD COLUMN sinkron_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3),
    ADD KEY idx_akses_panel_sinkron (sinkron_at);

ALTER TABLE nama_produk
    ADD COLUMN sinkron_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3),
    ADD KEY idx_nama_produk_sinkron (sinkron_at);

ALTER TABLE mobil
    ADD COLUMN sinkron_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3),
    ADD KEY idx_mobil_sinkron (sinkron_at);

ALTER TABLE merk
    ADD COLUMN sinkron_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3),
    ADD KEY idx_merk_sinkron (sinkron_at);

ALTER TABLE sales
    ADD COLUMN sinkron_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3),
    ADD KEY idx_sales_sinkron (sinkron_at);

ALTER TABLE rak
    ADD COLUMN sinkron_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3),
    ADD KEY idx_rak_sinkron (sinkron_at);

ALTER TABLE produk
    ADD COLUMN sinkron_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3),
    ADD KEY idx_produk_sinkron (sinkron_at);

ALTER TABLE produk_mobil
    ADD COLUMN sinkron_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3),
    ADD KEY idx_produk_mobil_sinkron (sinkron_at);

ALTER TABLE produk_merk
    ADD COLUMN sinkron_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3),
    ADD KEY idx_produk_merk_sinkron (sinkron_at);

ALTER TABLE produk_merk_harga_mobil
    ADD COLUMN sinkron_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3),
    ADD KEY idx_produk_merk_harga_mobil_sinkron (sinkron_at);

ALTER TABLE kelompok_merk
    ADD COLUMN sinkron_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3),
    ADD KEY idx_kelompok_merk_sinkron (sinkron_at);

ALTER TABLE kode_harga
    ADD COLUMN sinkron_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3),
    ADD KEY idx_kode_harga_sinkron (sinkron_at);

ALTER TABLE setting_harga_pasaran
    ADD COLUMN sinkron_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3),
    ADD KEY idx_setting_harga_pasaran_sinkron (sinkron_at);

ALTER TABLE setting_stok_ideal
    ADD COLUMN sinkron_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3),
    ADD KEY idx_setting_stok_ideal_sinkron (sinkron_at);

ALTER TABLE stok_masuk
    ADD COLUMN sinkron_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3),
    ADD KEY idx_stok_masuk_sinkron (sinkron_at);

ALTER TABLE customer
    ADD COLUMN sinkron_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3),
    ADD KEY idx_customer_sinkron (sinkron_at);

ALTER TABLE penjualan
    ADD COLUMN sinkron_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3),
    ADD KEY idx_penjualan_sinkron (sinkron_at);

ALTER TABLE penjualan_item
    ADD COLUMN sinkron_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3),
    ADD KEY idx_penjualan_item_sinkron (sinkron_at);

ALTER TABLE penjualan_item_stok
    ADD COLUMN sinkron_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3),
    ADD KEY idx_penjualan_item_stok_sinkron (sinkron_at);

ALTER TABLE bayar_bon
    ADD COLUMN sinkron_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3),
    ADD KEY idx_bayar_bon_sinkron (sinkron_at);

ALTER TABLE pengeluaran
    ADD COLUMN sinkron_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3),
    ADD KEY idx_pengeluaran_sinkron (sinkron_at);

ALTER TABLE retur_customer
    ADD COLUMN sinkron_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3),
    ADD KEY idx_retur_customer_sinkron (sinkron_at);

ALTER TABLE iklan
    ADD COLUMN sinkron_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3),
    ADD KEY idx_iklan_sinkron (sinkron_at);

-- Kunci server lokal per toko (dibuat di Menu Admin). Server lokal memakai kunci ini, bukan akun user,
-- untuk menarik data tokonya dari server online. Yang disimpan hanya hash-nya.
CREATE TABLE server_lokal (
    id CHAR(36) NOT NULL PRIMARY KEY,
    store_id CHAR(36) NOT NULL,
    nama VARCHAR(100) NOT NULL,
    kunci_hash CHAR(64) NOT NULL,
    aktif TINYINT(1) NOT NULL DEFAULT 1,
    dibuat_oleh CHAR(36) NOT NULL,
    created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    terakhir_sinkron DATETIME NULL,
    terakhir_ip VARCHAR(60) NULL,
    UNIQUE KEY uq_server_lokal_kunci (kunci_hash),
    KEY idx_server_lokal_toko (store_id),
    CONSTRAINT fk_server_lokal_toko FOREIGN KEY (store_id) REFERENCES stores(id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Dipakai di server lokal: posisi tarikan terakhir per tabel.
CREATE TABLE sinkron_status (
    tabel VARCHAR(60) NOT NULL PRIMARY KEY,
    waktu VARCHAR(30) NOT NULL DEFAULT '',
    kunci TEXT NULL,
    diperbarui DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
