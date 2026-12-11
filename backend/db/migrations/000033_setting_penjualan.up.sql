-- Pengaturan tampilan penjualan & batas bon customer (PDF Pengaturan Umum hal. 61, 72–73).
-- suara_total / suara_retur: layar penjualan membacakan total transaksi / total retur.
-- batas_bon: hutang maksimal per customer (Rupiah, 0 = tanpa batas); batas_nota_bon: jumlah nota bon
-- yang belum lunas per customer (0 = tanpa batas).
ALTER TABLE stores
    ADD COLUMN suara_total TINYINT(1) NOT NULL DEFAULT 0,
    ADD COLUMN suara_retur TINYINT(1) NOT NULL DEFAULT 0,
    ADD COLUMN batas_bon BIGINT NOT NULL DEFAULT 0,
    ADD COLUMN batas_nota_bon INT NOT NULL DEFAULT 0;
