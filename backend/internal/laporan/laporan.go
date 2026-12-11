package laporan

import (
	"context"
	"database/sql"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/rakapos/backend/internal/api"
)

// laporan: satu halaman Menu Laporan untuk rentang tanggal.
func (h *Handler) laporan(c *gin.Context) {
	storeID := api.StoreID(c)
	dari, sampai, err := periode(c)
	if err != nil {
		api.Error(c, err)
		return
	}
	r, err := h.rincian(c, storeID, dari, sampai)
	if err != nil {
		api.Error(c, err)
		return
	}
	grafik, err := h.grafik(c, storeID, dari, sampai)
	if err != nil {
		api.Error(c, err)
		return
	}
	harian, err := h.listPengeluaran(c, storeID, dari, sampai)
	if err != nil {
		api.Error(c, err)
		return
	}
	karyawan, err := h.listPengeluaranKaryawan(c, storeID, dari, sampai)
	if err != nil {
		api.Error(c, err)
		return
	}
	retur, err := h.listRetur(c, storeID, dari, sampai)
	if err != nil {
		api.Error(c, err)
		return
	}
	produk, err := h.produkTerjual(c, storeID, dari, sampai)
	if err != nil {
		api.Error(c, err)
		return
	}
	bayarSales, err := h.listBayarSales(c, storeID, dari, sampai)
	if err != nil {
		api.Error(c, err)
		return
	}
	jualCabang, err := h.listJualCabang(c, storeID, dari, sampai, false)
	if err != nil {
		api.Error(c, err)
		return
	}
	terimaToko, err := h.listJualCabang(c, storeID, dari, sampai, true)
	if err != nil {
		api.Error(c, err)
		return
	}
	menunggu, err := h.penarikanMenunggu(c, storeID)
	if err != nil {
		api.Error(c, err)
		return
	}
	kas, err := h.arusKas(c, storeID, dari, sampai)
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{
		"rincian":              r,
		"grafik":               grafik,
		"pengeluaran_harian":   harian,
		"pengeluaran_karyawan": karyawan,
		"retur":                retur,
		"produk_terjual":       produk,
		"bayar_sales":          bayarSales,
		"penjualan_cabang":     jualCabang,
		"penerimaan_toko":      terimaToko,
		"penarikan_menunggu":   menunggu,
		"kas":                  kas,
	})
}

type titikGrafik struct {
	Label      string `json:"label"`
	Pendapatan int64  `json:"pendapatan"`
	LabaKotor  int64  `json:"laba_kotor"`
	Pembeli    int    `json:"pembeli"`
	Item       int64  `json:"item"`
}

// grafik: satu titik per hari; rentang lebih dari 62 hari dikelompokkan per bulan supaya tetap terbaca.
// Retur customer mengurangi pendapatan & laba kotor pada hari returnya (sama seperti ringkasan).
func (h *Handler) grafik(ctx context.Context, storeID string, dari, sampai time.Time) ([]titikGrafik, error) {
	bulanan := sampai.Sub(dari) > 62*24*time.Hour
	fmtSQL, fmtGo := "%Y-%m-%d", "2006-01-02"
	if bulanan {
		fmtSQL, fmtGo = "%Y-%m", "2006-01"
	}

	var out []titikGrafik
	idx := map[string]*titikGrafik{}
	for d := dari; d.Before(sampai); {
		out = append(out, titikGrafik{Label: d.Format(fmtGo)})
		if bulanan {
			d = time.Date(d.Year(), d.Month()+1, 1, 0, 0, 0, 0, time.Local)
		} else {
			d = d.AddDate(0, 0, 1)
		}
	}
	for i := range out {
		idx[out[i].Label] = &out[i]
	}

	scan := func(query string, fn func(t *titikGrafik, a, b int64)) error {
		rows, err := h.db.QueryContext(ctx, query, fmtSQL, storeID, dari, sampai)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var label string
			var a, b int64
			if err := rows.Scan(&label, &a, &b); err != nil {
				return err
			}
			if t := idx[label]; t != nil {
				fn(t, a, b)
			}
		}
		return rows.Err()
	}

	err := scan(`SELECT DATE_FORMAT(pj.created_at, ?), COALESCE(SUM(pj.total), 0), COUNT(*)
		FROM penjualan pj WHERE `+filterNota+` GROUP BY 1`, func(t *titikGrafik, total, n int64) {
		t.Pendapatan += total
		t.LabaKotor += total
		t.Pembeli = int(n)
	})
	if err != nil {
		return nil, err
	}
	err = scan(`SELECT DATE_FORMAT(pj.created_at, ?), COALESCE(SUM(pi.modal_total), 0), COALESCE(SUM(pi.qty), 0)
		FROM penjualan_item pi JOIN penjualan pj ON pj.id = pi.penjualan_id
		WHERE pi.deleted_at IS NULL AND `+filterNota+` GROUP BY 1`, func(t *titikGrafik, modal, qty int64) {
		t.LabaKotor -= modal
		t.Item = qty
	})
	if err != nil {
		return nil, err
	}
	err = scan(`SELECT DATE_FORMAT(created_at, ?), COALESCE(SUM(total), 0), COALESCE(SUM(modal_total), 0)
		FROM retur_customer WHERE store_id = ? AND created_at >= ? AND created_at < ? GROUP BY 1`,
		func(t *titikGrafik, total, modal int64) {
			// Sama dengan ringkasan: omset berkurang nilai retur, lalu laba barang retur (nilai − modal) dikurangkan lagi.
			t.Pendapatan -= total
			t.LabaKotor -= total + (total - modal)
		})
	return out, err
}

func (h *Handler) listPengeluaran(ctx context.Context, storeID string, dari, sampai time.Time) ([]gin.H, error) {
	rows, err := h.db.QueryContext(ctx, `
		SELECT p.id, p.keterangan, p.jumlah, p.metode, u.nama, p.created_at FROM pengeluaran p
		JOIN users u ON u.id = p.user_id
		WHERE p.store_id = ? AND p.created_at >= ? AND p.created_at < ? ORDER BY p.created_at`, storeID, dari, sampai)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []gin.H{}
	for rows.Next() {
		var id, ket, metode, kasir string
		var jumlah int64
		var waktu time.Time
		if err := rows.Scan(&id, &ket, &jumlah, &metode, &kasir, &waktu); err != nil {
			return nil, err
		}
		out = append(out, gin.H{"id": id, "keterangan": ket, "jumlah": jumlah, "metode": metode, "kasir": kasir,
			"waktu": waktu.Format(time.RFC3339)})
	}
	return out, rows.Err()
}

func (h *Handler) listPengeluaranKaryawan(ctx context.Context, storeID string, dari, sampai time.Time) ([]gin.H, error) {
	rows, err := h.db.QueryContext(ctx, `
		SELECT p.id, k.nama, p.jenis, p.jumlah, p.metode, u.nama, p.created_at FROM pengeluaran_karyawan p
		JOIN users k ON k.id = p.karyawan_id
		JOIN users u ON u.id = p.user_id
		WHERE p.store_id = ? AND p.created_at >= ? AND p.created_at < ? ORDER BY p.created_at`, storeID, dari, sampai)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []gin.H{}
	for rows.Next() {
		var id, nama, jenis, metode, kasir string
		var jumlah int64
		var waktu time.Time
		if err := rows.Scan(&id, &nama, &jenis, &jumlah, &metode, &kasir, &waktu); err != nil {
			return nil, err
		}
		out = append(out, gin.H{"id": id, "nama": nama, "jenis": jenis, "jumlah": jumlah, "metode": metode, "kasir": kasir,
			"waktu": waktu.Format(time.RFC3339)})
	}
	return out, rows.Err()
}

func (h *Handler) listRetur(ctx context.Context, storeID string, dari, sampai time.Time) ([]gin.H, error) {
	rows, err := h.db.QueryContext(ctx, `
		SELECT r.nama_produk, r.mobil, r.merk, r.qty, r.total, r.metode, pj.created_at, uj.nama, r.created_at, ut.nama
		FROM retur_customer r
		JOIN penjualan pj ON pj.id = r.penjualan_id
		JOIN users uj ON uj.id = pj.kasir_id
		JOIN users ut ON ut.id = r.user_id
		WHERE r.store_id = ? AND r.created_at >= ? AND r.created_at < ? ORDER BY r.created_at`, storeID, dari, sampai)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []gin.H{}
	for rows.Next() {
		var nama, mobil, merk, metode, staffJual, staffTerima string
		var qty int
		var total int64
		var beli, retur time.Time
		if err := rows.Scan(&nama, &mobil, &merk, &qty, &total, &metode, &beli, &staffJual, &retur, &staffTerima); err != nil {
			return nil, err
		}
		out = append(out, gin.H{"nama": nama, "mobil": mobil, "merk": merk, "jumlah": qty, "total": total, "metode": metode,
			"waktu_pembelian": beli.Format(time.RFC3339), "staff_penjualan": staffJual,
			"waktu_retur": retur.Format(time.RFC3339), "staff_penerima": staffTerima})
	}
	return out, rows.Err()
}

// produkTerjual: dikelompokkan per nama+mobil+merk yang tercetak di nota (tetap utuh walau katalog berubah).
// Nilai pasaran memakai harga pasaran saat dijual; kalau kosong dianggap sama dengan harga jual.
func (h *Handler) produkTerjual(ctx context.Context, storeID string, dari, sampai time.Time) ([]gin.H, error) {
	rows, err := h.db.QueryContext(ctx, `
		SELECT pi.nama_produk, pi.mobil, pi.merk, SUM(pi.qty), SUM(pi.total),
		       SUM(pi.qty * COALESCE(pi.harga_pasaran, pi.harga_satuan)), SUM(pi.total - pi.modal_total)
		FROM penjualan_item pi JOIN penjualan pj ON pj.id = pi.penjualan_id
		WHERE pi.deleted_at IS NULL AND `+filterNota+`
		GROUP BY pi.nama_produk, pi.mobil, pi.merk
		ORDER BY SUM(pi.qty) DESC, SUM(pi.total) DESC`, storeID, dari, sampai)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []gin.H{}
	for rows.Next() {
		var nama, mobil, merk string
		var qty, total, pasaran, untung int64
		if err := rows.Scan(&nama, &mobil, &merk, &qty, &total, &pasaran, &untung); err != nil {
			return nil, err
		}
		out = append(out, gin.H{"nama": nama, "mobil": mobil, "merk": merk, "jumlah": qty, "total": total,
			"nilai_pasaran": pasaran, "keuntungan": untung, "persen": persen(untung, total)})
	}
	return out, rows.Err()
}

// listBayarSales: pembayaran nota sales (hutang ke pemasok) dalam rentang, untuk Laporan KAS & Pembukuan.
func (h *Handler) listBayarSales(ctx context.Context, storeID string, dari, sampai time.Time) ([]gin.H, error) {
	rows, err := h.db.QueryContext(ctx, `
		SELECT n.id, sa.nama, b.jumlah, n.no_nota, n.tanggal_order, n.tanggal_masuk, n.jatuh_tempo, b.metode, u.nama, b.created_at
		FROM nota_sales_bayar b
		JOIN nota_sales n ON n.id = b.nota_sales_id
		JOIN sales sa ON sa.id = n.sales_id
		JOIN users u ON u.id = b.user_id
		WHERE n.store_id = ? AND b.created_at >= ? AND b.created_at < ? ORDER BY b.created_at`, storeID, dari, sampai)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []gin.H{}
	for rows.Next() {
		var notaID, sales, noNota, metode, kasir string
		var jumlah int64
		var order, jt sql.NullTime
		var masuk, waktu time.Time
		if err := rows.Scan(&notaID, &sales, &jumlah, &noNota, &order, &masuk, &jt, &metode, &kasir, &waktu); err != nil {
			return nil, err
		}
		out = append(out, gin.H{"nota_id": notaID, "sales": sales, "jumlah": jumlah, "no_nota": noNota, "tanggal_order": tglNull(order),
			"tanggal_masuk": masuk.Format("2006-01-02"), "jatuh_tempo": tglNull(jt), "metode": metode, "kasir": kasir,
			"waktu": waktu.Format(time.RFC3339)})
	}
	return out, rows.Err()
}

// listJualCabang: Laporan Penjualan ke Toko Cabang (PDF hal. 9). Surat kirim Antar Toko dari toko ini (yang tidak
// dibatalkan) beserta nilai modal, jual (modal + laba), koli, staf gudang, kurir, dan staf cabang penerima.
// Hanya laporan: tidak menambah omset, laba, atau kas toko ini (uang masuk saat cabang transfer ke pusat).
// Jumlah memakai jumlah diterima kalau surat sudah diterima cabang.
// Laporan Antar Toko, berlaku untuk semua toko (pusat & cabang), semua jenis surat (kirim, retur, permintaan):
// masuk=false: Pengiriman Barang dari toko ini; masuk=true: Penerimaan Barang dari toko lain. Kolom "ke" = toko lawan.
func (h *Handler) listJualCabang(ctx context.Context, storeID string, dari, sampai time.Time, masuk bool) ([]gin.H, error) {
	lawan, saya := "k.ke_store_id", "k.dari_store_id"
	if masuk {
		lawan, saya = "k.dari_store_id", "k.ke_store_id"
	}
	rows, err := h.db.QueryContext(ctx, `
		SELECT k.id, k.no_kirim, k.status, CAST(k.jenis AS CHAR), ke.nama, k.koli, COALESCE(k.staf_gudang, ''), COALESCE(k.kurir, ''),
		       COALESCE(ut.nama, ''), k.created_at,
		       COALESCE(SUM(COALESCE(i.qty_terima, i.qty)), 0),
		       COALESCE(SUM(COALESCE(i.qty_terima, i.qty) * i.harga_modal), 0),
		       COALESCE(SUM(COALESCE(i.qty_terima, i.qty) * i.harga_jual), 0)
		FROM kirim_toko k
		JOIN stores ke ON ke.id = `+lawan+`
		LEFT JOIN users ut ON ut.id = k.diterima_oleh
		LEFT JOIN kirim_toko_item i ON i.kirim_id = k.id
		WHERE `+saya+` = ? AND k.status <> 'batal' AND k.created_at >= ? AND k.created_at < ?
		GROUP BY k.id ORDER BY k.created_at, k.no_kirim`, storeID, dari, sampai)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []gin.H{}
	for rows.Next() {
		var id, no, status, jenis, ke, gudang, kurir, penerima string
		var koli sql.NullInt64
		var waktu time.Time
		var jumlah, modal, jual int64
		if err := rows.Scan(&id, &no, &status, &jenis, &ke, &koli, &gudang, &kurir, &penerima, &waktu, &jumlah, &modal, &jual); err != nil {
			return nil, err
		}
		var koliVal any
		if koli.Valid {
			koliVal = koli.Int64
		}
		persen := 0.0
		if modal > 0 {
			persen = float64(jual-modal) * 100 / float64(modal)
		}
		out = append(out, gin.H{"id": id, "no_kirim": no, "status": status, "jenis": jenis, "ke": ke, "koli": koliVal,
			"jumlah_barang": jumlah, "modal": modal, "laba": jual - modal, "persen": persen, "total": jual,
			"staf_gudang": gudang, "kurir": kurir, "staf_cabang": penerima, "waktu": waktu.Format("2006-01-02 15:04:05")})
	}
	return out, rows.Err()
}
