-- Kode awal merk asli/ori bisa lebih dari satu (mis. "GA"): kode otomatis memakai salah satunya secara acak,
-- kalau variasinya sudah habis/terpakai lanjut ke huruf lain.
ALTER TABLE stores MODIFY COLUMN huruf_kode_asli VARCHAR(16) NOT NULL DEFAULT 'G';
