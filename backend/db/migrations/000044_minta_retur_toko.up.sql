-- Antar Toko dua arah (PDF hal. 64-71). jenis surat kirim: kirim = pusat ke cabang (boleh laba), retur = cabang
-- mengembalikan barang ke pusat, permintaan = cabang mengirim barang yang diminta pusat.
ALTER TABLE kirim_toko ADD COLUMN jenis ENUM('kirim', 'retur', 'permintaan') NOT NULL DEFAULT 'kirim' AFTER status;

-- Permintaan barang antar toko: cabang → pusat (Order Barang Manual, masuk ke List Orderan pusat) atau
-- pusat → cabang (Order/Minta Barang dari Toko Cabang). dari = yang meminta, ke = yang diminta mengirim.
-- Barang di luar katalog boleh ditulis manual (nama_manual, produk_merk_id kosong).
CREATE TABLE minta_toko (
    id CHAR(36) NOT NULL PRIMARY KEY,
    dari_store_id CHAR(36) NOT NULL,
    ke_store_id CHAR(36) NOT NULL,
    produk_merk_id CHAR(36) NULL,
    nama_manual VARCHAR(150) NULL,
    qty INT NOT NULL,
    status ENUM('menunggu', 'selesai', 'batal') NOT NULL DEFAULT 'menunggu',
    kirim_id CHAR(36) NULL,
    dibuat_oleh CHAR(36) NULL,
    created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    selesai_at DATETIME NULL,
    KEY idx_minta_ke (ke_store_id, status, created_at),
    KEY idx_minta_dari (dari_store_id, status, created_at),
    CONSTRAINT fk_mt_dari FOREIGN KEY (dari_store_id) REFERENCES stores(id) ON DELETE CASCADE,
    CONSTRAINT fk_mt_ke FOREIGN KEY (ke_store_id) REFERENCES stores(id) ON DELETE CASCADE,
    CONSTRAINT fk_mt_pm FOREIGN KEY (produk_merk_id) REFERENCES produk_merk(id) ON DELETE CASCADE,
    CONSTRAINT fk_mt_kirim FOREIGN KEY (kirim_id) REFERENCES kirim_toko(id) ON DELETE SET NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
