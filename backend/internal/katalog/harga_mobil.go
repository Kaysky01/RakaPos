package katalog

import (
	"context"
	"database/sql"
	"strings"

	"github.com/rakapos/backend/internal/api"
)

// HargaMobil: harga satu merk untuk satu mobil di daftar mobil produknya.
type HargaMobil struct {
	MobilID string `json:"mobil_id"`
	Mobil   string `json:"mobil"`
	Harga   int64  `json:"harga"`
	// Diubah: waktu (tanggal + jam) harga ini terakhir diubah; null = data lama sebelum dicatat.
	Diubah *string `json:"diubah"`
}

type hargaMobilBody struct {
	MobilID string `json:"mobil_id"`
	Harga   int64  `json:"harga"`
}

type rowsQuerier interface {
	QueryContext(ctx context.Context, query string, args ...any) (*sql.Rows, error)
}

// LoadHargaMobil: harga per mobil per produk_merk, urut sesuai daftar mobil produk.
// Mobil yang sudah dikeluarkan dari daftar mobil produk tidak ikut (harganya tetap tersimpan
// dan muncul lagi kalau mobilnya ditambahkan kembali). where memakai alias pm = produk_merk.
func LoadHargaMobil(ctx context.Context, q rowsQuerier, where string, args ...any) (map[string][]HargaMobil, error) {
	rows, err := q.QueryContext(ctx, `
		SELECT hm.produk_merk_id, hm.mobil_id, COALESCE(NULLIF(mo.nama_layar, ''), mo.nama), hm.harga, hm.diubah
		FROM produk_merk_harga_mobil hm
		JOIN produk_merk pm ON pm.id = hm.produk_merk_id
		JOIN mobil mo ON mo.id = hm.mobil_id
		JOIN (SELECT produk_id, mobil_id, MIN(urutan) AS urutan FROM produk_mobil GROUP BY produk_id, mobil_id) x
		  ON x.produk_id = pm.produk_id AND x.mobil_id = hm.mobil_id
		WHERE `+where+`
		ORDER BY hm.produk_merk_id, x.urutan`, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := map[string][]HargaMobil{}
	for rows.Next() {
		var pmID string
		var h HargaMobil
		var diubah sql.NullTime
		if err := rows.Scan(&pmID, &h.MobilID, &h.Mobil, &h.Harga, &diubah); err != nil {
			return nil, err
		}
		h.Diubah = nullWaktu(diubah)
		out[pmID] = append(out[pmID], h)
	}
	return out, rows.Err()
}

// HargaMobilByIDs: LoadHargaMobil untuk sekumpulan produk_merk (dipakai kasir).
func HargaMobilByIDs(ctx context.Context, q rowsQuerier, pmIDs []string) (map[string][]HargaMobil, error) {
	if len(pmIDs) == 0 {
		return map[string][]HargaMobil{}, nil
	}
	args := make([]any, len(pmIDs))
	for i, id := range pmIDs {
		args[i] = id
	}
	return LoadHargaMobil(ctx, q, "pm.id IN (?"+strings.Repeat(", ?", len(pmIDs)-1)+")", args...)
}

// simpanHargaMobil mengganti seluruh harga per mobil sebuah merk. Harga 0 = tidak diatur (dihapus).
// Mobil harus ada di daftar mobil produk.
// Waktu ubah harga yang tidak berubah tetap dipertahankan.
func simpanHargaMobil(ctx context.Context, tx *sql.Tx, produkID, pmID string, list []hargaMobilBody) error {
	lama, err := waktuHargaLama(ctx, tx, `SELECT mobil_id, harga, diubah FROM produk_merk_harga_mobil WHERE produk_merk_id = ?`, pmID)
	if err != nil {
		return err
	}
	if _, err := tx.ExecContext(ctx, `DELETE FROM produk_merk_harga_mobil WHERE produk_merk_id = ?`, pmID); err != nil {
		return err
	}
	for _, h := range list {
		if h.Harga < 0 {
			return api.BadRequest("Harga per mobil tidak boleh negatif")
		}
		if h.Harga == 0 {
			continue
		}
		if !ada(ctx, tx, `SELECT COUNT(*) FROM produk_mobil WHERE produk_id = ? AND mobil_id = ?`, produkID, h.MobilID) {
			return api.BadRequest("Mobil tidak ada di daftar mobil produk ini")
		}
		if _, err := tx.ExecContext(ctx, `
			INSERT INTO produk_merk_harga_mobil (produk_merk_id, mobil_id, harga, diubah) VALUES (?, ?, ?, COALESCE(?, NOW()))
			ON DUPLICATE KEY UPDATE harga = VALUES(harga), diubah = VALUES(diubah)`,
			pmID, h.MobilID, h.Harga, lama.tetap(h.MobilID, h.Harga)); err != nil {
			return err
		}
	}
	return nil
}

// hargaLama: harga & waktu ubah sebelum disimpan ulang (kunci = mobil_id / nama harga lainnya).
type hargaLama map[string]struct {
	harga  int64
	diubah sql.NullTime
}

// tetap: waktu ubah lama kalau harganya sama (nil = harga baru/berubah → NOW()).
func (l hargaLama) tetap(kunci string, harga int64) any {
	if o, ok := l[kunci]; ok && o.harga == harga && o.diubah.Valid {
		return o.diubah.Time
	}
	return nil
}

func waktuHargaLama(ctx context.Context, tx *sql.Tx, q string, pmID string) (hargaLama, error) {
	rows, err := tx.QueryContext(ctx, q, pmID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := hargaLama{}
	for rows.Next() {
		var k string
		var v struct {
			harga  int64
			diubah sql.NullTime
		}
		if err := rows.Scan(&k, &v.harga, &v.diubah); err != nil {
			return nil, err
		}
		out[k] = v
	}
	return out, rows.Err()
}
