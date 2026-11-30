package katalog

import (
	"context"
	"database/sql"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/rakapos/backend/internal/api"
	"github.com/rs/zerolog/log"
)

func (h *Handler) listHargaPasaran(c *gin.Context) {
	storeID := api.KatalogID(c)
	filter, args := cariProduk(strings.TrimSpace(c.Query("q")))
	rows, err := h.db.QueryContext(c, `
		SELECT pm.id, p.id, np.nama, m.nama, pm.harga_pasaran, pm.harga_pasaran_tanggal,
		       COALESCE(ROUND(AVG(pi.harga_satuan)), 0)
		FROM produk_merk pm
		JOIN produk p ON p.id = pm.produk_id
		JOIN nama_produk np ON np.id = p.nama_produk_id
		JOIN merk m ON m.id = pm.merk_id
		LEFT JOIN (penjualan_item pi JOIN penjualan pj ON pj.id = pi.penjualan_id AND pj.deleted_at IS NULL AND pj.status IN ('lunas', 'bon'))
		       ON pi.produk_merk_id = pm.id AND pi.deleted_at IS NULL
		WHERE p.store_id = ?`+filter+`
		GROUP BY pm.id
		ORDER BY np.nama, m.nama`, append([]any{storeID}, args...)...)
	if err != nil {
		api.Error(c, err)
		return
	}
	defer rows.Close()
	mobil, err := MobilTeksMap(c, h.db, storeID)
	if err != nil {
		api.Error(c, err)
		return
	}
	out := []gin.H{}
	for rows.Next() {
		var pmID, produkID, produk, merk string
		var harga, rata int64
		var tgl sql.NullTime
		if err := rows.Scan(&pmID, &produkID, &produk, &merk, &harga, &tgl, &rata); err != nil {
			api.Error(c, err)
			return
		}
		out = append(out, gin.H{
			"produk_merk_id": pmID, "produk_id": produkID, "produk": produk, "mobil": mobil[produkID],
			"merk": merk, "harga_pasaran": harga, "harga_pasaran_tanggal": nullTanggal(tgl), "harga_rata_jual": rata,
		})
	}
	if err := rows.Err(); err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, out)
}

func (h *Handler) listStokIdeal(c *gin.Context) {
	storeID, tokoID := api.KatalogID(c), api.StoreID(c)
	filter, args := cariProduk(strings.TrimSpace(c.Query("q")))
	rows, err := h.db.QueryContext(c, `
		SELECT 'merk', pm.id, p.id, np.nama, m.nama, pm.stok_ideal, pm.stok_ideal_otomatis,
		       (SELECT COALESCE(SUM(s.sisa), 0) FROM stok_masuk s WHERE s.produk_merk_id = pm.id AND s.store_id = ?),
		       CONCAT(np.kode_barcode, m.kode_barcode), COALESCE(pm.rak, '')
		FROM produk_merk pm
		JOIN produk p ON p.id = pm.produk_id
		JOIN nama_produk np ON np.id = p.nama_produk_id
		JOIN merk m ON m.id = pm.merk_id
		WHERE pm.kelompok_id IS NULL AND p.store_id = ?`+filter+`
		UNION ALL
		SELECT 'kelompok', k.id, p.id, np.nama,
		       CONCAT(k.nama, ': ', GROUP_CONCAT(m.nama ORDER BY m.nama SEPARATOR ', ')), k.stok_ideal, 0,
		       (SELECT COALESCE(SUM(s.sisa), 0) FROM stok_masuk s
		        JOIN produk_merk x ON x.id = s.produk_merk_id WHERE x.kelompok_id = k.id AND s.store_id = ?),
		       np.kode_barcode, COALESCE(GROUP_CONCAT(DISTINCT pm.rak ORDER BY pm.rak SEPARATOR ','), '')
		FROM kelompok_merk k
		JOIN produk p ON p.id = k.produk_id
		JOIN nama_produk np ON np.id = p.nama_produk_id
		JOIN produk_merk pm ON pm.kelompok_id = k.id
		JOIN merk m ON m.id = pm.merk_id
		WHERE p.store_id = ?`+filter+`
		GROUP BY k.id
		ORDER BY 4, 5`, append(append(append([]any{tokoID, storeID}, args...), tokoID, storeID), args...)...)
	if err != nil {
		api.Error(c, err)
		return
	}
	defer rows.Close()
	mobil, err := MobilTeksMap(c, h.db, storeID)
	if err != nil {
		api.Error(c, err)
		return
	}
	out := []gin.H{}
	for rows.Next() {
		var jenis, id, produkID, produk, merk, barcode, rak string
		var ideal, stok int
		var otomatis bool
		if err := rows.Scan(&jenis, &id, &produkID, &produk, &merk, &ideal, &otomatis, &stok, &barcode, &rak); err != nil {
			api.Error(c, err)
			return
		}
		out = append(out, gin.H{
			"jenis": jenis, "id": id, "produk_id": produkID, "produk": produk, "mobil": mobil[produkID],
			"merk": merk, "stok_ideal": ideal, "otomatis": otomatis,
			"total_stok": stok, "barcode": barcode, "rak": rak,
		})
	}
	if err := rows.Err(); err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, out)
}

type settingStokIdeal struct {
	PeriodeBulan     int     `json:"periode_bulan"`
	PersenCadangan   int     `json:"persen_cadangan"`
	PerbaruiBulan    int     `json:"perbarui_bulan"`
	TerakhirDihitung *string `json:"terakhir_dihitung"`
}

func (h *Handler) bacaSetting(ctx context.Context, storeID string) (settingStokIdeal, error) {
	var s settingStokIdeal
	var t sql.NullTime
	err := h.db.QueryRowContext(ctx, `
		SELECT periode_bulan, persen_cadangan, perbarui_bulan, terakhir_dihitung
		FROM setting_stok_ideal WHERE store_id = ?`, storeID).Scan(&s.PeriodeBulan, &s.PersenCadangan, &s.PerbaruiBulan, &t)
	if err == sql.ErrNoRows {
		return settingStokIdeal{PeriodeBulan: 3, PersenCadangan: 40, PerbaruiBulan: 1}, nil
	}
	if t.Valid {
		v := t.Time.Format(time.RFC3339)
		s.TerakhirDihitung = &v
	}
	return s, err
}

func (h *Handler) getSettingStokIdeal(c *gin.Context) {
	s, err := h.bacaSetting(c, api.KatalogID(c))
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, s)
}

func (h *Handler) putSettingStokIdeal(c *gin.Context) {
	var b settingStokIdeal
	if !api.Bind(c, &b) {
		return
	}
	if b.PeriodeBulan < 1 || b.PerbaruiBulan < 1 || b.PersenCadangan < 0 {
		api.Error(c, api.BadRequest("Periode dan jadwal minimal 1 bulan, persentase tidak boleh negatif"))
		return
	}
	storeID := api.KatalogID(c)
	_, err := h.db.ExecContext(c, `
		INSERT INTO setting_stok_ideal (store_id, periode_bulan, persen_cadangan, perbarui_bulan) VALUES (?, ?, ?, ?)
		ON DUPLICATE KEY UPDATE periode_bulan = VALUES(periode_bulan), persen_cadangan = VALUES(persen_cadangan),
		                        perbarui_bulan = VALUES(perbarui_bulan)`,
		storeID, b.PeriodeBulan, b.PersenCadangan, b.PerbaruiBulan)
	if err != nil {
		api.Error(c, err)
		return
	}
	n, err := HitungStokIdeal(c, h.db, storeID)
	if err != nil {
		api.Error(c, err)
		return
	}
	s, err := h.bacaSetting(c, storeID)
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{
		"periode_bulan": s.PeriodeBulan, "persen_cadangan": s.PersenCadangan, "perbarui_bulan": s.PerbaruiBulan,
		"terakhir_dihitung": s.TerakhirDihitung, "diperbarui": n,
	})
}

// HitungStokIdeal: rata-rata terjual per bulan dalam periode × (1 + cadangan%), dibulatkan ke atas.
// Hanya merk otomatis yang tidak berkelompok; stok ideal kelompok selalu manual.
// storeID = pusat pemilik katalog; penjualan dihitung dari semua toko satu kelompok.
func HitungStokIdeal(ctx context.Context, db *sql.DB, storeID string) (int64, error) {
	res, err := db.ExecContext(ctx, `
		UPDATE produk_merk pm
		JOIN produk p ON p.id = pm.produk_id
		JOIN setting_stok_ideal st ON st.store_id = p.store_id
		LEFT JOIN (
			SELECT pi.produk_merk_id, SUM(pi.qty) AS terjual
			FROM penjualan_item pi
			JOIN penjualan pj ON pj.id = pi.penjualan_id
			JOIN setting_stok_ideal st2 ON st2.store_id = ?
			WHERE pj.store_id IN (`+api.TokoKelompokSQL+`) AND pj.deleted_at IS NULL AND pi.deleted_at IS NULL AND pj.status IN ('lunas', 'bon')
			  AND pj.created_at >= NOW() - INTERVAL st2.periode_bulan MONTH
			GROUP BY pi.produk_merk_id
		) t ON t.produk_merk_id = pm.id
		SET pm.stok_ideal = CEIL(COALESCE(t.terjual, 0) * (100 + st.persen_cadangan) / (100 * st.periode_bulan))
		WHERE p.store_id = ? AND pm.stok_ideal_otomatis = 1 AND pm.kelompok_id IS NULL`, storeID, storeID, storeID)
	if err != nil {
		return 0, err
	}
	if _, err := db.ExecContext(ctx, `UPDATE setting_stok_ideal SET terakhir_dihitung = NOW() WHERE store_id = ?`, storeID); err != nil {
		return 0, err
	}
	if err := HitungHargaPasaran(ctx, db, storeID); err != nil {
		return 0, err
	}
	return res.RowsAffected()
}

// HitungHargaPasaran: merk dengan harga pasaran "otomatis update" (PDF hal. 24) memakai rata-rata
// harga jual dalam periode setting stok ideal. Merk yang belum pernah terjual tidak diubah.
// storeID = pusat pemilik katalog; penjualan dari semua toko satu kelompok.
func HitungHargaPasaran(ctx context.Context, db *sql.DB, storeID string) error {
	_, err := db.ExecContext(ctx, `
		UPDATE produk_merk pm
		JOIN produk p ON p.id = pm.produk_id
		JOIN (
			SELECT pi.produk_merk_id, ROUND(SUM(pi.total) / SUM(pi.qty)) AS rata
			FROM penjualan_item pi
			JOIN penjualan pj ON pj.id = pi.penjualan_id
			LEFT JOIN setting_stok_ideal st ON st.store_id = ?
			WHERE pj.store_id IN (`+api.TokoKelompokSQL+`) AND pj.deleted_at IS NULL AND pi.deleted_at IS NULL AND pj.status IN ('lunas', 'bon')
			  AND pj.created_at >= NOW() - INTERVAL COALESCE(st.periode_bulan, 3) MONTH
			GROUP BY pi.produk_merk_id
		) t ON t.produk_merk_id = pm.id
		SET pm.harga_pasaran_tanggal = IF(pm.harga_pasaran <> t.rata, CURDATE(), pm.harga_pasaran_tanggal),
		    pm.harga_pasaran = t.rata
		WHERE p.store_id = ? AND pm.harga_pasaran_otomatis = 1`, storeID, storeID, storeID)
	return err
}

// JadwalStokIdeal mengecek tiap jam store mana yang sudah jatuh jadwal hitung ulang.
func JadwalStokIdeal(ctx context.Context, db *sql.DB) {
	cek := func() {
		rows, err := db.QueryContext(ctx, `
			SELECT store_id FROM setting_stok_ideal
			WHERE terakhir_dihitung IS NULL
			   OR terakhir_dihitung + INTERVAL perbarui_bulan MONTH <= NOW()`)
		if err != nil {
			log.Error().Err(err).Msg("cek jadwal stok ideal")
			return
		}
		var stores []string
		for rows.Next() {
			var id string
			if rows.Scan(&id) == nil {
				stores = append(stores, id)
			}
		}
		rows.Close()
		for _, id := range stores {
			n, err := HitungStokIdeal(ctx, db, id)
			if err != nil {
				log.Error().Err(err).Str("store", id).Msg("hitung stok ideal")
				continue
			}
			log.Info().Str("store", id).Int64("diperbarui", n).Msg("stok ideal dihitung ulang")
		}
	}

	cek()
	t := time.NewTicker(time.Hour)
	defer t.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-t.C:
			cek()
		}
	}
}
