-- Pengaturan Toko (PDF hal. 74) "Kelompokkan daftar pelanggan (dikelompokkan/pisah tiap toko)": 1 = pelanggan
-- dipakai bersama semua toko satu regional (pusat + cabang), 0 = tiap toko punya daftar pelanggan sendiri.
ALTER TABLE kelompok_toko ADD COLUMN pelanggan_gabung TINYINT(1) NOT NULL DEFAULT 0;
