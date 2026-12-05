DROP TABLE kirim_toko_item;
DROP TABLE kirim_toko;
ALTER TABLE order_sales DROP FOREIGN KEY fk_order_untuk;
ALTER TABLE order_sales DROP COLUMN untuk_store_id;
