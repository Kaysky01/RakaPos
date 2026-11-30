-- Tanggal terakhir stok ideal berubah (manual maupun hitungan otomatis), ditampilkan di Setting Stok Ideal.
ALTER TABLE produk_merk ADD COLUMN stok_ideal_tanggal DATE NULL;
ALTER TABLE kelompok_merk ADD COLUMN stok_ideal_tanggal DATE NULL;
