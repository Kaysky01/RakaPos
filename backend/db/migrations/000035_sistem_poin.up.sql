-- Setting sistem point karyawan (PDF hal. 62–63).
-- poin_aturan: setelan yang berlaku mulai tanggal tertentu; nota memakai aturan terakhir yang mulai <= tanggal nota,
-- jadi mengganti rumus tidak mengubah point bulan-bulan sebelumnya. Belum ada aturan = rumus lama
-- (1 point tiap poin_per_nominal penjualan).
CREATE TABLE poin_aturan (
    id CHAR(36) NOT NULL PRIMARY KEY,
    store_id CHAR(36) NOT NULL,
    mulai DATE NOT NULL,
    setelan JSON NOT NULL,
    user_id CHAR(36) NULL,
    created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    UNIQUE KEY uq_poin_aturan (store_id, mulai),
    CONSTRAINT fk_poin_aturan_store FOREIGN KEY (store_id) REFERENCES stores(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- "Simpan Perhitungan": rumus tersimpan (Perhitungan A / B / C) yang bisa dipilih lagi.
CREATE TABLE poin_perhitungan (
    id CHAR(36) NOT NULL PRIMARY KEY,
    store_id CHAR(36) NOT NULL,
    nama VARCHAR(60) NOT NULL,
    setelan JSON NOT NULL,
    updated_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    UNIQUE KEY uq_poin_perhitungan (store_id, nama),
    CONSTRAINT fk_poin_perhitungan_store FOREIGN KEY (store_id) REFERENCES stores(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

ALTER TABLE stores
    ADD COLUMN poin_aktif TINYINT(1) NOT NULL DEFAULT 1,
    ADD COLUMN poin_tampil_karyawan TINYINT(1) NOT NULL DEFAULT 1,
    ADD COLUMN poin_tampil_toko TINYINT(1) NOT NULL DEFAULT 1;
