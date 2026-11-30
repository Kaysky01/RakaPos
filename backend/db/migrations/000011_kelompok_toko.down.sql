ALTER TABLE users DROP INDEX uq_users_username, ADD UNIQUE KEY uq_users_username (store_id, username);
ALTER TABLE users DROP INDEX idx_users_store;

ALTER TABLE stok_masuk DROP FOREIGN KEY fk_stok_store;
ALTER TABLE stok_masuk DROP INDEX idx_stok_toko, DROP COLUMN store_id;

ALTER TABLE stores DROP FOREIGN KEY fk_stores_kelompok;
ALTER TABLE stores DROP INDEX idx_stores_kelompok, DROP COLUMN kelompok_id, DROP COLUMN tipe;
DROP TABLE kelompok_toko;
