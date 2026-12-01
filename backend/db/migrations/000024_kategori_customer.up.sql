-- Kategori customer: umum (perorangan), bengkel, toko. Tampil di layar penjualan di atas bar customer.
ALTER TABLE customer ADD COLUMN kategori ENUM('umum', 'bengkel', 'toko') NOT NULL DEFAULT 'umum';
