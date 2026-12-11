-- Setting Kode (PDF hal. 54) "Pembulatan Tampilan Harga Modal": kode modal yang tampil dibulatkan ke atas per
-- rentang harga, mis. [{"dari":0,"sampai":20000,"bulat":500}]. Modal asli (laba) tidak berubah. NULL = tanpa pembulatan.
ALTER TABLE stores ADD COLUMN modal_pembulatan JSON NULL;
