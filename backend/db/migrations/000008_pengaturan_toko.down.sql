DROP TABLE IF EXISTS iklan;
ALTER TABLE stores
    DROP COLUMN logo,
    DROP COLUMN logo_tipe,
    DROP COLUMN logo_versi,
    DROP COLUMN sembunyikan_modal;
