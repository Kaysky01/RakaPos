-- Stok ideal kelompok merk bisa dihitung otomatis seperti stok ideal merk.
-- Kelompok lama yang stok idealnya masih 0 dianggap otomatis; yang sudah diisi tetap manual.
ALTER TABLE kelompok_merk ADD COLUMN stok_ideal_otomatis TINYINT(1) NOT NULL DEFAULT 1;
UPDATE kelompok_merk SET stok_ideal_otomatis = (stok_ideal = 0);
