-- Nama harga pasaran tambahan (Setting Nama > Pasaran): dipilih dari dropdown "Lainnya" di isian
-- Harga Pasaran Tambahan, tidak lagi diketik manual. Bengkel / Grosir / Oper toko tetap tombol bawaan.
CREATE TABLE nama_pasaran (
    id CHAR(36) NOT NULL PRIMARY KEY,
    store_id CHAR(36) NOT NULL,
    nama VARCHAR(40) NOT NULL,
    sinkron_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3),
    UNIQUE KEY uq_nama_pasaran (store_id, nama),
    KEY idx_nama_pasaran_sinkron (sinkron_at),
    CONSTRAINT fk_nama_pasaran_store FOREIGN KEY (store_id) REFERENCES stores(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
