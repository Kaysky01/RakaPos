ALTER TABLE kehadiran DROP COLUMN potong_gaji;
UPDATE users SET username = CONCAT('karyawan#', LEFT(id, 8)), password = '' WHERE username IS NULL;
ALTER TABLE users
    DROP COLUMN gaji_baru_mulai, DROP COLUMN gaji_baru, DROP COLUMN nilai_poin, DROP COLUMN tanggal_masuk,
    DROP COLUMN alamat, DROP COLUMN telp, DROP COLUMN pekerjaan,
    MODIFY password VARCHAR(255) NOT NULL,
    MODIFY username VARCHAR(100) NOT NULL;
