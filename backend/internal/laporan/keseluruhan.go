package laporan

import (
	"database/sql"

	"github.com/gin-gonic/gin"
	"github.com/rakapos/backend/internal/api"
	"github.com/rakapos/backend/internal/poin"
)

// keseluruhan: popup "Laporan Keuangan Keseluruhan Waktu" — posisi uang & barang toko saat ini.
func (h *Handler) keseluruhan(c *gin.Context) {
	storeID := api.StoreID(c)
	saldo, err := h.saldoKas(c, storeID)
	if err != nil {
		api.Error(c, err)
		return
	}

	// Barang hutang = sisa stok dari nota sales yang belum lunas; sisanya dianggap sudah dibayar (cash).
	var barangCash, barangHutang, hutangSales, nilaiOrder, bonCustomer int64
	var notaBon int
	if err := h.db.QueryRowContext(c, `
		SELECT COALESCE(SUM(IF(n.sisa > 0, 0, s.sisa * s.harga_modal)), 0),
		       COALESCE(SUM(IF(n.sisa > 0, s.sisa * s.harga_modal, 0)), 0)
		FROM stok_masuk s LEFT JOIN nota_sales n ON n.id = s.nota_sales_id
		WHERE s.store_id = ? AND s.sisa > 0`, storeID).Scan(&barangCash, &barangHutang); err != nil {
		api.Error(c, err)
		return
	}
	if err := h.db.QueryRowContext(c, `SELECT COALESCE(SUM(sisa), 0) FROM nota_sales WHERE store_id = ?`, storeID).
		Scan(&hutangSales); err != nil {
		api.Error(c, err)
		return
	}
	if err := h.db.QueryRowContext(c, `
		SELECT COALESCE(SUM(oi.qty * oi.harga_satuan), 0) FROM order_item oi JOIN order_sales o ON o.id = oi.order_id
		WHERE o.store_id = ? AND o.status = 'order'`, storeID).Scan(&nilaiOrder); err != nil {
		api.Error(c, err)
		return
	}
	if err := h.db.QueryRowContext(c, `
		SELECT COALESCE(SUM(sisa_hutang), 0), COUNT(*) FROM penjualan
		WHERE store_id = ? AND deleted_at IS NULL AND status = 'bon' AND sisa_hutang > 0`, storeID).
		Scan(&bonCustomer, &notaBon); err != nil {
		api.Error(c, err)
		return
	}
	stokKosong, err := h.nilaiStokKosong(c, api.KatalogID(c), storeID)
	if err != nil {
		api.Error(c, err)
		return
	}

	api.OK(c, gin.H{
		"saldo_kas":    saldo,
		"barang":       gin.H{"cash": barangCash, "hutang": barangHutang, "total": barangCash + barangHutang},
		"bon_customer": gin.H{"jumlah": bonCustomer, "nota": notaBon},
		"saldo_kotor": gin.H{
			"saldo_kas": saldo.Total, "hutang_sales": hutangSales, "total": saldo.Total - hutangSales,
		},
		"saldo_bersih": gin.H{
			"saldo_kas": saldo.Total, "hutang_sales": hutangSales, "nilai_order": nilaiOrder, "stok_kosong": stokKosong,
			"total": saldo.Total - hutangSales - nilaiOrder - stokKosong,
		},
	})
}

// nilaiStokKosong: uang yang dibutuhkan untuk memenuhi stok ideal, di luar barang yang sedang diorder.
// Kekurangan x harga modal terakhir. Merk dalam satu kelompok berbagi stok ideal kelompoknya.
func (h *Handler) nilaiStokKosong(c *gin.Context, katalogID, storeID string) (int64, error) {
	// Stok, jumlah dipesan, dan modal terakhir dihitung sekali per tabel lalu di-join (bukan subquery per barang).
	rows, err := h.db.QueryContext(c, `
		SELECT pm.kelompok_id, pm.stok_ideal, COALESCE(km.stok_ideal, 0),
		       COALESCE(st.stok, 0), COALESCE(od.qty, 0), COALESCE(lb.harga_modal, 0)
		FROM produk_merk pm
		JOIN produk p ON p.id = pm.produk_id
		LEFT JOIN kelompok_merk km ON km.id = pm.kelompok_id
		LEFT JOIN (
			SELECT s.produk_merk_id, SUM(s.sisa) AS stok FROM stok_masuk s WHERE s.store_id = ? GROUP BY s.produk_merk_id
		) st ON st.produk_merk_id = pm.id
		LEFT JOIN (
			SELECT oi.produk_merk_id, SUM(oi.qty) AS qty FROM order_item oi JOIN order_sales o ON o.id = oi.order_id
			WHERE o.store_id = ? AND o.status = 'order' GROUP BY oi.produk_merk_id
		) od ON od.produk_merk_id = pm.id
		LEFT JOIN (
			SELECT produk_merk_id, harga_modal FROM (
				SELECT s.produk_merk_id, s.harga_modal,
				       ROW_NUMBER() OVER (PARTITION BY s.produk_merk_id ORDER BY s.tanggal_masuk DESC, s.created_at DESC) AS urut
				FROM stok_masuk s
			) t WHERE t.urut = 1
		) lb ON lb.produk_merk_id = pm.id
		WHERE p.store_id = ?`, storeID, storeID, katalogID)
	if err != nil {
		return 0, err
	}
	defer rows.Close()
	type grup struct {
		ideal, ada int
		modal      int64
	}
	kelompok := map[string]*grup{}
	var total int64
	for rows.Next() {
		var kelompokID sql.NullString
		var ideal, idealKelompok, stok, dipesan int
		var modal int64
		if err := rows.Scan(&kelompokID, &ideal, &idealKelompok, &stok, &dipesan, &modal); err != nil {
			return 0, err
		}
		if kelompokID.Valid {
			g := kelompok[kelompokID.String]
			if g == nil {
				g = &grup{ideal: idealKelompok}
				kelompok[kelompokID.String] = g
			}
			g.ada += stok + dipesan
			g.modal = max(g.modal, modal)
			continue
		}
		if kurang := ideal - stok - dipesan; kurang > 0 {
			total += int64(kurang) * modal
		}
	}
	for _, g := range kelompok {
		if kurang := g.ideal - g.ada; kurang > 0 {
			total += int64(kurang) * g.modal
		}
	}
	return total, rows.Err()
}

type barisKinerja struct {
	ID         string  `json:"id"`
	Nama       string  `json:"nama"`
	Pekerjaan  string  `json:"pekerjaan"`
	Aktif      bool    `json:"aktif"`
	Total      int64   `json:"total"`
	Pasaran    int64   `json:"nilai_pasaran"`
	Keuntungan int64   `json:"keuntungan"`
	Persen     float64 `json:"persen"`
	JumlahNota int     `json:"jumlah_nota"`
	Poin       int64   `json:"poin"`
	Kehadiran  int     `json:"kehadiran"`
}

// kinerja: popup Kinerja Karyawan. Penjualan dihitung atas nama pembuat nota (sama dengan poin karyawan).
func (h *Handler) kinerja(c *gin.Context) {
	storeID := api.StoreID(c)
	dari, sampai, err := periode(c)
	if err != nil {
		api.Error(c, err)
		return
	}
	aturan, err := poin.Muat(c, h.db, storeID)
	if err != nil {
		api.Error(c, err)
		return
	}
	hasilPoin, err := aturan.PerKaryawan(c, h.db, storeID, dari, sampai, "")
	if err != nil {
		api.Error(c, err)
		return
	}

	rows, err := h.db.QueryContext(c, `
		SELECT u.id, u.nama, u.role, u.pekerjaan, u.is_active, COUNT(pj.id), COALESCE(SUM(pj.total), 0)
		FROM users u
		LEFT JOIN penjualan pj ON pj.kasir_id = u.id AND `+filterNota+`
		WHERE u.store_id = ? AND u.deleted_at IS NULL
		GROUP BY u.id, u.nama, u.role, u.pekerjaan, u.is_active
		ORDER BY COALESCE(SUM(pj.total), 0) DESC, u.nama`, storeID, dari, sampai, storeID)
	if err != nil {
		api.Error(c, err)
		return
	}
	list := []*barisKinerja{}
	byID := map[string]*barisKinerja{}
	for rows.Next() {
		k := &barisKinerja{}
		var role string
		var pekerjaan sql.NullString
		if err := rows.Scan(&k.ID, &k.Nama, &role, &pekerjaan, &k.Aktif, &k.JumlahNota, &k.Total); err != nil {
			rows.Close()
			api.Error(c, err)
			return
		}
		k.Pekerjaan = pekerjaanLabel(pekerjaan, role)
		k.Pasaran = k.Total
		k.Keuntungan = k.Total
		k.Poin = hasilPoin[k.ID].Total()
		list = append(list, k)
		byID[k.ID] = k
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		api.Error(c, err)
		return
	}

	// Jasa tidak punya harga pasaran/modal, jadi nilai pasaran = total + selisih pasaran barang, untung = total - modal.
	rows, err = h.db.QueryContext(c, `
		SELECT pj.kasir_id, COALESCE(SUM(pi.qty * COALESCE(pi.harga_pasaran, pi.harga_satuan) - pi.total), 0),
		       COALESCE(SUM(pi.modal_total), 0)
		FROM penjualan_item pi JOIN penjualan pj ON pj.id = pi.penjualan_id
		WHERE pi.deleted_at IS NULL AND `+filterNota+` GROUP BY pj.kasir_id`, storeID, dari, sampai)
	if err != nil {
		api.Error(c, err)
		return
	}
	for rows.Next() {
		var id string
		var selisih, modal int64
		if err := rows.Scan(&id, &selisih, &modal); err != nil {
			rows.Close()
			api.Error(c, err)
			return
		}
		if k := byID[id]; k != nil {
			k.Pasaran += selisih
			k.Keuntungan -= modal
		}
	}
	rows.Close()

	rows, err = h.db.QueryContext(c, `SELECT karyawan_id, COUNT(*) FROM kehadiran
		WHERE store_id = ? AND hadir = 1 AND tanggal >= ? AND tanggal < ? GROUP BY karyawan_id`, storeID, dari, sampai)
	if err != nil {
		api.Error(c, err)
		return
	}
	for rows.Next() {
		var id string
		var n int
		if err := rows.Scan(&id, &n); err != nil {
			rows.Close()
			api.Error(c, err)
			return
		}
		if k := byID[id]; k != nil {
			k.Kehadiran = n
		}
	}
	rows.Close()

	out := []*barisKinerja{}
	var totalPoin int64
	for _, k := range list {
		k.Persen = persen(k.Keuntungan, k.Total)
		// Akun nonaktif tanpa kegiatan di periode ini tidak perlu tampil.
		if !k.Aktif && k.JumlahNota == 0 && k.Kehadiran == 0 {
			continue
		}
		totalPoin += k.Poin
		out = append(out, k)
	}
	setelan, _ := aturan.Terkini()
	api.OK(c, gin.H{"karyawan": out, "total_poin": totalPoin, "poin_per_nominal": setelan.Nominal,
		"poin_aktif": aturan.Aktif, "keterangan_poin": setelan.Keterangan()})
}
