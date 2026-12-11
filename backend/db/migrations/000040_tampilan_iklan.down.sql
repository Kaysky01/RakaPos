ALTER TABLE stores DROP COLUMN modal_bintang, DROP COLUMN iklan_detik;
DELETE FROM iklan WHERE posisi <> 'tengah' OR tipe LIKE 'video/%';
ALTER TABLE iklan DROP COLUMN posisi, MODIFY gambar MEDIUMBLOB NOT NULL;
