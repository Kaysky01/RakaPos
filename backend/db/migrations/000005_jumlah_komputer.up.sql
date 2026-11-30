-- Jumlah komputer penjualan diatur owner per toko (bukan tetap 4).
ALTER TABLE stores ADD COLUMN jumlah_komputer INT NOT NULL DEFAULT 4;
