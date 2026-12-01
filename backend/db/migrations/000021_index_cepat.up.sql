-- Index "covering" supaya daftar Setting Harga, Stok Ideal, Katalog, dan pencarian penjualan tidak perlu membaca
-- baris tabel satu per satu: stok, sisa, dan modal per barang langsung terbaca dari index.
-- Index lama dengan awalan yang sama diganti (bukan ditambah) supaya MySQL pasti memakai yang baru
-- dan foreign key tetap punya index (store_id / penjualan_id tetap kolom pertama).
ALTER TABLE stok_masuk
    ADD KEY idx_stok_ringkas (store_id, produk_merk_id, tanggal_masuk, created_at, sisa, harga_modal, rak);
ALTER TABLE stok_masuk DROP INDEX idx_stok_toko;

ALTER TABLE penjualan_item
    ADD KEY idx_item_harga (penjualan_id, produk_merk_id, deleted_at, harga_satuan);
ALTER TABLE penjualan_item DROP INDEX idx_item_penjualan;
