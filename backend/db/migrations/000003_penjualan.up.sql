CREATE TABLE customer (
    id CHAR(36) NOT NULL PRIMARY KEY,
    store_id CHAR(36) NOT NULL,
    nama VARCHAR(150) NOT NULL,
    no_member VARCHAR(20) NOT NULL,
    alamat TEXT,
    telp VARCHAR(30),
    catatan TEXT,
    created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    deleted_at DATETIME NULL,
    UNIQUE KEY uq_customer_member (store_id, no_member),
    CONSTRAINT fk_customer_store FOREIGN KEY (store_id) REFERENCES stores(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Satu nota penjualan (PDF hal. 1, 12)
CREATE TABLE penjualan (
    id CHAR(36) NOT NULL PRIMARY KEY,
    store_id CHAR(36) NOT NULL,
    no_nota VARCHAR(30) NOT NULL,
    kasir_id CHAR(36) NOT NULL,
    customer_id CHAR(36) NULL,
    metode ENUM('cash', 'transfer', 'bon') NOT NULL,
    jatuh_tempo DATE NULL,
    subtotal BIGINT NOT NULL,
    jasa BIGINT NOT NULL DEFAULT 0,
    jasa_keterangan VARCHAR(255) NULL,
    total BIGINT NOT NULL,
    bayar BIGINT NOT NULL DEFAULT 0,
    kembalian BIGINT NOT NULL DEFAULT 0,
    sisa_hutang BIGINT NOT NULL DEFAULT 0,
    keterangan TEXT,
    created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    deleted_at DATETIME NULL,
    deleted_by CHAR(36) NULL,
    UNIQUE KEY uq_penjualan_nota (store_id, no_nota),
    KEY idx_penjualan_waktu (store_id, created_at),
    CONSTRAINT fk_penjualan_store FOREIGN KEY (store_id) REFERENCES stores(id),
    CONSTRAINT fk_penjualan_kasir FOREIGN KEY (kasir_id) REFERENCES users(id),
    CONSTRAINT fk_penjualan_customer FOREIGN KEY (customer_id) REFERENCES customer(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Nama/mobil/merk disalin saat jual supaya riwayat tetap utuh walau katalog diubah/dihapus
CREATE TABLE penjualan_item (
    id CHAR(36) NOT NULL PRIMARY KEY,
    penjualan_id CHAR(36) NOT NULL,
    produk_merk_id CHAR(36) NULL,
    nama_produk VARCHAR(150) NOT NULL,
    mobil VARCHAR(255) NOT NULL,
    merk VARCHAR(100) NOT NULL,
    barcode VARCHAR(60) NULL,
    qty INT NOT NULL,
    harga_satuan BIGINT NOT NULL,
    total BIGINT NOT NULL,
    modal_total BIGINT NOT NULL,
    deleted_at DATETIME NULL,
    KEY idx_item_penjualan (penjualan_id),
    KEY idx_item_pmk (produk_merk_id),
    CONSTRAINT fk_item_penjualan FOREIGN KEY (penjualan_id) REFERENCES penjualan(id) ON DELETE CASCADE,
    CONSTRAINT fk_item_pmk FOREIGN KEY (produk_merk_id) REFERENCES produk_merk(id) ON DELETE SET NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Batch stok yang terpakai per item (FIFO) — dipakai retur untuk mengembalikan ke batch asal
CREATE TABLE penjualan_item_stok (
    id CHAR(36) NOT NULL PRIMARY KEY,
    item_id CHAR(36) NOT NULL,
    stok_masuk_id CHAR(36) NULL,
    qty INT NOT NULL,
    harga_modal BIGINT NOT NULL,
    CONSTRAINT fk_pis_item FOREIGN KEY (item_id) REFERENCES penjualan_item(id) ON DELETE CASCADE,
    CONSTRAINT fk_pis_stok FOREIGN KEY (stok_masuk_id) REFERENCES stok_masuk(id) ON DELETE SET NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
