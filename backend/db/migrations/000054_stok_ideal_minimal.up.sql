-- Stok Ideal Minimal: diisi manual per merk / per kelompok di halaman Setting Stok Ideal.
ALTER TABLE produk_merk ADD COLUMN stok_ideal_minimal INT NOT NULL DEFAULT 0;
ALTER TABLE kelompok_merk ADD COLUMN stok_ideal_minimal INT NOT NULL DEFAULT 0;
