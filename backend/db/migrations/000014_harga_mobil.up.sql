-- Harga per mobil: satu merk bisa punya harga berbeda untuk tiap mobil di produknya
-- (mis. Kampas Rem IBK: Sigra Rp 60.000, Ayla Rp 65.000). Dipakai kasir sebagai acuan harga jual.
-- Kuncinya mobil_id (bukan produk_mobil.id) karena daftar mobil produk dibuat ulang setiap produk diedit.
CREATE TABLE produk_merk_harga_mobil (
    produk_merk_id CHAR(36) NOT NULL,
    mobil_id CHAR(36) NOT NULL,
    harga BIGINT NOT NULL,
    PRIMARY KEY (produk_merk_id, mobil_id),
    CONSTRAINT fk_pmhm_produk_merk FOREIGN KEY (produk_merk_id) REFERENCES produk_merk(id) ON DELETE CASCADE,
    CONSTRAINT fk_pmhm_mobil FOREIGN KEY (mobil_id) REFERENCES mobil(id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
