-- Setting Penjualan: kunci_pcs = 1 → jumlah (pcs) di layar penjualan tidak bisa diketik; bertambah hanya lewat scan barcode.
ALTER TABLE stores ADD COLUMN kunci_pcs TINYINT(1) NOT NULL DEFAULT 0;
