-- Tiga peran sesuai tiga aplikasi: admin (menu utama), kasir, penjualan.
ALTER TABLE users MODIFY role ENUM('owner', 'karyawan', 'admin', 'kasir', 'penjualan') NOT NULL DEFAULT 'penjualan';
UPDATE users SET role = 'admin' WHERE role = 'owner';
UPDATE users SET role = 'penjualan' WHERE role = 'karyawan';
ALTER TABLE users MODIFY role ENUM('admin', 'kasir', 'penjualan') NOT NULL DEFAULT 'penjualan';
