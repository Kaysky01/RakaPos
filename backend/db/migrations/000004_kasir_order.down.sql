ALTER TABLE stok_masuk DROP FOREIGN KEY fk_stok_nota, DROP COLUMN nota_sales_id;
DROP TABLE IF EXISTS nota_sales_bayar;
DROP TABLE IF EXISTS nota_sales;
DROP TABLE IF EXISTS order_item;
DROP TABLE IF EXISTS order_sales;
DROP TABLE IF EXISTS pengeluaran;
ALTER TABLE penjualan
    DROP INDEX uq_penjualan_idem,
    DROP INDEX idx_penjualan_status,
    DROP COLUMN status, DROP COLUMN terminal, DROP COLUMN bon_hari, DROP COLUMN kasir_bayar_id,
    DROP COLUMN dibayar_at, DROP COLUMN idem_key, DROP COLUMN batal_alasan;
