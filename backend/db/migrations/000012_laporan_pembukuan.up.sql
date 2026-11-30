-- Menu Laporan & Pembukuan (PDF "LAPORAN terbaru raka").

-- Gaji karyawan: dasar "Sisa Gaji" di popup Bon / Ambil Gaji Bulanan, dan nominal Uang Harian bawaan.
ALTER TABLE users
    ADD COLUMN gaji_bulanan BIGINT NOT NULL DEFAULT 0,
    ADD COLUMN uang_harian BIGINT NOT NULL DEFAULT 0;

-- Harga pasaran per satuan saat barang dijual, untuk kolom "Nilai jika berdasarkan harga pasaran".
-- Penjualan lama diisi harga pasaran saat ini (riwayatnya tidak tersimpan).
ALTER TABLE penjualan_item ADD COLUMN harga_pasaran BIGINT NULL;
UPDATE penjualan_item pi JOIN produk_merk pm ON pm.id = pi.produk_merk_id
SET pi.harga_pasaran = pm.harga_pasaran WHERE pm.harga_pasaran > 0;

-- Daftar hadir dari popup Uang Harian; dasar kolom "Jumlah Kehadiran" di Kinerja Karyawan.
CREATE TABLE kehadiran (
    id CHAR(36) NOT NULL PRIMARY KEY,
    store_id CHAR(36) NOT NULL,
    karyawan_id CHAR(36) NOT NULL,
    tanggal DATE NOT NULL,
    hadir TINYINT(1) NOT NULL,
    ijin VARCHAR(100) NULL,
    user_id CHAR(36) NOT NULL,
    created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    UNIQUE KEY uq_kehadiran (karyawan_id, tanggal),
    KEY idx_kehadiran_toko (store_id, tanggal),
    CONSTRAINT fk_kehadiran_store FOREIGN KEY (store_id) REFERENCES stores(id),
    CONSTRAINT fk_kehadiran_karyawan FOREIGN KEY (karyawan_id) REFERENCES users(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Pengeluaran Karyawan: uang harian, bon/hutang karyawan, ambil gaji bulanan.
CREATE TABLE pengeluaran_karyawan (
    id CHAR(36) NOT NULL PRIMARY KEY,
    store_id CHAR(36) NOT NULL,
    karyawan_id CHAR(36) NOT NULL,
    jenis ENUM('harian', 'bon', 'gaji') NOT NULL,
    jumlah BIGINT NOT NULL,
    metode ENUM('cash', 'transfer') NOT NULL,
    user_id CHAR(36) NOT NULL,
    created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    KEY idx_pk_waktu (store_id, created_at),
    KEY idx_pk_karyawan (karyawan_id, created_at),
    CONSTRAINT fk_pk_store FOREIGN KEY (store_id) REFERENCES stores(id),
    CONSTRAINT fk_pk_karyawan FOREIGN KEY (karyawan_id) REFERENCES users(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Pembayaran bon customer (menu Hutang Customer). Laporan membacanya sebagai "Pembayaran Bon".
CREATE TABLE bayar_bon (
    id CHAR(36) NOT NULL PRIMARY KEY,
    store_id CHAR(36) NOT NULL,
    penjualan_id CHAR(36) NOT NULL,
    jumlah BIGINT NOT NULL,
    metode ENUM('cash', 'transfer') NOT NULL,
    user_id CHAR(36) NOT NULL,
    created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    KEY idx_bayar_bon_waktu (store_id, created_at),
    CONSTRAINT fk_bb_store FOREIGN KEY (store_id) REFERENCES stores(id),
    CONSTRAINT fk_bb_penjualan FOREIGN KEY (penjualan_id) REFERENCES penjualan(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Retur barang customer (popup Retur Barang Customer). Nama/mobil/merk disalin seperti penjualan_item.
-- metode: uang dikembalikan cash/transfer, atau bon = memotong hutang customer.
CREATE TABLE retur_customer (
    id CHAR(36) NOT NULL PRIMARY KEY,
    store_id CHAR(36) NOT NULL,
    penjualan_id CHAR(36) NOT NULL,
    penjualan_item_id CHAR(36) NULL,
    produk_merk_id CHAR(36) NULL,
    nama_produk VARCHAR(150) NOT NULL,
    mobil VARCHAR(255) NOT NULL,
    merk VARCHAR(100) NOT NULL,
    qty INT NOT NULL,
    harga_satuan BIGINT NOT NULL,
    total BIGINT NOT NULL,
    modal_total BIGINT NOT NULL,
    metode ENUM('cash', 'transfer', 'bon') NOT NULL,
    user_id CHAR(36) NOT NULL,
    created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    KEY idx_retur_customer_waktu (store_id, created_at),
    CONSTRAINT fk_rc_store FOREIGN KEY (store_id) REFERENCES stores(id),
    CONSTRAINT fk_rc_penjualan FOREIGN KEY (penjualan_id) REFERENCES penjualan(id),
    CONSTRAINT fk_rc_item FOREIGN KEY (penjualan_item_id) REFERENCES penjualan_item(id) ON DELETE SET NULL,
    CONSTRAINT fk_rc_pmk FOREIGN KEY (produk_merk_id) REFERENCES produk_merk(id) ON DELETE SET NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- "Kirim Saldo ke Toko Pusat / Pemilik" dari Pembukuan; dikonfirmasi di Laporan.
-- Saldo kas langsung berkurang saat dikirim (uang sudah keluar dari laci/rekening toko).
CREATE TABLE penarikan_saldo (
    id CHAR(36) NOT NULL PRIMARY KEY,
    store_id CHAR(36) NOT NULL,
    jumlah BIGINT NOT NULL,
    metode ENUM('cash', 'transfer') NOT NULL,
    rekening VARCHAR(100) NULL,
    atas_nama VARCHAR(100) NOT NULL,
    status ENUM('menunggu', 'diterima') NOT NULL DEFAULT 'menunggu',
    user_id CHAR(36) NOT NULL,
    diterima_oleh CHAR(36) NULL,
    diterima_at DATETIME NULL,
    created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    KEY idx_penarikan_toko (store_id, status, created_at),
    CONSTRAINT fk_ps_store FOREIGN KEY (store_id) REFERENCES stores(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
