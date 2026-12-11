-- Daftar Karyawan (PDF hal. 57–59). Karyawan tetap disimpan di tabel users supaya uang harian, bon, gaji,
-- kehadiran, dan point yang sudah tercatat tetap tersambung. Karyawan tanpa akun login (mis. mekanik):
-- username & password NULL → tidak bisa login dan tidak tampil di Setting Daftar Akun. Akun bisa dibuat belakangan.
ALTER TABLE users
    MODIFY username VARCHAR(100) NULL,
    MODIFY password VARCHAR(255) NULL,
    ADD COLUMN pekerjaan VARCHAR(60) NULL,
    ADD COLUMN telp VARCHAR(30) NULL,
    ADD COLUMN alamat VARCHAR(255) NULL,
    ADD COLUMN tanggal_masuk DATE NULL,
    -- 1 point = Rp sekian (nilai uang point karyawan ini).
    ADD COLUMN nilai_poin BIGINT NOT NULL DEFAULT 0,
    -- "Edit gaji dihitung mulai tanggal": gaji baru berlaku mulai gaji_baru_mulai; bulan peralihan dihitung
    -- sebanding jumlah hari.
    ADD COLUMN gaji_baru BIGINT NULL,
    ADD COLUMN gaji_baru_mulai DATE NULL;

-- Tidak hadir yang dicentang "Potong Gaji" memotong sisa gaji bulan itu sebesar gaji bulanan ÷ 30.
ALTER TABLE kehadiran ADD COLUMN potong_gaji TINYINT(1) NOT NULL DEFAULT 0;
