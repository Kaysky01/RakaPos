-- Riwayat perubahan data: siapa mengubah apa, kapan, dari komputer mana, nilai lama -> baru.
-- Satu baris per kolom yang berubah (supaya nanti sinkron offline bisa mendeteksi bentrok per kolom);
-- hapus data = satu baris berisi isi data sebelum dihapus. Sengaja tanpa foreign key: riwayat tetap ada
-- walaupun data/akun/toko asalnya dihapus.
CREATE TABLE riwayat_ubah (
    id BIGINT NOT NULL AUTO_INCREMENT PRIMARY KEY,
    grup CHAR(36) NOT NULL,            -- satu aksi user (satu simpan) = satu grup
    store_id CHAR(36) NOT NULL,        -- toko yang sedang dibuka saat mengubah
    jenis VARCHAR(40) NOT NULL,        -- jenis data untuk tampilan: Produk, Merk produk, Customer, ...
    tabel VARCHAR(40) NOT NULL,
    baris_id VARCHAR(80) NOT NULL,
    judul VARCHAR(200) NOT NULL DEFAULT '',
    aksi ENUM('ubah', 'hapus') NOT NULL,
    kolom VARCHAR(80) NOT NULL DEFAULT '',
    label_kolom VARCHAR(80) NOT NULL DEFAULT '',
    nilai_lama TEXT NULL,
    nilai_baru TEXT NULL,
    user_id CHAR(36) NOT NULL,
    user_nama VARCHAR(150) NOT NULL,
    perangkat VARCHAR(100) NOT NULL DEFAULT '',
    sumber ENUM('online', 'offline') NOT NULL DEFAULT 'online',
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
    KEY idx_riwayat_toko (store_id, created_at),
    KEY idx_riwayat_waktu (created_at),
    KEY idx_riwayat_baris (tabel, baris_id, created_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
