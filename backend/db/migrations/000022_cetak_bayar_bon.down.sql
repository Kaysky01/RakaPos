ALTER TABLE bayar_bon
    DROP INDEX idx_bayar_bon_cetak,
    DROP COLUMN cetak_token,
    DROP COLUMN dicetak_at,
    DROP COLUMN sisa_sesudah;
