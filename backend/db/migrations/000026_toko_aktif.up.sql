-- Toko bisa dinonaktifkan pemilik (tidak bisa dipilih saat login, token ke toko itu langsung tidak berlaku).
ALTER TABLE stores ADD COLUMN aktif TINYINT(1) NOT NULL DEFAULT 1;
