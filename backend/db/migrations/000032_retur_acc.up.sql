-- Retur dari layar penjualan harus di-ACC kasir (PDF hal. 3): permintaan menunggu di layar kasir,
-- Enter = retur dijalankan (stok kembali, uang dikembalikan / potong bon), Cancel = ditolak.
CREATE TABLE retur_permintaan (
    id CHAR(36) NOT NULL PRIMARY KEY,
    store_id CHAR(36) NOT NULL,
    terminal VARCHAR(10) NULL,
    metode ENUM('cash', 'transfer', 'bon') NOT NULL,
    total BIGINT NOT NULL,
    status ENUM('menunggu', 'disetujui', 'ditolak') NOT NULL DEFAULT 'menunggu',
    alasan VARCHAR(255) NULL,
    user_id CHAR(36) NOT NULL,
    kasir_id CHAR(36) NULL,
    created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    diputus_at DATETIME NULL,
    KEY idx_retur_permintaan_status (store_id, status, created_at),
    CONSTRAINT fk_rp_store FOREIGN KEY (store_id) REFERENCES stores(id),
    CONSTRAINT fk_rp_user FOREIGN KEY (user_id) REFERENCES users(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE retur_permintaan_item (
    permintaan_id CHAR(36) NOT NULL,
    penjualan_item_id CHAR(36) NOT NULL,
    qty INT NOT NULL,
    PRIMARY KEY (permintaan_id, penjualan_item_id),
    KEY idx_rpi_item (penjualan_item_id),
    CONSTRAINT fk_rpi_permintaan FOREIGN KEY (permintaan_id) REFERENCES retur_permintaan(id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Retur yang berasal dari permintaan: kasir yang meng-ACC.
ALTER TABLE retur_customer ADD COLUMN permintaan_id CHAR(36) NULL, ADD COLUMN kasir_id CHAR(36) NULL;
