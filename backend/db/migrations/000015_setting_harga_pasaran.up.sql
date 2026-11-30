-- Setting harga pasaran otomatis: harga pasaran merk "otomatis" = rata-rata harga jual dalam periode ini.
-- Sebelumnya periode ikut setting stok ideal; toko yang belum menyimpan setting ini tetap memakai periode itu.
CREATE TABLE setting_harga_pasaran (
    store_id CHAR(36) NOT NULL PRIMARY KEY,
    periode_bulan INT NOT NULL DEFAULT 3,
    terakhir_dihitung DATETIME NULL,
    CONSTRAINT fk_setting_hp_store FOREIGN KEY (store_id) REFERENCES stores(id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
