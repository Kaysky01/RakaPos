-- Kelompok toko (PDF Pengaturan Umum "Kelompokan toko"): satu pusat + beberapa cabang dalam satu server.
-- Katalog (nama produk, mobil, merk, sales, produk, kode modal, aturan barcode) milik toko pusat
-- dan dipakai bersama seluruh kelompok; stok dan transaksi tetap milik masing-masing toko.
CREATE TABLE kelompok_toko (
    id CHAR(36) NOT NULL PRIMARY KEY,
    nama VARCHAR(100) NOT NULL,
    created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    UNIQUE KEY uq_kelompok_toko_nama (nama)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

ALTER TABLE stores
    ADD COLUMN kelompok_id CHAR(36) NULL,
    ADD COLUMN tipe ENUM('pusat', 'cabang') NOT NULL DEFAULT 'pusat',
    ADD KEY idx_stores_kelompok (kelompok_id, tipe),
    ADD CONSTRAINT fk_stores_kelompok FOREIGN KEY (kelompok_id) REFERENCES kelompok_toko(id);

-- Toko yang sudah ada menjadi pusat dari kelompoknya sendiri.
INSERT INTO kelompok_toko (id, nama) SELECT UUID(), CONCAT('Regional ', nama) FROM stores;
UPDATE stores s JOIN kelompok_toko k ON k.nama = CONCAT('Regional ', s.nama) SET s.kelompok_id = k.id, s.tipe = 'pusat';

-- Stok per toko: tiap batch stok masuk milik satu toko.
ALTER TABLE stok_masuk ADD COLUMN store_id CHAR(36) NULL AFTER id;
UPDATE stok_masuk s JOIN produk_merk pm ON pm.id = s.produk_merk_id JOIN produk p ON p.id = pm.produk_id
SET s.store_id = p.store_id;
ALTER TABLE stok_masuk
    MODIFY store_id CHAR(36) NOT NULL,
    ADD KEY idx_stok_toko (store_id, produk_merk_id),
    ADD CONSTRAINT fk_stok_store FOREIGN KEY (store_id) REFERENCES stores(id);

-- Login hanya memakai username, jadi username harus unik di semua toko dalam satu server.
ALTER TABLE users ADD KEY idx_users_store (store_id);
ALTER TABLE users DROP INDEX uq_users_username, ADD UNIQUE KEY uq_users_username (username);
