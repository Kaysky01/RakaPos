-- Setting Kode harga: kode modal dan kode pasaran dibedakan; kode modal diberi huruf acak
-- (diselipkan di posisi acak) supaya tidak mudah terbaca, mis. 125000 → ABEM → PABQEMY.
ALTER TABLE stores ADD COLUMN kode_acak_modal TINYINT NOT NULL DEFAULT 3;

-- Kode pasaran awal (contoh dari owner): 1=A … 9=I, 0=L, 00=U, 000=M. Bisa diubah di Setting Kode.
INSERT IGNORE INTO kode_harga (store_id, jenis, huruf, angka)
SELECT s.id, 'pasaran', k.huruf, k.angka FROM stores s
CROSS JOIN (
    SELECT 'L' AS huruf, '0' AS angka UNION ALL SELECT 'U', '00' UNION ALL SELECT 'M', '000'
    UNION ALL SELECT 'A', '1' UNION ALL SELECT 'B', '2' UNION ALL SELECT 'C', '3'
    UNION ALL SELECT 'D', '4' UNION ALL SELECT 'E', '5' UNION ALL SELECT 'F', '6'
    UNION ALL SELECT 'G', '7' UNION ALL SELECT 'H', '8' UNION ALL SELECT 'I', '9'
) k;
