-- Multi toko: satu pemilik, akun bisa diberi akses ke beberapa toko dengan panel berbeda per toko.
-- Pemilik boleh semua toko & semua panel tanpa perlu baris akses.
ALTER TABLE users ADD COLUMN pemilik TINYINT(1) NOT NULL DEFAULT 0 AFTER role;

-- Toko yang boleh dibuka akun. peran = template awal panel (admin/kasir/penjualan) atau 'khusus' bila diubah manual.
CREATE TABLE akses_toko (
    user_id CHAR(36) NOT NULL,
    store_id CHAR(36) NOT NULL,
    peran ENUM('admin', 'kasir', 'penjualan', 'khusus') NOT NULL,
    created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (user_id, store_id),
    KEY idx_akses_toko_store (store_id),
    CONSTRAINT fk_akses_toko_user FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE,
    CONSTRAINT fk_akses_toko_store FOREIGN KEY (store_id) REFERENCES stores(id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Panel (menu/fitur) yang boleh dibuka akun di toko tersebut. Daftar panel: internal/auth/panel.go.
CREATE TABLE akses_panel (
    user_id CHAR(36) NOT NULL,
    store_id CHAR(36) NOT NULL,
    panel VARCHAR(30) NOT NULL,
    PRIMARY KEY (user_id, store_id, panel),
    CONSTRAINT fk_akses_panel_toko FOREIGN KEY (user_id, store_id)
        REFERENCES akses_toko (user_id, store_id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Akun lama: akses ke tokonya sendiri dengan panel sesuai peran lamanya, jadi tidak ada yang terkunci.
INSERT INTO akses_toko (user_id, store_id, peran)
SELECT id, store_id, role FROM users WHERE deleted_at IS NULL;

-- Template panel per peran (harus sama dengan PanelPeran di internal/auth/panel.go).
INSERT INTO akses_panel (user_id, store_id, panel)
SELECT a.user_id, a.store_id, t.panel
FROM akses_toko a
JOIN (
    SELECT 'admin' AS peran, 'penjualan' AS panel
    UNION ALL SELECT 'admin', 'kasir'
    UNION ALL SELECT 'admin', 'laporan'
    UNION ALL SELECT 'admin', 'pembukuan'
    UNION ALL SELECT 'admin', 'transaksi'
    UNION ALL SELECT 'admin', 'hutang_customer'
    UNION ALL SELECT 'admin', 'katalog'
    UNION ALL SELECT 'admin', 'order'
    UNION ALL SELECT 'admin', 'nota_sales'
    UNION ALL SELECT 'admin', 'antar_toko'
    UNION ALL SELECT 'admin', 'karyawan'
    UNION ALL SELECT 'admin', 'pengaturan'
    UNION ALL SELECT 'admin', 'kelola_akun'
    UNION ALL SELECT 'kasir', 'kasir'
    UNION ALL SELECT 'penjualan', 'penjualan'
) t ON t.peran = a.peran;

-- Admin toko pusat menjadi pemilik (akses seluruh toko).
UPDATE users u JOIN stores s ON s.id = u.store_id
SET u.pemilik = 1
WHERE u.role = 'admin' AND s.tipe = 'pusat' AND u.deleted_at IS NULL;
