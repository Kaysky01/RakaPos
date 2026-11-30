ALTER TABLE mobil DROP COLUMN kode_barcode;
ALTER TABLE stores
    DROP COLUMN panjang_kode_produk,
    DROP COLUMN panjang_kode_mobil,
    DROP COLUMN panjang_kode_merk,
    DROP COLUMN panjang_kode_sales,
    DROP COLUMN panjang_kode_acak;
