-- Poin karyawan: 1 poin tiap kelipatan nominal penjualan (dihitung dari penjualan.kasir_id, tanpa tabel transaksi poin).
ALTER TABLE stores ADD COLUMN poin_per_nominal BIGINT NOT NULL DEFAULT 100000;
