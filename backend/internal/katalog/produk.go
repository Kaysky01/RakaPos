package katalog

import (
	"context"
	"database/sql"
	"sort"
	"strings"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/rakapos/backend/internal/api"
)

// merkAgg: satu baris produk_merk beserta agregat stoknya (atau produk tanpa merk).
type merkAgg struct {
	produkID      string
	nama          string
	kodeProduk    string
	kodeMobil     string
	pmID          sql.NullString
	merk          sql.NullString
	kodeMerk      sql.NullString
	kelompokID    sql.NullString
	kelompokNama  sql.NullString
	stokIdeal     int
	idealKelompok int
	rakMerk       sql.NullString
	totalStok     int
	totalNilai    int64
	rakStok       sql.NullString
}

// loadMerkAgg: katalog milik katalogID. Stok hanya batch milik tokoID, atau semua toko satu kelompok
// kalau gabung (Order Produk di pusat: stok pusat + cabang dijadikan satu).
func (h *Handler) loadMerkAgg(ctx context.Context, katalogID, tokoID string, gabung bool, q string) ([]merkAgg, error) {
	syaratStok, argStok := "s.store_id = ?", tokoID
	if gabung {
		syaratStok, argStok = "s.store_id IN ("+api.TokoKelompokSQL+")", katalogID
	}
	filter, args := cariProduk(q)
	// Stok per merk dijumlah sekali di subquery st (bukan GROUP BY setelah join semua batch), dan kode mobil
	// pertama di-join (mp) alih-alih subquery per baris: daftar ribuan produk jadi beberapa kali lebih cepat.
	rows, err := h.db.QueryContext(ctx, `
		SELECT p.id, np.nama, np.kode_barcode, COALESCE(mp.kode_barcode, ''), pm.id, m.nama, m.kode_barcode, pm.kelompok_id, km.nama,
		       COALESCE(pm.stok_ideal, 0), COALESCE(km.stok_ideal, 0), pm.rak,
		       COALESCE(st.stok, 0), COALESCE(st.nilai, 0), st.rak
		FROM produk p
		JOIN nama_produk np ON np.id = p.nama_produk_id`+JoinMobilPertama+`
		LEFT JOIN produk_merk pm ON pm.produk_id = p.id
		LEFT JOIN merk m ON m.id = pm.merk_id
		LEFT JOIN kelompok_merk km ON km.id = pm.kelompok_id
		LEFT JOIN (
			SELECT s.produk_merk_id, SUM(s.sisa) AS stok, SUM(s.sisa * s.harga_modal) AS nilai, GROUP_CONCAT(DISTINCT s.rak) AS rak
			FROM stok_masuk s WHERE `+syaratStok+` GROUP BY s.produk_merk_id
		) st ON st.produk_merk_id = pm.id
		WHERE p.store_id = ?`+filter+`
		ORDER BY np.nama, p.id, m.nama`, append([]any{katalogID, argStok, katalogID}, args...)...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []merkAgg
	for rows.Next() {
		var r merkAgg
		if err := rows.Scan(&r.produkID, &r.nama, &r.kodeProduk, &r.kodeMobil, &r.pmID, &r.merk, &r.kodeMerk, &r.kelompokID, &r.kelompokNama,
			&r.stokIdeal, &r.idealKelompok, &r.rakMerk, &r.totalStok, &r.totalNilai, &r.rakStok); err != nil {
			return nil, err
		}
		out = append(out, r)
	}
	return out, rows.Err()
}

func (h *Handler) listKatalog(c *gin.Context) {
	// stok=kelompok: stok gabungan satu kelompok, hanya untuk toko pusat.
	gabung := c.Query("stok") == "kelompok" && api.TipeToko(c) == "pusat"
	h.tulisKatalog(c, api.KatalogID(c), api.StoreID(c), gabung, c.Query("stok") == "per-toko")
}

// tulisKatalog: daftar katalog milik storeID (toko pusat) dengan stok tokoID (atau seluruh regional kalau gabung).
// perToko menambah sisa stok tiap toko satu regional. Dipakai Katalog Produk dan halaman Semua Toko (pemilik).
func (h *Handler) tulisKatalog(c *gin.Context, storeID, tokoID string, gabung, perToko bool) {
	aggs, err := h.loadMerkAgg(c, storeID, tokoID, gabung, strings.TrimSpace(c.Query("q")))
	if err != nil {
		api.Error(c, err)
		return
	}
	mobil, err := loadMobil(c, h.db, storeID)
	if err != nil {
		api.Error(c, err)
		return
	}
	aturan, err := LoadAturan(c, h.db, storeID)
	if err != nil {
		api.Error(c, err)
		return
	}
	// Barcode katalog = kode produk + kode mobil pertama (sama dengan awal barcode stok).
	kodeKatalog := func(a merkAgg) string { return pas(a.kodeProduk, aturan.Produk) + pas(a.kodeMobil, aturan.Mobil) }

	var rows []gin.H
	var totalBarang int
	var totalNilai int64

	if c.Query("tampilan") == "perjelas" {
		// Merk dalam satu kelompok tampil sebagai satu baris (PDF hal. 23): stok dijumlah, stok ideal milik kelompok.
		grup := map[string]gin.H{}
		for _, a := range aggs {
			barcode := kodeKatalog(a)
			if a.kodeMerk.Valid {
				barcode += pas(a.kodeMerk.String, aturan.Merk)
			}
			rak := gabungUnik(a.rakMerk.String, a.rakStok.String)
			totalBarang += a.totalStok
			totalNilai += a.totalNilai
			if a.kelompokID.Valid {
				if g, ok := grup[a.kelompokID.String]; ok {
					g["merk"] = g["merk"].(string) + ", " + a.merk.String
					g["total_stok"] = g["total_stok"].(int) + a.totalStok
					g["total_nilai"] = g["total_nilai"].(int64) + a.totalNilai
					g["rak"] = gabungUnik(g["rak"].(string), rak)
					g["persen_kosong"] = persenKosong(a.idealKelompok, g["total_stok"].(int))
					g["anggota"] = append(g["anggota"].([]gin.H), gin.H{"produk_merk_id": a.pmID.String, "merk": a.merk.String, "total_stok": a.totalStok})
					continue
				}
				g := gin.H{
					"produk_id": a.produkID, "produk_merk_id": nil, "kelompok_id": a.kelompokID.String,
					"kelompok": a.kelompokNama.String, "nama": a.nama, "mobil": mobilTeks(mobil[a.produkID]),
					"merk": a.merk.String, "total_stok": a.totalStok, "stok_ideal": a.idealKelompok,
					"persen_kosong": persenKosong(a.idealKelompok, a.totalStok), "rak": rak,
					"barcode": kodeKatalog(a), "total_nilai": a.totalNilai,
					"anggota": []gin.H{{"produk_merk_id": a.pmID.String, "merk": a.merk.String, "total_stok": a.totalStok}},
				}
				grup[a.kelompokID.String] = g
				rows = append(rows, g)
				continue
			}
			rows = append(rows, gin.H{
				"produk_id":      a.produkID,
				"produk_merk_id": nullStr(a.pmID),
				"kelompok_id":    nil,
				"nama":           a.nama,
				"mobil":          mobilTeks(mobil[a.produkID]),
				"merk":           a.merk.String,
				"total_stok":     a.totalStok,
				"stok_ideal":     a.stokIdeal,
				"persen_kosong":  persenKosong(a.stokIdeal, a.totalStok),
				"rak":            rak,
				"barcode":        barcode,
				"total_nilai":    a.totalNilai,
			})
		}
	} else {
		var urut []string
		per := map[string]*gin.H{}
		type sum struct {
			stok, ideal, merk int
			nilai             int64
			rak               string
			kelompok          map[string]bool
		}
		sums := map[string]*sum{}
		for _, a := range aggs {
			s, ok := sums[a.produkID]
			if !ok {
				s = &sum{kelompok: map[string]bool{}}
				sums[a.produkID] = s
				urut = append(urut, a.produkID)
				per[a.produkID] = &gin.H{"produk_id": a.produkID, "nama": a.nama, "barcode": kodeKatalog(a)}
			}
			if !a.pmID.Valid {
				continue
			}
			s.merk++
			s.stok += a.totalStok
			s.nilai += a.totalNilai
			s.rak = gabungUnik(s.rak, a.rakMerk.String, a.rakStok.String)
			switch {
			case !a.kelompokID.Valid:
				s.ideal += a.stokIdeal
			case !s.kelompok[a.kelompokID.String]:
				s.kelompok[a.kelompokID.String] = true
				s.ideal += a.idealKelompok
			}
		}
		for _, id := range urut {
			s, r := sums[id], *per[id]
			r["mobil"] = mobilTeks(mobil[id])
			r["total_stok"] = s.stok
			r["stok_ideal"] = s.ideal
			r["persen_kosong"] = persenKosong(s.ideal, s.stok)
			r["jumlah_merk"] = s.merk
			r["rak"] = s.rak
			r["total_nilai"] = s.nilai
			rows = append(rows, r)
			totalBarang += s.stok
			totalNilai += s.nilai
		}
	}

	if rows == nil {
		rows = []gin.H{}
	}
	out := gin.H{
		"rows": rows,
		"ringkasan": gin.H{
			"total_item":   len(rows),
			"total_barang": totalBarang,
			"total_nilai":  totalNilai,
		},
	}
	// stok=per-toko: tambah sisa stok tiap toko satu regional (kolom stok per lokasi).
	if perToko {
		toko, stok, err := h.stokPerToko(c, storeID)
		if err != nil {
			api.Error(c, err)
			return
		}
		tempelStokToko(rows, aggs, stok)
		out["toko"] = toko
	}
	api.OK(c, out)
}

type stokJSON struct {
	ID           string  `json:"id"`
	SalesID      *string `json:"sales_id"`
	Sales        *string `json:"sales"`
	HargaModal   int64   `json:"harga_modal"`
	ModalKode    string  `json:"modal_kode"`
	Jumlah       int     `json:"jumlah"`
	Sisa         int     `json:"sisa"`
	TanggalMasuk string  `json:"tanggal_masuk"`
	Barcode      string  `json:"barcode"`
	Rak          *string `json:"rak"`
}

type merkDetail struct {
	ID                  string  `json:"id"`
	MerkID              string  `json:"merk_id"`
	Nama                string  `json:"nama"`
	KodeBarcode         string  `json:"kode_barcode"`
	Barcode             string  `json:"barcode"`
	KelompokID          *string `json:"kelompok_id"`
	HargaPasaran        int64   `json:"harga_pasaran"`
	HargaPasaranTanggal *string `json:"harga_pasaran_tanggal"`
	HargaPasaranDiubah  *string `json:"harga_pasaran_diubah"`
	// ModalTampil: modal yang tampil di layar penjualan (modal acuan Setting Harga Modal + kenaikan massal)
	// untuk toko ini; null = belum ada stok. ModalTampilKode = versi kode seperti di penjualan.
	ModalTampil          *int64       `json:"modal_tampil"`
	ModalTampilKode      *string      `json:"modal_tampil_kode"`
	ModalTampilTanggal   *string      `json:"modal_tampil_tanggal"`
	ModalOtomatis        bool         `json:"modal_otomatis"`
	HargaPasaranOtomatis bool         `json:"harga_pasaran_otomatis"`
	HargaBengkel         int64        `json:"harga_bengkel"`
	StokIdeal            int          `json:"stok_ideal"`
	StokIdealOtomatis    bool         `json:"stok_ideal_otomatis"`
	SKU                  *string      `json:"sku"`
	Rak                  *string      `json:"rak"`
	TotalStok            int          `json:"total_stok"`
	StokKosong           int          `json:"stok_kosong"`
	PersenKosong         int          `json:"persen_kosong"`
	TotalNilai           int64        `json:"total_nilai"`
	HargaMobil           []HargaMobil `json:"harga_mobil"`
	HargaLain            []HargaLain  `json:"harga_lain"`
	Stok                 []stokJSON   `json:"stok"`
}

type kelompokJSON struct {
	ID           string       `json:"id"`
	Nama         string       `json:"nama"`
	StokIdeal    int          `json:"stok_ideal"`
	Otomatis     bool         `json:"stok_ideal_otomatis"`
	TotalStok    int          `json:"total_stok"`
	PersenKosong int          `json:"persen_kosong"`
	Merk         []merkDetail `json:"merk"`
}

type produkDetail struct {
	ID           string         `json:"id"`
	NamaProdukID string         `json:"nama_produk_id"`
	Nama         string         `json:"nama"`
	KodeBarcode  string         `json:"kode_barcode"`
	Barcode      string         `json:"barcode"`
	Note         *string        `json:"note"`
	Mobil        []mobilRow     `json:"mobil"`
	MobilText    string         `json:"mobil_text"`
	MobilLabel   string         `json:"mobil_label"` // format stiker barcode: nama dicetak barcode + tahun awal
	Rak          string         `json:"rak"`
	TotalNilai   int64          `json:"total_nilai"`
	TotalStok    int            `json:"total_stok"`
	StokIdeal    int            `json:"stok_ideal"`
	Merk         []merkDetail   `json:"merk"`
	Kelompok     []kelompokJSON `json:"kelompok"`
}

// detailProduk: produk dari katalog storeID, daftar stok hanya batch milik tokoID.
func (h *Handler) detailProduk(ctx context.Context, storeID, tokoID, id string) (*produkDetail, error) {
	d := &produkDetail{ID: id, Mobil: []mobilRow{}, Merk: []merkDetail{}, Kelompok: []kelompokJSON{}}
	var note sql.NullString
	var kodeMobil string
	err := h.db.QueryRowContext(ctx, `
		SELECT p.nama_produk_id, np.nama, np.kode_barcode, `+SubqueryMobilPertama+`, p.note
		FROM produk p JOIN nama_produk np ON np.id = p.nama_produk_id
		WHERE p.id = ? AND p.store_id = ?`, id, storeID).Scan(&d.NamaProdukID, &d.Nama, &d.KodeBarcode, &kodeMobil, &note)
	if err == sql.ErrNoRows {
		return nil, api.NotFound("Produk tidak ditemukan")
	}
	if err != nil {
		return nil, err
	}
	d.Note = nullStr(note)
	aturan, err := LoadAturan(ctx, h.db, storeID)
	if err != nil {
		return nil, err
	}
	// Barcode produk = kode produk + kode mobil pertama; per merk ditambah kode merk (bagian depan barcode stok).
	d.Barcode = pas(d.KodeBarcode, aturan.Produk) + pas(kodeMobil, aturan.Mobil)

	mobil, err := loadMobil(ctx, h.db, storeID)
	if err != nil {
		return nil, err
	}
	if m := mobil[id]; m != nil {
		d.Mobil = m
	}
	d.MobilText = mobilTeks(d.Mobil)
	label := make([]string, len(d.Mobil))
	for i, m := range d.Mobil {
		label[i] = m.teksLabel()
	}
	d.MobilLabel = strings.Join(label, ", ")

	kode, err := LoadKodeModal(ctx, h.db, storeID)
	if err != nil {
		return nil, err
	}

	rows, err := h.db.QueryContext(ctx, `
		SELECT pm.id, m.id, m.nama, m.kode_barcode, pm.kelompok_id, pm.harga_pasaran, pm.harga_pasaran_tanggal,
		       pm.harga_pasaran_diubah, pm.harga_pasaran_otomatis, pm.harga_bengkel, pm.stok_ideal, pm.stok_ideal_otomatis,
		       pm.sku, pm.rak
		FROM produk_merk pm JOIN merk m ON m.id = pm.merk_id
		WHERE pm.produk_id = ?
		ORDER BY m.nama`, id)
	if err != nil {
		return nil, err
	}
	var merks []*merkDetail
	idx := map[string]*merkDetail{}
	for rows.Next() {
		m := &merkDetail{Stok: []stokJSON{}}
		var kel, sku, rak sql.NullString
		var tgl, diubah sql.NullTime
		if err := rows.Scan(&m.ID, &m.MerkID, &m.Nama, &m.KodeBarcode, &kel, &m.HargaPasaran, &tgl, &diubah,
			&m.HargaPasaranOtomatis, &m.HargaBengkel, &m.StokIdeal, &m.StokIdealOtomatis, &sku, &rak); err != nil {
			rows.Close()
			return nil, err
		}
		m.KelompokID, m.SKU, m.Rak, m.HargaPasaranTanggal = nullStr(kel), nullStr(sku), nullStr(rak), nullTanggal(tgl)
		m.HargaPasaranDiubah = nullWaktu(diubah)
		m.Barcode = d.Barcode + pas(m.KodeBarcode, aturan.Merk)
		merks = append(merks, m)
		idx[m.ID] = m
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return nil, err
	}

	hargaMobil, err := LoadHargaMobil(ctx, h.db, "pm.produk_id = ?", id)
	if err != nil {
		return nil, err
	}
	hargaLain, err := LoadHargaLain(ctx, h.db, "pm.produk_id = ?", id)
	if err != nil {
		return nil, err
	}
	for _, m := range merks {
		m.HargaMobil = hargaMobil[m.ID]
		if m.HargaMobil == nil {
			m.HargaMobil = []HargaMobil{}
		}
		m.HargaLain = hargaLain[m.ID]
		if m.HargaLain == nil {
			m.HargaLain = []HargaLain{}
		}
	}

	setModal, err := LoadSettingModal(ctx, h.db, storeID)
	if err != nil {
		return nil, err
	}
	rows, err = h.db.QueryContext(ctx, `
		SELECT pm.id, `+ModalNaik("a.harga_modal", "a.terakhir", "pm")+`, `+ModalTanggal("a.tanggal_masuk", "pm")+`,
		       pm.modal_manual IS NULL
		FROM produk_merk pm LEFT JOIN `+setModal.ModalAcuanSub()+` a ON a.produk_merk_id = pm.id
		WHERE pm.produk_id = ?`, tokoID, id)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var pmID string
		var modal sql.NullInt64
		var tglModal sql.NullTime
		var otomatis bool
		if err := rows.Scan(&pmID, &modal, &tglModal, &otomatis); err != nil {
			rows.Close()
			return nil, err
		}
		if m := idx[pmID]; m != nil {
			m.ModalOtomatis = otomatis
		}
		if m := idx[pmID]; m != nil && modal.Valid {
			k := kode.Encode(modal.Int64, pmID)
			modal := kode.Bulatkan(modal.Int64)
			m.ModalTampil, m.ModalTampilKode, m.ModalTampilTanggal = &modal, &k, nullTanggal(tglModal)
		}
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return nil, err
	}

	rows, err = h.db.QueryContext(ctx, `
		SELECT s.id, s.produk_merk_id, s.sales_id, sa.nama, s.harga_modal, s.jumlah, s.sisa, s.tanggal_masuk, s.barcode, s.rak
		FROM stok_masuk s
		JOIN produk_merk pm ON pm.id = s.produk_merk_id
		LEFT JOIN sales sa ON sa.id = s.sales_id
		WHERE pm.produk_id = ? AND s.store_id = ?
		ORDER BY s.tanggal_masuk DESC, s.created_at DESC`, id, tokoID)
	if err != nil {
		return nil, err
	}
	rakSemua := ""
	for rows.Next() {
		var s stokJSON
		var pmID string
		var salesID, sales, rak sql.NullString
		var tgl sql.NullTime
		if err := rows.Scan(&s.ID, &pmID, &salesID, &sales, &s.HargaModal, &s.Jumlah, &s.Sisa, &tgl, &s.Barcode, &rak); err != nil {
			rows.Close()
			return nil, err
		}
		s.SalesID, s.Sales, s.Rak = nullStr(salesID), nullStr(sales), nullStr(rak)
		s.TanggalMasuk = *nullTanggal(tgl)
		s.ModalKode = kode.Encode(s.HargaModal, s.ID)
		m := idx[pmID]
		m.Stok = append(m.Stok, s)
		m.TotalStok += s.Sisa
		m.TotalNilai += int64(s.Sisa) * s.HargaModal
		rakSemua = gabungUnik(rakSemua, rak.String)
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return nil, err
	}

	rows, err = h.db.QueryContext(ctx, `SELECT id, nama, stok_ideal, stok_ideal_otomatis FROM kelompok_merk WHERE produk_id = ? ORDER BY nama`, id)
	if err != nil {
		return nil, err
	}
	kelIdx := map[string]int{}
	for rows.Next() {
		var k kelompokJSON
		if err := rows.Scan(&k.ID, &k.Nama, &k.StokIdeal, &k.Otomatis); err != nil {
			rows.Close()
			return nil, err
		}
		k.Merk = []merkDetail{}
		kelIdx[k.ID] = len(d.Kelompok)
		d.Kelompok = append(d.Kelompok, k)
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return nil, err
	}

	for _, m := range merks {
		m.StokKosong = kosong(m.StokIdeal, m.TotalStok)
		m.PersenKosong = persenKosong(m.StokIdeal, m.TotalStok)
		d.TotalStok += m.TotalStok
		d.TotalNilai += m.TotalNilai
		rakSemua = gabungUnik(rakSemua, deref(m.Rak))
		if m.KelompokID != nil {
			k := &d.Kelompok[kelIdx[*m.KelompokID]]
			k.TotalStok += m.TotalStok
			k.Merk = append(k.Merk, *m)
			continue
		}
		d.StokIdeal += m.StokIdeal
		d.Merk = append(d.Merk, *m)
	}
	for i := range d.Kelompok {
		k := &d.Kelompok[i]
		k.PersenKosong = persenKosong(k.StokIdeal, k.TotalStok)
		d.StokIdeal += k.StokIdeal
	}
	parts := strings.Split(rakSemua, ",")
	sort.Strings(parts)
	d.Rak = strings.Trim(strings.Join(parts, ","), ",")
	return d, nil
}

func deref(s *string) string {
	if s == nil {
		return ""
	}
	return *s
}

func (h *Handler) getProduk(c *gin.Context) {
	h.getProdukByID(c, c.Param("id"))
}

type produkBody struct {
	NamaProdukID string  `json:"nama_produk_id"`
	Note         *string `json:"note"`
	Mobil        []struct {
		MobilID     string  `json:"mobil_id"`
		TahunDari   *int    `json:"tahun_dari"`
		TahunSampai *int    `json:"tahun_sampai"`
		Tipe        *string `json:"tipe"`
	} `json:"mobil"`
}

func (h *Handler) simpanProduk(c *gin.Context) {
	var b produkBody
	if !api.Bind(c, &b) {
		return
	}
	storeID := api.KatalogID(c)
	id := c.Param("id")

	err := h.tx(c, func(tx *sql.Tx) error {
		if b.NamaProdukID == "" {
			return api.BadRequest("Nama barang wajib dipilih")
		}
		if !ada(c, tx, `SELECT COUNT(*) FROM nama_produk WHERE id = ? AND store_id = ?`, b.NamaProdukID, storeID) {
			return api.BadRequest("Nama barang tidak ditemukan")
		}
		for _, m := range b.Mobil {
			if !ada(c, tx, `SELECT COUNT(*) FROM mobil WHERE id = ? AND store_id = ?`, m.MobilID, storeID) {
				return api.BadRequest("Mobil tidak ditemukan")
			}
			if m.TahunDari != nil && m.TahunSampai != nil && *m.TahunSampai < *m.TahunDari {
				return api.BadRequest("Tahun sampai tidak boleh lebih kecil dari tahun dari")
			}
		}

		if id == "" {
			id = uuid.NewString()
			if _, err := tx.ExecContext(c, `INSERT INTO produk (id, store_id, nama_produk_id, note) VALUES (?, ?, ?, ?)`,
				id, storeID, b.NamaProdukID, strPtrOrNil(b.Note)); err != nil {
				return err
			}
		} else {
			if !ada(c, tx, `SELECT COUNT(*) FROM produk WHERE id = ? AND store_id = ?`, id, storeID) {
				return api.NotFound("Produk tidak ditemukan")
			}
			if _, err := tx.ExecContext(c, `UPDATE produk SET nama_produk_id = ?, note = ? WHERE id = ?`,
				b.NamaProdukID, strPtrOrNil(b.Note), id); err != nil {
				return err
			}
			if _, err := tx.ExecContext(c, `DELETE FROM produk_mobil WHERE produk_id = ?`, id); err != nil {
				return err
			}
		}
		for i, m := range b.Mobil {
			if _, err := tx.ExecContext(c, `
				INSERT INTO produk_mobil (id, produk_id, mobil_id, tahun_dari, tahun_sampai, tipe, urutan)
				VALUES (?, ?, ?, ?, ?, ?, ?)`,
				uuid.NewString(), id, m.MobilID, m.TahunDari, m.TahunSampai, strPtrOrNil(m.Tipe), i); err != nil {
				return err
			}
		}
		return nil
	})
	if err != nil {
		api.Error(c, err)
		return
	}
	h.getProdukByID(c, id)
}

func (h *Handler) getProdukByID(c *gin.Context, id string) {
	d, err := h.detailProduk(c, api.KatalogID(c), api.StoreID(c), id)
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, d)
}

// hapusProduk: produk beserta merk, stok, dan harganya masuk Recycle bin (bisa dipulihkan).
func (h *Handler) hapusProduk(c *gin.Context) {
	err := h.hapusKeSampah(c, "Produk", `SELECT CONCAT(np.nama, COALESCE(CONCAT(' · ', (SELECT GROUP_CONCAT(mo.nama ORDER BY x.urutan SEPARATOR ', ')
			FROM produk_mobil x JOIN mobil mo ON mo.id = x.mobil_id WHERE x.produk_id = p.id)), ''))
		FROM produk p JOIN nama_produk np ON np.id = p.nama_produk_id WHERE p.id = ?`,
		"produk", c.Param("id"), `DELETE FROM produk WHERE id = ? AND store_id = ?`, c.Param("id"), api.KatalogID(c))
	if errTidakAda(err) {
		api.Error(c, api.NotFound("Produk tidak ditemukan"))
		return
	}
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, nil)
}

type querier interface {
	QueryRowContext(ctx context.Context, query string, args ...any) *sql.Row
}

func ada(ctx context.Context, q querier, query string, args ...any) bool {
	var n int
	return q.QueryRowContext(ctx, query, args...).Scan(&n) == nil && n > 0
}

func (h *Handler) tx(ctx context.Context, fn func(*sql.Tx) error) error {
	tx, err := h.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	if err := fn(tx); err != nil {
		tx.Rollback()
		return err
	}
	return tx.Commit()
}
