DROP TABLE IF EXISTS penarikan_saldo;
DROP TABLE IF EXISTS retur_customer;
DROP TABLE IF EXISTS bayar_bon;
DROP TABLE IF EXISTS pengeluaran_karyawan;
DROP TABLE IF EXISTS kehadiran;
ALTER TABLE penjualan_item DROP COLUMN harga_pasaran;
ALTER TABLE users DROP COLUMN gaji_bulanan, DROP COLUMN uang_harian;
