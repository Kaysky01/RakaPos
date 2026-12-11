-- Setting Stok Ideal: periode rata-rata penjualan & jadwal pembaruan bisa dalam minggu, bulan, atau tahun.
-- Kolom periode_bulan / perbarui_bulan tetap dipakai sebagai jumlahnya; satuannya di kolom baru (bawaan bulan).
ALTER TABLE setting_stok_ideal
    ADD COLUMN periode_satuan ENUM('minggu', 'bulan', 'tahun') NOT NULL DEFAULT 'bulan' AFTER periode_bulan,
    ADD COLUMN perbarui_satuan ENUM('minggu', 'bulan', 'tahun') NOT NULL DEFAULT 'bulan' AFTER perbarui_bulan;
