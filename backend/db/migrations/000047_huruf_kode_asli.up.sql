-- Huruf awal kode barcode merk asli/ori (Pengaturan Umum > Setting Kode). Default G seperti sebelumnya.
-- Aturan huruf ini hanya untuk merk; nama produk, mobil, dan sales tidak memakainya.
ALTER TABLE stores ADD COLUMN huruf_kode_asli CHAR(1) NOT NULL DEFAULT 'G' AFTER panjang_kode_acak;
