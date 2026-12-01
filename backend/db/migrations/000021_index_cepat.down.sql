ALTER TABLE stok_masuk ADD KEY idx_stok_toko (store_id, produk_merk_id);
ALTER TABLE stok_masuk DROP INDEX idx_stok_ringkas;
ALTER TABLE penjualan_item ADD KEY idx_item_penjualan (penjualan_id);
ALTER TABLE penjualan_item DROP INDEX idx_item_harga;
