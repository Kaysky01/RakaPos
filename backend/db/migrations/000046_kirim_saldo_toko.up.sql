-- Kirim saldo ke toko pusat (PDF LAPORAN "Kiriman Saldo Toko B" / "Transfer Ke Toko Pusat"):
-- ke_store_id terisi = dikirim ke toko lain; setelah toko itu mengonfirmasi, jumlahnya masuk kas toko tujuan.
-- NULL = ke pemilik (seperti sebelumnya, dikonfirmasi di toko pengirim).
ALTER TABLE penarikan_saldo
    ADD COLUMN ke_store_id CHAR(36) NULL AFTER atas_nama,
    ADD KEY idx_penarikan_ke (ke_store_id, status, diterima_at),
    ADD CONSTRAINT fk_ps_ke_store FOREIGN KEY (ke_store_id) REFERENCES stores(id);
