-- Sinkron balik: transaksi offline dari server lokal diputar ulang di server online.

-- Item antrian yang sudah diterima server online (kirim ulang item yang sama = jawaban yang sama, tidak dobel).
CREATE TABLE sinkron_terima (
    server_lokal_id CHAR(36) NOT NULL,
    antrian_id BIGINT NOT NULL,
    store_id CHAR(36) NOT NULL,
    rute VARCHAR(120) NOT NULL,
    status_http INT NOT NULL,
    respons MEDIUMTEXT NULL,
    created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (server_lokal_id, antrian_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Transaksi offline yang ditolak server online (mis. bon sudah lunas, akses dicabut): menunggu keputusan
-- pemilik / admin toko (coba lagi atau lewati).
CREATE TABLE sinkron_masalah (
    id CHAR(36) NOT NULL PRIMARY KEY,
    store_id CHAR(36) NOT NULL,
    server_lokal_id CHAR(36) NOT NULL,
    antrian_id BIGINT NOT NULL,
    rute VARCHAR(120) NOT NULL,
    url VARCHAR(500) NOT NULL,
    body MEDIUMTEXT NULL,
    respons_lokal MEDIUMTEXT NULL,
    user_id CHAR(36) NOT NULL,
    user_nama VARCHAR(150) NOT NULL DEFAULT '',
    perangkat VARCHAR(100) NOT NULL DEFAULT '',
    waktu_offline DATETIME(3) NOT NULL,
    alasan TEXT NOT NULL,
    status ENUM('menunggu', 'berhasil', 'dilewati') NOT NULL DEFAULT 'menunggu',
    diputus_oleh CHAR(36) NULL,
    diputus_at DATETIME NULL,
    created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    UNIQUE KEY uq_sinkron_masalah (server_lokal_id, antrian_id),
    KEY idx_sinkron_masalah_toko (store_id, status)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Penjualan offline yang melebihi stok online: tetap dicatat (barang sudah keluar), stok jadi minus, ditandai
-- untuk dicek (stok opname).
CREATE TABLE stok_minus (
    id CHAR(36) NOT NULL PRIMARY KEY,
    store_id CHAR(36) NOT NULL,
    produk_merk_id CHAR(36) NOT NULL,
    penjualan_id CHAR(36) NOT NULL,
    qty INT NOT NULL,
    created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    selesai_at DATETIME NULL,
    selesai_oleh CHAR(36) NULL,
    KEY idx_stok_minus_toko (store_id, selesai_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Server lokal: pasangan ID lokal -> ID online (nota/customer yang dibuat offline lalu dipakai transaksi berikutnya).
CREATE TABLE antrian_peta (
    lokal VARCHAR(80) NOT NULL PRIMARY KEY,
    online VARCHAR(80) NOT NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
