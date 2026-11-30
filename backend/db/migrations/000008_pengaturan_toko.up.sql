-- Pengaturan Umum: logo toko (disimpan di DB supaya semua komputer LAN ikut) dan mode sembunyikan modal.
ALTER TABLE stores
    ADD COLUMN logo MEDIUMBLOB NULL,
    ADD COLUMN logo_tipe VARCHAR(30) NULL,
    ADD COLUMN logo_versi INT NOT NULL DEFAULT 0,
    ADD COLUMN sembunyikan_modal TINYINT(1) NOT NULL DEFAULT 1;

-- Gambar iklan untuk Layar Pelanggan, diatur dari Pengaturan Umum.
CREATE TABLE iklan (
    id CHAR(36) NOT NULL PRIMARY KEY,
    store_id CHAR(36) NOT NULL,
    gambar MEDIUMBLOB NOT NULL,
    tipe VARCHAR(30) NOT NULL,
    urutan INT NOT NULL DEFAULT 0,
    created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    KEY idx_iklan_store (store_id, urutan),
    CONSTRAINT fk_iklan_store FOREIGN KEY (store_id) REFERENCES stores(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
