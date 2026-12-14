-- Nama mobil di stiker barcode dulu dibuat otomatis tanpa spasi dan dipotong 8 huruf ("Panther 2.5" → "PANTHER2").
-- Sekarang nama lengkap. Yang diubah hanya hasil otomatis lama; nama singkatan yang diketik sendiri (mis. AVZ) tetap.
UPDATE mobil SET nama_barcode = UPPER(LEFT(nama, 30))
WHERE nama_barcode = UPPER(LEFT(REPLACE(nama, ' ', ''), 8)) AND nama_barcode <> UPPER(LEFT(nama, 30));
