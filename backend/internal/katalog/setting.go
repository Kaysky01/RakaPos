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
	storeID, tokoID := api.KatalogID(c), api.StoreID(c)
	filter, args := cariProduk(strings.TrimSpace(c.Query("q")))
	// Harga modal = modal acuan menurut Setting Harga Modal (lihat modal.go), termasuk kenaikan massal yang masih berlaku.
	// Stok, nilai, modal acuan, dan rata-rata jual dihitung sekali per tabel (agregat/ROW_NUMBER) lalu di-join,
	// bukan subquery per baris: dengan ribuan produk ini puluhan kali lebih cepat.
	setModal, err := LoadSettingModal(c, h.db, storeID)
	if err != nil {
		api.Error(c, err)
		return
	}
	rows, err := h.db.QueryContext(c, `
		SELECT pm.id, p.id, np.nama, m.nama, pm.harga_pasaran, pm.harga_pasaran_tanggal,
		       COALESCE(rj.rata, 0), pm.harga_bengkel, pm.harga_pasaran_otomatis,
		       COALESCE(`+ModalNaik("mb.harga_modal", "mb.terakhir", "pm")+`, 0), mb.tanggal_masuk,
		       COALESCE(st.stok, 0), COALESCE(st.nilai, 0)
		FROM produk_merk pm
		JOIN produk p ON p.id = pm.produk_id
		JOIN nama_produk np ON np.id = p.nama_produk_id
		JOIN merk m ON m.id = pm.merk_id
		LEFT JOIN `+setModal.ModalAcuanSub()+` mb ON mb.produk_merk_id = pm.id
		LEFT JOIN (
			SELECT s.produk_merk_id, SUM(s.sisa) AS stok, SUM(s.sisa * s.harga_modal) AS nilai
			FROM stok_masuk s WHERE s.store_id = ? GROUP BY s.produk_merk_id
		) st ON st.produk_merk_id = pm.id
		LEFT JOIN (
			SELECT pi.produk_merk_id, ROUND(AVG(pi.harga_satuan)) AS rata
			FROM penjualan_item pi
			JOIN penjualan pj ON pj.id = pi.penjualan_id AND pj.deleted_at IS NULL AND pj.status IN ('lunas', 'bon')
			WHERE pi.deleted_at IS NULL AND pi.produk_merk_id IS NOT NULL
			GROUP BY pi.produk_merk_id
		) rj ON rj.produk_merk_id = pm.id
		WHERE p.store_id = ?`+filter+`
		ORDER BY np.nama, m.nama`, append([]any{tokoID, tokoID, storeID}, args...)...)
	if err != nil {
		api.Error(c, err)
		return
	}
	defer rows.Close()
	mobil, err := loadMobil(c, h.db, storeID)
	if err != nil {
		api.Error(c, err)
		return
	}
	kode, err := LoadKodeModal(c, h.db, storeID)
	if err != nil {
		api.Error(c, err)
		return
	}
	hargaMobil, err := LoadHargaMobil(c, h.db, "pm.produk_id IN (SELECT id FROM produk WHERE store_id = ?)", storeID)
	if err != nil {
		api.Error(c, err)
		return
	}
	hargaLain, err := LoadHargaLain(c, h.db, "pm.produk_id IN (SELECT id FROM produk WHERE store_id = ?)", storeID)
	if err != nil {
		api.Error(c, err)
		return
	}
	out := []gin.H{}
	for rows.Next() {
		var pmID, produkID, produk, merk string
		var harga, rata, bengkel, modal, nilai int64
		var stok int
		var otomatis bool
		var tgl, modalTgl sql.NullTime
		if err := rows.Scan(&pmID, &produkID, &produk, &merk, &harga, &tgl, &rata, &bengkel, &otomatis, &modal, &modalTgl,
			&stok, &nilai); err != nil {
			api.Error(c, err)
			return
		}
		daftarMobil := mobil[produkID]
		if daftarMobil == nil {
			daftarMobil = []mobilRow{}
		}
		hm := hargaMobil[pmID]
		if hm == nil {
			hm = []HargaMobil{}
		}
		hl := hargaLain[pmID]
		if hl == nil {
			hl = []HargaLain{}
		}
		modalKode := ""
		if modal > 0 {
			modalKode = kode.Encode(modal, pmID)
		}
		out = append(out, gin.H{
			"produk_merk_id": pmID, "produk_id": produkID, "produk": produk, "mobil": mobilTeks(daftarMobil),
			"merk": merk, "harga_pasaran": harga, "harga_pasaran_tanggal": nullTanggal(tgl), "harga_rata_jual": rata,
			"harga_pasaran_otomatis": otomatis, "harga_bengkel": bengkel, "harga_modal": modal, "harga_modal_tanggal": nullTanggal(modalTgl), "modal_kode": modalKode,
			"daftar_mobil": daftarMobil, "harga_mobil": hm, "harga_lain": hl,
			// Total value = sisa stok × modal tiap batch; untung dihitung dari harga pasaran di frontend.
			"total_stok": stok, "total_nilai": nilai,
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
	// Stok & modal batch terakhir dihitung sekali per tabel lalu di-join (bukan subquery per baris). st & mp ditulis
	// sebagai CTE supaya dihitung sekali walau dipakai di dua bagian UNION.
	rows, err := h.db.QueryContext(c, `
		WITH st AS (
			SELECT s.produk_merk_id, SUM(s.sisa) AS stok FROM stok_masuk s WHERE s.store_id = ? GROUP BY s.produk_merk_id
		), mp AS (
			SELECT produk_id, kode_barcode FROM (
				SELECT x.produk_id, mo.kode_barcode,
				       ROW_NUMBER() OVER (PARTITION BY x.produk_id ORDER BY x.urutan, mo.nama) AS urut
				FROM produk_mobil x JOIN mobil mo ON mo.id = x.mobil_id
				WHERE mo.store_id = ?
			) t WHERE t.urut = 1
		)
		SELECT 'merk', pm.id, p.id, np.nama, m.nama, pm.stok_ideal, pm.stok_ideal_otomatis, pm.stok_ideal_tanggal,
		       lb.harga_modal, COALESCE(st.stok, 0),
		       np.kode_barcode, COALESCE(mp.kode_barcode, ''), m.kode_barcode, COALESCE(pm.rak, '')
		FROM produk_merk pm
		JOIN produk p ON p.id = pm.produk_id
		JOIN nama_produk np ON np.id = p.nama_produk_id
		JOIN merk m ON m.id = pm.merk_id
		LEFT JOIN mp ON mp.produk_id = p.id
		LEFT JOIN st ON st.produk_merk_id = pm.id
		LEFT JOIN (
			SELECT produk_merk_id, harga_modal FROM (
				SELECT s.produk_merk_id, s.harga_modal,
				       ROW_NUMBER() OVER (PARTITION BY s.produk_merk_id ORDER BY s.tanggal_masuk DESC, s.created_at DESC) AS urut
				FROM stok_masuk s WHERE s.store_id = ?
			) t WHERE t.urut = 1
		) lb ON lb.produk_merk_id = pm.id
		WHERE pm.kelompok_id IS NULL AND p.store_id = ?`+filter+`
		UNION ALL
		SELECT 'kelompok', k.id, p.id, np.nama,
		       CONCAT(k.nama, ': ', GROUP_CONCAT(m.nama ORDER BY m.nama SEPARATOR ', ')), k.stok_ideal, k.stok_ideal_otomatis,
		       k.stok_ideal_tanggal,
		       MAX(lk.harga_modal), COALESCE(SUM(st.stok), 0),
		       np.kode_barcode, COALESCE(MAX(mp.kode_barcode), ''), '', COALESCE(GROUP_CONCAT(DISTINCT pm.rak ORDER BY pm.rak SEPARATOR ','), '')
		FROM kelompok_merk k
		JOIN produk p ON p.id = k.produk_id
		JOIN nama_produk np ON np.id = p.nama_produk_id
		JOIN produk_merk pm ON pm.kelompok_id = k.id
		JOIN merk m ON m.id = pm.merk_id
		LEFT JOIN mp ON mp.produk_id = p.id
		LEFT JOIN st ON st.produk_merk_id = pm.id
		LEFT JOIN (
			SELECT kelompok_id, harga_modal FROM (
				SELECT x.kelompok_id, s.harga_modal,
				       ROW_NUMBER() OVER (PARTITION BY x.kelompok_id ORDER BY s.tanggal_masuk DESC, s.created_at DESC) AS urut
				FROM stok_masuk s JOIN produk_merk x ON x.id = s.produk_merk_id
				WHERE x.kelompok_id IS NOT NULL AND s.store_id = ?
			) t WHERE t.urut = 1
		) lk ON lk.kelompok_id = k.id
		WHERE p.store_id = ?`+filter+`
		GROUP BY k.id
		ORDER BY 4, 5`, append(append(append([]any{tokoID, storeID, tokoID, storeID}, args...), tokoID, storeID), args...)...)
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
	aturan, err := LoadAturan(c, h.db, storeID)
	if err != nil {
		api.Error(c, err)
		return
	}
	out := []gin.H{}
	for rows.Next() {
		var jenis, id, produkID, produk, merk, kodeProduk, kodeMobil, kodeMerk, rak string
		var ideal, stok int
		var otomatis bool
		var tglIdeal sql.NullTime
		var modal sql.NullInt64
		if err := rows.Scan(&jenis, &id, &produkID, &produk, &merk, &ideal, &otomatis, &tglIdeal, &modal, &stok,
			&kodeProduk, &kodeMobil, &kodeMerk, &rak); err != nil {
			api.Error(c, err)
			return
		}
		// Sama dengan katalog: produk + mobil pertama, ditambah kode merk untuk baris merk.
		barcode := pas(kodeProduk, aturan.Produk) + pas(kodeMobil, aturan.Mobil)
		if jenis == "merk" {
			barcode += pas(kodeMerk, aturan.Merk)
		}
		out = append(out, gin.H{
			"jenis": jenis, "id": id, "produk_id": produkID, "produk": produk, "mobil": mobil[produkID],
			"merk": merk, "stok_ideal": ideal, "otomatis": otomatis, "stok_ideal_tanggal": nullTanggal(tglIdeal),
			// Modal batch terakhir: dasar nilai stok kosong (biaya untuk melengkapi stok sampai ideal).
			"modal":      modal.Int64,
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
// Merk otomatis yang tidak berkelompok dihitung per merk; kelompok otomatis dihitung dari penjualan semua anggotanya.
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
		SET pm.stok_ideal_tanggal = IF(pm.stok_ideal <> CEIL(COALESCE(t.terjual, 0) * (100 + st.persen_cadangan) / (100 * st.periode_bulan)),
		                               CURDATE(), pm.stok_ideal_tanggal),
		    pm.stok_ideal = CEIL(COALESCE(t.terjual, 0) * (100 + st.persen_cadangan) / (100 * st.periode_bulan))
		WHERE p.store_id = ? AND pm.stok_ideal_otomatis = 1 AND pm.kelompok_id IS NULL`, storeID, storeID, storeID)
	if err != nil {
		return 0, err
	}
	nKelompok, err := HitungStokIdealKelompok(ctx, db, storeID, "")
	if err != nil {
		return 0, err
	}
	if _, err := db.ExecContext(ctx, `UPDATE setting_stok_ideal SET terakhir_dihitung = NOW() WHERE store_id = ?`, storeID); err != nil {
		return 0, err
	}
	n, err := res.RowsAffected()
	return n + nKelompok, err
}

// Execer: *sql.DB atau *sql.Tx.
type Execer interface {
	ExecContext(ctx context.Context, query string, args ...any) (sql.Result, error)
}

// HitungStokIdealKelompok: stok ideal kelompok otomatis = total terjual semua merk anggota per bulan
// × (1 + cadangan%). kelompokID kosong = semua kelompok di katalog storeID.
// Toko yang belum menyimpan setting memakai bawaan 3 bulan + 40% (sama dengan bacaSetting).
func HitungStokIdealKelompok(ctx context.Context, db Execer, storeID, kelompokID string) (int64, error) {
	filter, args := "", []any{storeID, storeID, storeID}
	if kelompokID != "" {
		filter, args = " AND k.id = ?", append(args, kelompokID)
	}
	res, err := db.ExecContext(ctx, `
		UPDATE kelompok_merk k
		JOIN produk p ON p.id = k.produk_id
		LEFT JOIN setting_stok_ideal st ON st.store_id = p.store_id
		LEFT JOIN (
			SELECT pm.kelompok_id, SUM(pi.qty) AS terjual
			FROM penjualan_item pi
			JOIN penjualan pj ON pj.id = pi.penjualan_id
			JOIN produk_merk pm ON pm.id = pi.produk_merk_id AND pm.kelompok_id IS NOT NULL
			LEFT JOIN setting_stok_ideal st2 ON st2.store_id = ?
			WHERE pj.store_id IN (`+api.TokoKelompokSQL+`) AND pj.deleted_at IS NULL AND pi.deleted_at IS NULL AND pj.status IN ('lunas', 'bon')
			  AND pj.created_at >= NOW() - INTERVAL COALESCE(st2.periode_bulan, 3) MONTH
			GROUP BY pm.kelompok_id
		) t ON t.kelompok_id = k.id
		SET k.stok_ideal_tanggal = IF(k.stok_ideal <> CEIL(COALESCE(t.terjual, 0) * (100 + COALESCE(st.persen_cadangan, 40)) / (100 * COALESCE(st.periode_bulan, 3))),
		                              CURDATE(), k.stok_ideal_tanggal),
		    k.stok_ideal = CEIL(COALESCE(t.terjual, 0) * (100 + COALESCE(st.persen_cadangan, 40)) / (100 * COALESCE(st.periode_bulan, 3)))
		WHERE p.store_id = ? AND k.stok_ideal_otomatis = 1`+filter, args...)
	if err != nil {
		return 0, err
	}
	return res.RowsAffected()
}

// JadwalStokIdeal mengecek tiap jam store mana yang sudah jatuh jadwal hitung ulang stok ideal & harga pasaran.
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

	semua := func() {
		cek()
		jadwalHargaPasaran(ctx, db)
	}
	semua()
	t := time.NewTicker(time.Hour)
	defer t.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-t.C:
			semua()
		}
	}
}
