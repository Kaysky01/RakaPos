UPDATE stores SET huruf_kode_asli = LEFT(huruf_kode_asli, 1);
ALTER TABLE stores MODIFY COLUMN huruf_kode_asli CHAR(1) NOT NULL DEFAULT 'G';
