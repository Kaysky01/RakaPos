-- Kategori customer mengikuti nama harga pasaran lainnya (Bengkel / Grosir / Oper toko ...) selain "umum".
ALTER TABLE customer MODIFY COLUMN kategori VARCHAR(40) NOT NULL DEFAULT 'umum';
