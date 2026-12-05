-- Server lokal: transaksi yang dibuat saat offline (internet mati), urut waktu. Dikirim ke server online
-- setelah tersambung lagi (sinkron balik). Selama masih ada yang belum terkirim, server lokal tidak menarik
-- data dari server online supaya transaksi offline tidak tertimpa.
CREATE TABLE antrian_offline (
    id BIGINT NOT NULL AUTO_INCREMENT PRIMARY KEY,
    metode VARCHAR(10) NOT NULL,
    rute VARCHAR(120) NOT NULL,       -- pola route, mis. POST /api/v1/kasir/:id/bayar
    url VARCHAR(500) NOT NULL,        -- path sebenarnya, mis. /api/v1/kasir/<id>/bayar
    body MEDIUMTEXT NULL,
    respons MEDIUMTEXT NULL,
    store_id CHAR(36) NOT NULL,
    user_id CHAR(36) NOT NULL,
    user_nama VARCHAR(150) NOT NULL DEFAULT '',
    perangkat VARCHAR(100) NOT NULL DEFAULT '',
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
    terkirim_at DATETIME NULL,
    gagal TEXT NULL,
    KEY idx_antrian_kirim (terkirim_at, id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
