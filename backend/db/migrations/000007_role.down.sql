ALTER TABLE users MODIFY role ENUM('owner', 'karyawan', 'admin', 'kasir', 'penjualan') NOT NULL DEFAULT 'karyawan';
UPDATE users SET role = 'owner' WHERE role = 'admin';
UPDATE users SET role = 'karyawan' WHERE role IN ('kasir', 'penjualan');
ALTER TABLE users MODIFY role ENUM('owner', 'karyawan') NOT NULL DEFAULT 'karyawan';
