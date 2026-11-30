-- Aturan barcode stok: produk 3 + mobil 2 + merk 2 + sales 2 + acak 2 = 11 (bisa diatur di Setting Kode).
-- Nota customer hanya mencetak produk+mobil+merk.
ALTER TABLE stores
    ADD COLUMN panjang_kode_produk TINYINT NOT NULL DEFAULT 3,
    ADD COLUMN panjang_kode_mobil TINYINT NOT NULL DEFAULT 2,
    ADD COLUMN panjang_kode_merk TINYINT NOT NULL DEFAULT 2,
    ADD COLUMN panjang_kode_sales TINYINT NOT NULL DEFAULT 2,
    ADD COLUMN panjang_kode_acak TINYINT NOT NULL DEFAULT 2;

-- Mobil belum punya kode barcode; isi awal dari 2 huruf depan "nama dicetak barcode".
-- Kode kembar dirapikan lewat tombol "Samakan kode lama" di Setting Kode.
ALTER TABLE mobil ADD COLUMN kode_barcode VARCHAR(30) NOT NULL DEFAULT '';
UPDATE mobil SET kode_barcode = UPPER(LEFT(nama_barcode, 2));
