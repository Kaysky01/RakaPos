-- Setting harga pasaran otomatis (mockup popup "Setting Harga Pasaran Otomatis"):
-- update tiap N bulan (periode_bulan) + pembulatan bertingkat, mis. [{"dari":0,"sampai":20000,"bulat":500}, ...].
ALTER TABLE setting_harga_pasaran ADD COLUMN pembulatan JSON NULL;

-- Harga pasaran baru yang LEBIH RENDAH dari sebelumnya tidak langsung dipakai:
-- disimpan di sini sampai owner memilih per produk mana yang diupdate.
CREATE TABLE harga_pasaran_usulan (
    produk_merk_id CHAR(36) NOT NULL PRIMARY KEY,
    harga_lama BIGINT NOT NULL,
    harga_baru BIGINT NOT NULL,
    dibuat_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_hpu_produk_merk FOREIGN KEY (produk_merk_id) REFERENCES produk_merk(id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
