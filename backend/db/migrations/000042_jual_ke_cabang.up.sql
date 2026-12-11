-- Laporan Penjualan ke Toko Cabang (PDF hal. 9, 66): pusat menjual ke cabang dengan laba. harga_jual = modal +
-- laba per unit, dan menjadi modal batch baru di cabang. Koli, staf gudang, kurir dicatat di surat kirim;
-- staf cabang = yang menerima (diterima_oleh).
ALTER TABLE kirim_toko
    ADD COLUMN koli INT NULL,
    ADD COLUMN staf_gudang VARCHAR(100) NULL,
    ADD COLUMN kurir VARCHAR(100) NULL;
ALTER TABLE kirim_toko_item ADD COLUMN harga_jual BIGINT NOT NULL DEFAULT 0 AFTER harga_modal;
UPDATE kirim_toko_item SET harga_jual = harga_modal;
