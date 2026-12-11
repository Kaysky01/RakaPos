-- Setting Harga Modal (PDF hal. 23).
-- modal_acuan: 'stok' = modal tertinggi dari stok yang masih ada; 'bulan' = modal tertinggi dari barang yang
-- masuk N bulan ke belakang (modal_acuan_bulan). Dipakai di layar penjualan & Setting Harga.
ALTER TABLE stores
    ADD COLUMN modal_acuan ENUM('stok', 'bulan') NOT NULL DEFAULT 'stok',
    ADD COLUMN modal_acuan_bulan INT NOT NULL DEFAULT 5;

-- Rubah Harga Modal Massal: modal acuan dinaikkan sekian persen tanpa mengubah modal asli batch (laba tetap
-- dihitung dari modal sebenarnya). Kenaikan gugur sendiri begitu ada stok baru masuk setelah modal_naik_at.
ALTER TABLE produk_merk
    ADD COLUMN modal_naik_persen DECIMAL(7, 2) NOT NULL DEFAULT 0,
    ADD COLUMN modal_naik_at DATETIME NULL;
