-- Waktu (tanggal + jam) terakhir harga pasaran diubah: harga pasaran umum, per mobil, dan harga pasaran lainnya.
-- NULL = belum pernah diubah sejak kolom ini ada (tampil tanggal lama saja).
ALTER TABLE produk_merk ADD COLUMN harga_pasaran_diubah DATETIME NULL AFTER harga_pasaran_tanggal;
ALTER TABLE produk_merk_harga_mobil ADD COLUMN diubah DATETIME NULL AFTER harga;
ALTER TABLE produk_merk_harga_lain ADD COLUMN diubah DATETIME NULL AFTER urutan;
-- Data lama: baris harga per mobil / lainnya selalu ditulis ulang saat disimpan, jadi sinkron_at = waktu terakhir disimpan.
UPDATE produk_merk_harga_mobil SET diubah = sinkron_at WHERE diubah IS NULL;
UPDATE produk_merk_harga_lain SET diubah = sinkron_at WHERE diubah IS NULL;
