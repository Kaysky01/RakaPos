-- Token login yang dibuat SEBELUM sesi_mulai ditolak: dipakai untuk mencabut semua sesi lama akun
-- saat password diganti, peran diubah, atau akun dinonaktifkan.
ALTER TABLE users ADD COLUMN sesi_mulai DATETIME NULL;
