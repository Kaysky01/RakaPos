-- Pengaturan Tampilan Penjualan (PDF hal. 61, 73): gambar layar pelanggan bagian atas / tengah (boleh video) /
-- bawah, banner di layar penjualan, lama tampil per gambar, dan modal ditutup bintang.
ALTER TABLE iklan
    MODIFY gambar LONGBLOB NOT NULL,
    ADD COLUMN posisi ENUM('atas', 'tengah', 'bawah', 'penjualan') NOT NULL DEFAULT 'tengah' AFTER store_id;
ALTER TABLE stores
    ADD COLUMN iklan_detik INT NOT NULL DEFAULT 30,
    ADD COLUMN modal_bintang TINYINT(1) NOT NULL DEFAULT 0;
