-- Bayar bon dari layar penjualan masuk antrian kasir per komputer (Enter di kasir = disahkan / dicetak).
ALTER TABLE bayar_bon ADD COLUMN terminal VARCHAR(20) NULL AFTER user_id;
