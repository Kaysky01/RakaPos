-- Retur barang ke sales (PDF hal. 27, 31, 46): stok berkurang; kalau bon, hutang nota berkurang;
-- kalau cash/transfer, uang kembali ke toko (dibaca modul Pembukuan sebagai uang masuk).
CREATE TABLE retur_sales (
    id CHAR(36) NOT NULL PRIMARY KEY,
    store_id CHAR(36) NOT NULL,
    stok_masuk_id CHAR(36) NULL,
    nota_sales_id CHAR(36) NULL,
    sales_id CHAR(36) NULL,
    produk_merk_id CHAR(36) NULL,
    qty INT NOT NULL,
    harga_satuan BIGINT NOT NULL,
    total BIGINT NOT NULL,
    metode ENUM('cash', 'transfer', 'bon') NOT NULL,
    user_id CHAR(36) NOT NULL,
    created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    KEY idx_retur_sales_waktu (store_id, created_at),
    CONSTRAINT fk_rs_store FOREIGN KEY (store_id) REFERENCES stores(id),
    CONSTRAINT fk_rs_stok FOREIGN KEY (stok_masuk_id) REFERENCES stok_masuk(id) ON DELETE SET NULL,
    CONSTRAINT fk_rs_nota FOREIGN KEY (nota_sales_id) REFERENCES nota_sales(id) ON DELETE SET NULL,
    CONSTRAINT fk_rs_sales FOREIGN KEY (sales_id) REFERENCES sales(id) ON DELETE SET NULL,
    CONSTRAINT fk_rs_pmk FOREIGN KEY (produk_merk_id) REFERENCES produk_merk(id) ON DELETE SET NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
