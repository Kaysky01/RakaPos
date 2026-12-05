-- Order untuk cabang: pusat mengorder ke sales, barang masuk ke stok cabang, hutang sales tetap di toko yang mengorder.
ALTER TABLE order_sales
    ADD COLUMN untuk_store_id CHAR(36) NULL AFTER store_id,
    ADD CONSTRAINT fk_order_untuk FOREIGN KEY (untuk_store_id) REFERENCES stores(id);

-- Antar Toko: surat kirim stok dari pusat ke cabang satu regional.
-- Saat dikirim stok pusat langsung berkurang (per batch, FIFO); saat diterima cabang mendapat batch baru
-- dengan modal, barcode, dan sales yang sama. Selisih kirim - terima tercatat (barang kurang/rusak di jalan).
CREATE TABLE kirim_toko (
    id CHAR(36) NOT NULL PRIMARY KEY,
    no_kirim VARCHAR(30) NOT NULL,
    dari_store_id CHAR(36) NOT NULL,
    ke_store_id CHAR(36) NOT NULL,
    status ENUM('dikirim', 'diterima', 'batal') NOT NULL DEFAULT 'dikirim',
    catatan VARCHAR(255) NULL,
    dibuat_oleh CHAR(36) NOT NULL,
    diterima_oleh CHAR(36) NULL,
    created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    selesai_at DATETIME NULL,
    UNIQUE KEY uq_kirim_toko_no (no_kirim),
    KEY idx_kirim_dari (dari_store_id, created_at),
    KEY idx_kirim_ke (ke_store_id, status, created_at),
    CONSTRAINT fk_kirim_dari FOREIGN KEY (dari_store_id) REFERENCES stores(id),
    CONSTRAINT fk_kirim_ke FOREIGN KEY (ke_store_id) REFERENCES stores(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Satu baris per batch stok asal (barang yang sama dari dua batch = dua baris, modal/barcode bisa beda).
CREATE TABLE kirim_toko_item (
    id CHAR(36) NOT NULL PRIMARY KEY,
    kirim_id CHAR(36) NOT NULL,
    produk_merk_id CHAR(36) NOT NULL,
    stok_asal_id CHAR(36) NULL,
    sales_id CHAR(36) NULL,
    harga_modal BIGINT NOT NULL,
    barcode VARCHAR(60) NOT NULL,
    tanggal_masuk DATE NOT NULL,
    qty INT NOT NULL,
    qty_terima INT NULL,
    stok_baru_id CHAR(36) NULL,
    KEY idx_kirim_item (kirim_id),
    CONSTRAINT fk_kti_kirim FOREIGN KEY (kirim_id) REFERENCES kirim_toko(id) ON DELETE CASCADE,
    CONSTRAINT fk_kti_pm FOREIGN KEY (produk_merk_id) REFERENCES produk_merk(id),
    CONSTRAINT fk_kti_asal FOREIGN KEY (stok_asal_id) REFERENCES stok_masuk(id) ON DELETE SET NULL,
    CONSTRAINT fk_kti_baru FOREIGN KEY (stok_baru_id) REFERENCES stok_masuk(id) ON DELETE SET NULL,
    CONSTRAINT fk_kti_sales FOREIGN KEY (sales_id) REFERENCES sales(id) ON DELETE SET NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
