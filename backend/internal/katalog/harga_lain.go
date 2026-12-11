package katalog

import (
	"context"
	"database/sql"
	"strings"

	"github.com/rakapos/backend/internal/api"
)

// HargaLain: harga pasaran tambahan bernama per merk (PDF hal. 31-32 "Tambah Pasaran": Bengkel / Grosir /
// Oper toko ...). Acuan harga jual kasir, tidak dipakai menghitung laba / point.
type HargaLain struct {
	Nama  string `json:"nama"`
	Harga int64  `json:"harga"`
	// Diubah: waktu (tanggal + jam) harga ini terakhir diubah; diabaikan saat disimpan.
	Diubah *string `json:"diubah,omitempty"`
}

// NamaBengkel: harga tambahan yang juga disalin ke kolom lama produk_merk.harga_bengkel.
const NamaBengkel = "Bengkel"

const maksHargaLain = 10

// LoadHargaLain: harga tambahan per produk_merk (urut sesuai isian). where memakai alias pm = produk_merk.
func LoadHargaLain(ctx context.Context, q rowsQuerier, where string, args ...any) (map[string][]HargaLain, error) {
	rows, err := q.QueryContext(ctx, `
		SELECT hl.produk_merk_id, hl.nama, hl.harga, hl.diubah
		FROM produk_merk_harga_lain hl
		JOIN produk_merk pm ON pm.id = hl.produk_merk_id
		WHERE `+where+`
		ORDER BY hl.produk_merk_id, hl.urutan, hl.nama`, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := map[string][]HargaLain{}
	for rows.Next() {
		var pmID string
		var h HargaLain
		var diubah sql.NullTime
		if err := rows.Scan(&pmID, &h.Nama, &h.Harga, &diubah); err != nil {
			return nil, err
		}
		h.Diubah = nullWaktu(diubah)
		out[pmID] = append(out[pmID], h)
	}
	return out, rows.Err()
}

// HargaLainByIDs: LoadHargaLain untuk sekumpulan produk_merk (dipakai layar penjualan).
func HargaLainByIDs(ctx context.Context, q rowsQuerier, pmIDs []string) (map[string][]HargaLain, error) {
	if len(pmIDs) == 0 {
		return map[string][]HargaLain{}, nil
	}
	args := make([]any, len(pmIDs))
	for i, id := range pmIDs {
		args[i] = id
	}
	return LoadHargaLain(ctx, q, "pm.id IN (?"+strings.Repeat(", ?", len(pmIDs)-1)+")", args...)
}

// rapikanHargaLain: nama dirapikan, harga 0 dibuang, nama dobel (tanpa beda huruf besar/kecil) ditolak.
func rapikanHargaLain(list []HargaLain) ([]HargaLain, error) {
	out := make([]HargaLain, 0, len(list))
	sudah := map[string]bool{}
	for _, h := range list {
		h.Nama = strings.Join(strings.Fields(h.Nama), " ")
		if h.Harga < 0 {
			return nil, api.BadRequest("Harga tambahan tidak boleh negatif")
		}
		if h.Harga == 0 {
			continue
		}
		if h.Nama == "" {
			return nil, api.BadRequest("Nama harga tambahan wajib diisi (mis. Bengkel, Grosir, Oper toko)")
		}
		if len([]rune(h.Nama)) > 40 {
			return nil, api.BadRequest("Nama harga tambahan maksimal 40 huruf")
		}
		k := strings.ToLower(h.Nama)
		if sudah[k] {
			return nil, api.BadRequest("Nama harga tambahan \"" + h.Nama + "\" dobel")
		}
		sudah[k] = true
		out = append(out, h)
	}
	if len(out) > maksHargaLain {
		return nil, api.BadRequest("Maksimal 10 harga tambahan per merk")
	}
	return out, nil
}

// simpanHargaLain mengganti seluruh harga tambahan sebuah merk, lalu menyamakan kolom lama harga_bengkel.
func simpanHargaLain(ctx context.Context, tx *sql.Tx, pmID string, list []HargaLain) error {
	list, err := rapikanHargaLain(list)
	if err != nil {
		return err
	}
	lama, err := waktuHargaLama(ctx, tx, `SELECT nama, harga, diubah FROM produk_merk_harga_lain WHERE produk_merk_id = ?`, pmID)
	if err != nil {
		return err
	}
	if _, err := tx.ExecContext(ctx, `DELETE FROM produk_merk_harga_lain WHERE produk_merk_id = ?`, pmID); err != nil {
		return err
	}
	for i, h := range list {
		if _, err := tx.ExecContext(ctx, `
			INSERT INTO produk_merk_harga_lain (produk_merk_id, nama, harga, urutan, diubah) VALUES (?, ?, ?, ?, COALESCE(?, NOW()))`,
			pmID, h.Nama, h.Harga, i, lama.tetap(h.Nama, h.Harga)); err != nil {
			return err
		}
	}
	return samakanBengkel(ctx, tx, pmID)
}

// simpanBengkelLama: klien lama yang hanya mengirim harga_bengkel → harga tambahan "Bengkel" ikut diganti.
func simpanBengkelLama(ctx context.Context, tx *sql.Tx, pmID string, harga int64) error {
	if _, err := tx.ExecContext(ctx, `DELETE FROM produk_merk_harga_lain WHERE produk_merk_id = ? AND nama = ?`,
		pmID, NamaBengkel); err != nil {
		return err
	}
	if harga > 0 {
		if _, err := tx.ExecContext(ctx, `
			INSERT INTO produk_merk_harga_lain (produk_merk_id, nama, harga, urutan, diubah)
			SELECT ?, ?, ?, COALESCE(MAX(urutan) + 1, 0), NOW() FROM produk_merk_harga_lain WHERE produk_merk_id = ?`,
			pmID, NamaBengkel, harga, pmID); err != nil {
			return err
		}
	}
	return samakanBengkel(ctx, tx, pmID)
}

func samakanBengkel(ctx context.Context, tx *sql.Tx, pmID string) error {
	_, err := tx.ExecContext(ctx, `
		UPDATE produk_merk SET harga_bengkel = COALESCE(
			(SELECT h.harga FROM produk_merk_harga_lain h WHERE h.produk_merk_id = ? AND h.nama = ?), 0)
		WHERE id = ?`, pmID, NamaBengkel, pmID)
	return err
}
