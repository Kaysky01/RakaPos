-- Alur komputer penjualan -> kasir pusat (PRD bag. 6): nota dibuat "menunggu" saat dikirim,
-- stok langsung dipotong supaya tidak terjual dobel dari terminal lain, dan dikembalikan jika batal.
ALTER TABLE penjualan
    ADD COLUMN status ENUM('menunggu', 'lunas', 'bon', 'batal') NOT NULL DEFAULT 'lunas',
    ADD COLUMN terminal VARCHAR(20) NULL,
    ADD COLUMN bon_hari INT NULL,
    ADD COLUMN kasir_bayar_id CHAR(36) NULL,
    ADD COLUMN dibayar_at DATETIME NULL,
    ADD COLUMN idem_key VARCHAR(64) NULL,
    ADD COLUMN batal_alasan VARCHAR(255) NULL,
    ADD UNIQUE KEY uq_penjualan_idem (store_id, idem_key),
    ADD KEY idx_penjualan_status (store_id, status);

UPDATE penjualan SET status = IF(metode = 'bon', 'bon', 'lunas'), dibayar_at = created_at;

-- Pengeluaran harian (PDF hal. 3 & 7)
CREATE TABLE pengeluaran (
    id CHAR(36) NOT NULL PRIMARY KEY,
    store_id CHAR(36) NOT NULL,
    keterangan VARCHAR(255) NOT NULL,
    jumlah BIGINT NOT NULL,
    metode ENUM('cash', 'transfer') NOT NULL,
    user_id CHAR(36) NOT NULL,
    created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    KEY idx_pengeluaran_waktu (store_id, created_at),
    CONSTRAINT fk_pengeluaran_store FOREIGN KEY (store_id) REFERENCES stores(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Order Produk -> Sudah Diorder (PDF hal. 32-43)
CREATE TABLE order_sales (
    id CHAR(36) NOT NULL PRIMARY KEY,
    store_id CHAR(36) NOT NULL,
    sales_id CHAR(36) NOT NULL,
    pembayaran ENUM('cash', 'tempo') NOT NULL DEFAULT 'tempo',
    tempo_hari INT NULL,
    status ENUM('order', 'sampai') NOT NULL DEFAULT 'order',
    created_by CHAR(36) NOT NULL,
    created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    sampai_at DATETIME NULL,
    KEY idx_order_status (store_id, status),
    CONSTRAINT fk_order_store FOREIGN KEY (store_id) REFERENCES stores(id),
    CONSTRAINT fk_order_sales FOREIGN KEY (sales_id) REFERENCES sales(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE order_item (
    id CHAR(36) NOT NULL PRIMARY KEY,
    order_id CHAR(36) NOT NULL,
    produk_merk_id CHAR(36) NOT NULL,
    qty INT NOT NULL,
    harga_satuan BIGINT NOT NULL,
    CONSTRAINT fk_oi_order FOREIGN KEY (order_id) REFERENCES order_sales(id) ON DELETE CASCADE,
    CONSTRAINT fk_oi_pmk FOREIGN KEY (produk_merk_id) REFERENCES produk_merk(id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Nota Sales: hutang ke pemasok (PDF hal. 44-46)
CREATE TABLE nota_sales (
    id CHAR(36) NOT NULL PRIMARY KEY,
    store_id CHAR(36) NOT NULL,
    order_id CHAR(36) NULL,
    sales_id CHAR(36) NOT NULL,
    no_nota VARCHAR(50) NOT NULL,
    tanggal_order DATE NULL,
    tanggal_masuk DATE NOT NULL,
    jatuh_tempo DATE NULL,
    total BIGINT NOT NULL,
    sisa BIGINT NOT NULL,
    lunas_at DATETIME NULL,
    created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    KEY idx_nota_sales (store_id, lunas_at),
    CONSTRAINT fk_ns_store FOREIGN KEY (store_id) REFERENCES stores(id),
    CONSTRAINT fk_ns_sales FOREIGN KEY (sales_id) REFERENCES sales(id),
    CONSTRAINT fk_ns_order FOREIGN KEY (order_id) REFERENCES order_sales(id) ON DELETE SET NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE nota_sales_bayar (
    id CHAR(36) NOT NULL PRIMARY KEY,
    nota_sales_id CHAR(36) NOT NULL,
    jumlah BIGINT NOT NULL,
    metode ENUM('cash', 'transfer') NOT NULL,
    user_id CHAR(36) NOT NULL,
    created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_nsb_nota FOREIGN KEY (nota_sales_id) REFERENCES nota_sales(id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

ALTER TABLE stok_masuk
    ADD COLUMN nota_sales_id CHAR(36) NULL,
    ADD CONSTRAINT fk_stok_nota FOREIGN KEY (nota_sales_id) REFERENCES nota_sales(id) ON DELETE SET NULL;
