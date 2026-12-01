-- Struk pembayaran bon dicetak di komputer kasir walau dibayar dari layar penjualan: komputer kasir mengambil
-- pembayaran yang belum dicetak (dicetak_at NULL) lewat GET /kasir/cetak-bon. cetak_token menandai siapa yang
-- mengambil supaya satu struk tidak tercetak dua kali. sisa_sesudah = sisa hutang tepat setelah pembayaran ini.
ALTER TABLE bayar_bon
    ADD COLUMN sisa_sesudah BIGINT NULL,
    ADD COLUMN dicetak_at DATETIME NULL,
    ADD COLUMN cetak_token CHAR(36) NULL,
    ADD KEY idx_bayar_bon_cetak (store_id, dicetak_at);

-- Pembayaran lama dianggap sudah dicetak.
UPDATE bayar_bon SET dicetak_at = created_at;
