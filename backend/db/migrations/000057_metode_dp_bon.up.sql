-- Cara bayar uang muka (DP) bon: cash (masuk laci) atau transfer (masuk rekening). NULL = cash (data lama).
ALTER TABLE penjualan ADD COLUMN metode_dp ENUM('cash', 'transfer') NULL AFTER bayar;
