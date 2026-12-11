-- Antar Toko "Orderan dalam proses" (PDF hal. 66-67): daftar barang yang disiapkan pusat untuk satu cabang
-- sebelum dikirim (tambah manual / scan barcode / import file), laba per barang bisa diatur massal.
CREATE TABLE kirim_draft (
    id CHAR(36) NOT NULL PRIMARY KEY,
    store_id CHAR(36) NOT NULL,
    ke_store_id CHAR(36) NOT NULL,
    produk_merk_id CHAR(36) NOT NULL,
    qty INT NOT NULL,
    laba BIGINT NOT NULL DEFAULT 0,
    laba_persen DECIMAL(7,2) NOT NULL DEFAULT 0,
    created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    UNIQUE KEY uq_kirim_draft (store_id, ke_store_id, produk_merk_id),
    CONSTRAINT fk_kd_store FOREIGN KEY (store_id) REFERENCES stores(id) ON DELETE CASCADE,
    CONSTRAINT fk_kd_ke FOREIGN KEY (ke_store_id) REFERENCES stores(id) ON DELETE CASCADE,
    CONSTRAINT fk_kd_pm FOREIGN KEY (produk_merk_id) REFERENCES produk_merk(id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Settingan "Terapkan Laba Massal" (Settingan A / B ...): aturan = [{dari, sampai, laba, persen}] berdasar modal.
CREATE TABLE laba_massal (
    id CHAR(36) NOT NULL PRIMARY KEY,
    store_id CHAR(36) NOT NULL,
    nama VARCHAR(50) NOT NULL,
    aturan JSON NOT NULL,
    created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    UNIQUE KEY uq_laba_massal (store_id, nama),
    CONSTRAINT fk_lm_store FOREIGN KEY (store_id) REFERENCES stores(id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
