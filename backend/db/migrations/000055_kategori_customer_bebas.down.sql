UPDATE customer SET kategori = 'umum' WHERE LOWER(kategori) NOT IN ('umum', 'bengkel', 'toko');
UPDATE customer SET kategori = LOWER(kategori);
ALTER TABLE customer MODIFY COLUMN kategori ENUM('umum', 'bengkel', 'toko') NOT NULL DEFAULT 'umum';
