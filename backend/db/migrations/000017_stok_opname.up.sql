-- Stok opname: hitung stok fisik per merk lalu sesuaikan stok sistem setelah dikonfirmasi.
-- stok_sistem = stok saat opname dimulai; saat selesai, selisih (fisik - sistem) diterapkan ke stok sekarang
-- supaya penjualan selama penghitungan tidak ikut terhitung sebagai selisih.
CREATE TABLE stok_opname (
    id CHAR(36) NOT NULL PRIMARY KEY,
    store_id CHAR(36) NOT NULL,
    no_opname VARCHAR(30) NOT NULL,
    filter_rak VARCHAR(50) NULL,
    filter_cari VARCHAR(100) NULL,
    catatan VARCHAR(255) NULL,
    status ENUM('draft', 'selesai', 'batal') NOT NULL DEFAULT 'draft',
    dibuat_oleh VARCHAR(150) NOT NULL,
    dibuat_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    selesai_oleh VARCHAR(150) NULL,
    selesai_at DATETIME NULL,
    UNIQUE KEY uq_opname_no (store_id, no_opname),
    KEY idx_opname_toko (store_id, dibuat_at),
    CONSTRAINT fk_opname_store FOREIGN KEY (store_id) REFERENCES stores(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE stok_opname_item (
    id CHAR(36) NOT NULL PRIMARY KEY,
    opname_id CHAR(36) NOT NULL,
    produk_merk_id CHAR(36) NOT NULL,
    stok_sistem INT NOT NULL,
    stok_fisik INT NULL,
    -- Diisi saat opname selesai: selisih yang diterapkan dan nilainya (harga modal batch yang dikurangi / ditambah).
    selisih INT NULL,
    nilai_selisih BIGINT NULL,
    UNIQUE KEY uq_opname_item (opname_id, produk_merk_id),
    CONSTRAINT fk_opname_item_opname FOREIGN KEY (opname_id) REFERENCES stok_opname(id) ON DELETE CASCADE,
    CONSTRAINT fk_opname_item_pm FOREIGN KEY (produk_merk_id) REFERENCES produk_merk(id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
