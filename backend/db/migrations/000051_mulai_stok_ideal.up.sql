-- Setting Stok Ideal: jadwal pembaruan bisa dimulai dari tanggal tertentu (mis. tiap bulan mulai tanggal 1).
-- jadwal_berikut = waktu hitung ulang berikutnya (perbarui_mulai + kelipatan jadwal). NULL = jadwal lama
-- (terakhir_dihitung + jadwal).
ALTER TABLE setting_stok_ideal
    ADD COLUMN perbarui_mulai DATE NULL AFTER perbarui_satuan,
    ADD COLUMN jadwal_berikut DATETIME NULL AFTER terakhir_dihitung;
