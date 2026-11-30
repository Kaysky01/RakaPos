-- Setting Nama (PDF hal. 18-19)
CREATE TABLE nama_produk (
    id CHAR(36) NOT NULL PRIMARY KEY,
    store_id CHAR(36) NOT NULL,
    nama VARCHAR(150) NOT NULL,
    kode_barcode VARCHAR(30) NOT NULL,
    kata_kunci TEXT,
    UNIQUE KEY uq_nama_produk (store_id, nama),
    CONSTRAINT fk_nama_produk_store FOREIGN KEY (store_id) REFERENCES stores(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE mobil (
    id CHAR(36) NOT NULL PRIMARY KEY,
    store_id CHAR(36) NOT NULL,
    nama VARCHAR(150) NOT NULL,
    nama_layar VARCHAR(60) NOT NULL,
    nama_barcode VARCHAR(30) NOT NULL,
    UNIQUE KEY uq_mobil (store_id, nama),
    CONSTRAINT fk_mobil_store FOREIGN KEY (store_id) REFERENCES stores(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE merk (
    id CHAR(36) NOT NULL PRIMARY KEY,
    store_id CHAR(36) NOT NULL,
    nama VARCHAR(100) NOT NULL,
    kode_barcode VARCHAR(30) NOT NULL,
    UNIQUE KEY uq_merk (store_id, nama),
    CONSTRAINT fk_merk_store FOREIGN KEY (store_id) REFERENCES stores(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE sales (
    id CHAR(36) NOT NULL PRIMARY KEY,
    store_id CHAR(36) NOT NULL,
    nama VARCHAR(150) NOT NULL,
    kode_barcode VARCHAR(30) NOT NULL,
    UNIQUE KEY uq_sales (store_id, nama),
    CONSTRAINT fk_sales_store FOREIGN KEY (store_id) REFERENCES stores(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE rak (
    id CHAR(36) NOT NULL PRIMARY KEY,
    store_id CHAR(36) NOT NULL,
    kode VARCHAR(20) NOT NULL,
    UNIQUE KEY uq_rak (store_id, kode),
    CONSTRAINT fk_rak_store FOREIGN KEY (store_id) REFERENCES stores(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Produk = nama barang + daftar mobil (PDF hal. 20)
CREATE TABLE produk (
    id CHAR(36) NOT NULL PRIMARY KEY,
    store_id CHAR(36) NOT NULL,
    nama_produk_id CHAR(36) NOT NULL,
    note TEXT,
    created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    KEY idx_produk_store (store_id),
    CONSTRAINT fk_produk_store FOREIGN KEY (store_id) REFERENCES stores(id),
    CONSTRAINT fk_produk_nama FOREIGN KEY (nama_produk_id) REFERENCES nama_produk(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE produk_mobil (
    id CHAR(36) NOT NULL PRIMARY KEY,
    produk_id CHAR(36) NOT NULL,
    mobil_id CHAR(36) NOT NULL,
    tahun_dari SMALLINT NULL,
    tahun_sampai SMALLINT NULL,
    tipe VARCHAR(30) NULL,
    urutan INT NOT NULL DEFAULT 0,
    CONSTRAINT fk_pm_produk FOREIGN KEY (produk_id) REFERENCES produk(id) ON DELETE CASCADE,
    CONSTRAINT fk_pm_mobil FOREIGN KEY (mobil_id) REFERENCES mobil(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Kelompok merk: beberapa merk berbagi satu stok ideal (PDF hal. 22-24)
CREATE TABLE kelompok_merk (
    id CHAR(36) NOT NULL PRIMARY KEY,
    produk_id CHAR(36) NOT NULL,
    nama VARCHAR(100) NOT NULL,
    stok_ideal INT NOT NULL DEFAULT 0,
    CONSTRAINT fk_kelompok_produk FOREIGN KEY (produk_id) REFERENCES produk(id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE produk_merk (
    id CHAR(36) NOT NULL PRIMARY KEY,
    produk_id CHAR(36) NOT NULL,
    merk_id CHAR(36) NOT NULL,
    kelompok_id CHAR(36) NULL,
    harga_pasaran BIGINT NOT NULL DEFAULT 0,
    harga_pasaran_tanggal DATE NULL,
    harga_pasaran_otomatis TINYINT(1) NOT NULL DEFAULT 0,
    harga_bengkel BIGINT NOT NULL DEFAULT 0,
    stok_ideal INT NOT NULL DEFAULT 0,
    stok_ideal_otomatis TINYINT(1) NOT NULL DEFAULT 1,
    sku VARCHAR(50) NULL,
    rak VARCHAR(50) NULL,
    created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    UNIQUE KEY uq_produk_merk (produk_id, merk_id),
    KEY idx_produk_merk_sku (sku),
    CONSTRAINT fk_pmk_produk FOREIGN KEY (produk_id) REFERENCES produk(id) ON DELETE CASCADE,
    CONSTRAINT fk_pmk_merk FOREIGN KEY (merk_id) REFERENCES merk(id),
    CONSTRAINT fk_pmk_kelompok FOREIGN KEY (kelompok_id) REFERENCES kelompok_merk(id) ON DELETE SET NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Batch stok masuk per sales; stok merk = SUM(sisa) (PDF hal. 21, 25)
CREATE TABLE stok_masuk (
    id CHAR(36) NOT NULL PRIMARY KEY,
    produk_merk_id CHAR(36) NOT NULL,
    sales_id CHAR(36) NULL,
    harga_modal BIGINT NOT NULL,
    jumlah INT NOT NULL,
    sisa INT NOT NULL,
    tanggal_masuk DATE NOT NULL,
    barcode VARCHAR(60) NOT NULL,
    rak VARCHAR(50) NULL,
    created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    KEY idx_stok_barcode (barcode),
    KEY idx_stok_fifo (produk_merk_id, tanggal_masuk, created_at),
    CONSTRAINT fk_stok_pmk FOREIGN KEY (produk_merk_id) REFERENCES produk_merk(id) ON DELETE CASCADE,
    CONSTRAINT fk_stok_sales FOREIGN KEY (sales_id) REFERENCES sales(id) ON DELETE SET NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Setting stok ideal otomatis (PDF hal. 17)
CREATE TABLE setting_stok_ideal (
    store_id CHAR(36) NOT NULL PRIMARY KEY,
    periode_bulan INT NOT NULL DEFAULT 3,
    persen_cadangan INT NOT NULL DEFAULT 40,
    perbarui_bulan INT NOT NULL DEFAULT 1,
    terakhir_dihitung DATETIME NULL,
    CONSTRAINT fk_ssi_store FOREIGN KEY (store_id) REFERENCES stores(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Setting Kode: huruf pengganti angka untuk menyamarkan harga (PDF hal. 47)
CREATE TABLE kode_harga (
    store_id CHAR(36) NOT NULL,
    jenis ENUM('modal', 'pasaran') NOT NULL,
    huruf VARCHAR(5) NOT NULL,
    angka VARCHAR(3) NOT NULL,
    PRIMARY KEY (store_id, jenis, angka),
    CONSTRAINT fk_kode_store FOREIGN KEY (store_id) REFERENCES stores(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

INSERT INTO setting_stok_ideal (store_id) SELECT id FROM stores;

INSERT INTO kode_harga (store_id, jenis, huruf, angka)
SELECT s.id, 'modal', k.huruf, k.angka FROM stores s
CROSS JOIN (
    SELECT 'J' AS huruf, '0' AS angka UNION ALL SELECT 'K', '00' UNION ALL SELECT 'L', '000'
    UNION ALL SELECT 'A', '1' UNION ALL SELECT 'B', '2' UNION ALL SELECT 'C', '3'
    UNION ALL SELECT 'D', '4' UNION ALL SELECT 'E', '5' UNION ALL SELECT 'F', '6'
    UNION ALL SELECT 'G', '7' UNION ALL SELECT 'H', '8' UNION ALL SELECT 'I', '9'
) k;
