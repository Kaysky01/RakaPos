CREATE TABLE stores (
    id CHAR(36) NOT NULL PRIMARY KEY,
    kode VARCHAR(20) NOT NULL UNIQUE,
    nama VARCHAR(150) NOT NULL,
    alamat TEXT,
    telp VARCHAR(30),
    created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE users (
    id CHAR(36) NOT NULL PRIMARY KEY,
    store_id CHAR(36) NOT NULL,
    nama VARCHAR(150) NOT NULL,
    username VARCHAR(100) NOT NULL,
    password VARCHAR(255) NOT NULL,
    role ENUM('owner', 'karyawan') NOT NULL DEFAULT 'karyawan',
    is_active TINYINT(1) NOT NULL DEFAULT 1,
    created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    deleted_at DATETIME NULL,
    UNIQUE KEY uq_users_username (store_id, username),
    CONSTRAINT fk_users_store FOREIGN KEY (store_id) REFERENCES stores(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

INSERT INTO stores (id, kode, nama) VALUES
('00000000-0000-0000-0000-000000000001', 'UTAMA', 'Toko Utama');

-- password awal: admin123 (ganti setelah login pertama)
INSERT INTO users (id, store_id, nama, username, password, role) VALUES
('00000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000001', 'Owner', 'admin',
 '$2a$10$c4gpo7d7tqQWa7LiUD3tFurrAzeb8C2Q4GJKXLpI/Q5UZGUIuzOmy', 'owner');
