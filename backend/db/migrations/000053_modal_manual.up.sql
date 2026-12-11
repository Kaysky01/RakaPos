-- Harga modal yang tampil di penjualan / Setting Harga bisa diisi manual per merk ("Dihitung Otomatis" dilepas).
-- NULL = otomatis (modal acuan Setting Harga Modal + kenaikan massal). Laba tetap dari modal batch sebenarnya.
ALTER TABLE produk_merk
    ADD COLUMN modal_manual BIGINT NULL AFTER modal_naik_at,
    ADD COLUMN modal_manual_tanggal DATE NULL AFTER modal_manual;
