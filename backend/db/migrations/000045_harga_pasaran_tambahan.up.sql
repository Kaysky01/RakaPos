-- Tambah Pasaran (PDF hal. 31-32): harga tambahan bernama per merk, mis. Bengkel / Grosir / Oper toko, sebagai
-- acuan harga jual kasir selain harga pasaran & harga per mobil. Menggantikan kolom tunggal harga_bengkel
-- (kolom itu tetap diisi = harga bernama "Bengkel" supaya aplikasi versi lama tetap benar).
CREATE TABLE produk_merk_harga_lain (
    produk_merk_id CHAR(36) NOT NULL,
    nama VARCHAR(40) NOT NULL,
    harga BIGINT NOT NULL,
    urutan INT NOT NULL DEFAULT 0,
    sinkron_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3),
    PRIMARY KEY (produk_merk_id, nama),
    KEY idx_produk_merk_harga_lain_sinkron (sinkron_at),
    CONSTRAINT fk_pmhl_produk_merk FOREIGN KEY (produk_merk_id) REFERENCES produk_merk(id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

INSERT INTO produk_merk_harga_lain (produk_merk_id, nama, harga)
SELECT id, 'Bengkel', harga_bengkel FROM produk_merk WHERE harga_bengkel > 0;
