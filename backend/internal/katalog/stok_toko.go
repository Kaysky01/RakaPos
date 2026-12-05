package katalog

import (
	"context"

	"github.com/gin-gonic/gin"

	"github.com/rakapos/backend/internal/api"
)

// semuaStok: halaman Semua Toko (pemilik) — katalog satu regional (?pusat=<id toko pusat>) dengan
// stok gabungan seluruh regional dan rincian stok tiap toko.
func (h *Handler) semuaStok(c *gin.Context) {
	pusat := c.Query("pusat")
	var tipe string
	if err := h.db.QueryRowContext(c, `SELECT tipe FROM stores WHERE id = ?`, pusat).Scan(&tipe); err != nil || tipe != "pusat" {
		api.Error(c, api.BadRequest("Pilih regional / toko pusat"))
		return
	}
	h.tulisKatalog(c, pusat, pusat, true, true)
}

// tokoRingkas: kolom toko pada tampilan stok per lokasi.
type tokoRingkas struct {
	ID   string `json:"id"`
	Nama string `json:"nama"`
	Tipe string `json:"tipe"`
}

// stokPerToko: semua toko aktif satu regional (pusat dulu) dan sisa stok tiap produk_merk di tiap toko.
func (h *Handler) stokPerToko(ctx context.Context, katalogID string) ([]tokoRingkas, map[string]map[string]int, error) {
	rows, err := h.db.QueryContext(ctx, `
		SELECT id, nama, tipe FROM stores
		WHERE aktif = 1 AND id IN (`+api.TokoKelompokSQL+`)
		ORDER BY tipe = 'cabang', nama`, katalogID)
	if err != nil {
		return nil, nil, err
	}
	toko := []tokoRingkas{}
	for rows.Next() {
		var t tokoRingkas
		if err := rows.Scan(&t.ID, &t.Nama, &t.Tipe); err != nil {
			rows.Close()
			return nil, nil, err
		}
		toko = append(toko, t)
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return nil, nil, err
	}

	rows, err = h.db.QueryContext(ctx, `
		SELECT s.produk_merk_id, s.store_id, SUM(s.sisa) FROM stok_masuk s
		WHERE s.sisa > 0 AND s.store_id IN (`+api.TokoKelompokSQL+`)
		GROUP BY s.produk_merk_id, s.store_id`, katalogID)
	if err != nil {
		return nil, nil, err
	}
	defer rows.Close()
	stok := map[string]map[string]int{}
	for rows.Next() {
		var pm, store string
		var n int
		if err := rows.Scan(&pm, &store, &n); err != nil {
			return nil, nil, err
		}
		if stok[pm] == nil {
			stok[pm] = map[string]int{}
		}
		stok[pm][store] = n
	}
	return toko, stok, rows.Err()
}

// tempelStokToko menambahkan "stok_toko" {store_id: sisa} ke tiap baris katalog: baris merk memakai stok
// merk itu, baris kelompok merk menjumlah anggotanya, baris produk menjumlah semua merknya.
func tempelStokToko(rows []gin.H, aggs []merkAgg, stok map[string]map[string]int) {
	tambah := func(m map[string]map[string]int, key string, dari map[string]int) {
		if m[key] == nil {
			m[key] = map[string]int{}
		}
		for s, n := range dari {
			m[key][s] += n
		}
	}
	perProduk, perKelompok := map[string]map[string]int{}, map[string]map[string]int{}
	for _, a := range aggs {
		if !a.pmID.Valid {
			continue
		}
		tambah(perProduk, a.produkID, stok[a.pmID.String])
		if a.kelompokID.Valid {
			tambah(perKelompok, a.kelompokID.String, stok[a.pmID.String])
		}
	}
	for _, r := range rows {
		var isi map[string]int
		if pm, ok := r["produk_merk_id"].(*string); ok && pm != nil {
			isi = stok[*pm]
		} else if k, ok := r["kelompok_id"].(string); ok && k != "" {
			isi = perKelompok[k]
		} else if p, ok := r["produk_id"].(string); ok {
			isi = perProduk[p]
		}
		if isi == nil {
			isi = map[string]int{}
		}
		r["stok_toko"] = isi
	}
}
