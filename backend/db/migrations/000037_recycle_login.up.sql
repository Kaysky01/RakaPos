-- Pengaturan Umum (PDF hal. 61/72): Recycle bin & History login akun.

-- Recycle bin untuk data yang dihapus permanen (produk, merk produk, master katalog): potret baris yang dihapus
-- beserta semua baris turunannya (ON DELETE CASCADE) dan rujukan yang dikosongkan (ON DELETE SET NULL), supaya
-- bisa dipulihkan utuh. Data yang dihapus lunak (nota, customer, karyawan) dibaca langsung dari tabelnya.
CREATE TABLE recycle_bin (
    id CHAR(36) NOT NULL PRIMARY KEY,
    store_id CHAR(36) NOT NULL,
    jenis VARCHAR(40) NOT NULL,
    judul VARCHAR(200) NOT NULL,
    tabel VARCHAR(64) NOT NULL,
    baris_id VARCHAR(80) NOT NULL,
    data LONGTEXT NOT NULL,
    user_id CHAR(36) NULL,
    user_nama VARCHAR(150) NOT NULL DEFAULT '',
    created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    KEY idx_recycle_toko (store_id, created_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- History login: setiap percobaan login (berhasil / gagal).
CREATE TABLE login_log (
    id BIGINT NOT NULL AUTO_INCREMENT PRIMARY KEY,
    user_id CHAR(36) NULL,
    username VARCHAR(100) NOT NULL,
    nama VARCHAR(150) NULL,
    store_id CHAR(36) NULL,
    aplikasi VARCHAR(20) NOT NULL DEFAULT '',
    perangkat VARCHAR(100) NOT NULL DEFAULT '',
    ip VARCHAR(64) NOT NULL DEFAULT '',
    berhasil TINYINT(1) NOT NULL,
    keterangan VARCHAR(150) NOT NULL DEFAULT '',
    created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    KEY idx_login_toko (store_id, created_at),
    KEY idx_login_user (user_id, created_at),
    KEY idx_login_waktu (created_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
