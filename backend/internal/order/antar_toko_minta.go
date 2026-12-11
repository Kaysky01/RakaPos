package order

import (
	"database/sql"
	"errors"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"

	"github.com/rakapos/backend/internal/api"
	"github.com/rakapos/backend/internal/katalog"
)

// Antar Toko dua arah (PDF hal. 64-71):
//   - List Orderan (pusat): barang yang perlu dikirim ke satu cabang (stok di bawah ideal) + permintaan cabang.
//   - Permintaan: cabang meminta ke pusat (Order Barang Manual) atau pusat meminta ke cabang (Minta Barang dari
//     Toko Cabang). Cabang memenuhi permintaan pusat dengan surat kirim jenis "permintaan".
//   - Retur: cabang mengembalikan barang ke pusat (surat kirim jenis "retur"). Penerima memakai Terima biasa.

func (h *Handler) registerAntarTokoDuaArah(r gin.IRouter) {
	r.GET("/antar-toko/list-orderan", h.listOrderan)
	r.GET("/antar-toko/stok-regional/:pm", h.stokRegional)
	r.GET("/antar-toko/permintaan", h.listPermintaan)
	r.POST("/antar-toko/permintaan", h.buatPermintaan)
	r.POST("/antar-toko/permintaan/:id/batal", h.batalPermintaan)
	r.POST("/antar-toko/permintaan/kirim", h.kirimPermintaan)
	r.POST("/antar-toko/retur", h.returKePusat)
}

type orderanJSON struct {
	ProdukMerk string `json:"produk_merk_id"`
	Nama       string `json:"nama"`
	Mobil      string `json:"mobil"`
	Merk       string `json:"merk"`
	Rak        string `json:"rak"`
	Stok       int    `json:"stok"`
	Ideal      int    `json:"stok_ideal"`
	Kosong     int    `json:"kosong"` // persen dari ideal
	Jalan      int    `json:"dalam_perjalanan"`
	Draft      int    `json:"di_orderan"`
	Diminta    int    `json:"diminta"`
	Perlu      int    `json:"perlu_kirim"`
	StokSini   int    `json:"stok_sini"`
}

// listOrderan: GET ?ke= (cabang, atau toko ini sendiri untuk Minta Barang dari Toko Cabang).
// perlu_kirim = ideal − stok − dalam perjalanan − sudah di orderan dalam proses (min 0); permintaan cabang yang
// menunggu ikut tampil walau stoknya cukup.
func (h *Handler) listOrderan(c *gin.Context) {
	sini, ke := api.StoreID(c), c.Query("ke")
	if ke != sini {
		if err := CabangTujuan(c, h.db, ke); err != nil {
			api.Error(c, err)
			return
		}
	}
	rows, err := h.db.QueryContext(c, `
		SELECT pm.id, np.nama, m.nama, COALESCE(pm.rak, ''), pm.stok_ideal,
		       COALESCE(sk.stok, 0), COALESCE(jl.qty, 0), COALESCE(dr.qty, 0), COALESCE(mt.qty, 0), COALESCE(ss.stok, 0)
		FROM produk_merk pm
		JOIN produk p ON p.id = pm.produk_id
		JOIN nama_produk np ON np.id = p.nama_produk_id
		JOIN merk m ON m.id = pm.merk_id
		LEFT JOIN (SELECT produk_merk_id, SUM(sisa) stok FROM stok_masuk WHERE store_id = ? GROUP BY produk_merk_id) sk
		       ON sk.produk_merk_id = pm.id
		LEFT JOIN (SELECT produk_merk_id, SUM(sisa) stok FROM stok_masuk WHERE store_id = ? GROUP BY produk_merk_id) ss
		       ON ss.produk_merk_id = pm.id
		LEFT JOIN (SELECT i.produk_merk_id, SUM(i.qty) qty FROM kirim_toko_item i JOIN kirim_toko k ON k.id = i.kirim_id
		           WHERE k.ke_store_id = ? AND k.status = 'dikirim' GROUP BY i.produk_merk_id) jl ON jl.produk_merk_id = pm.id
		LEFT JOIN (SELECT produk_merk_id, qty FROM kirim_draft WHERE store_id = ? AND ke_store_id = ?) dr
		       ON dr.produk_merk_id = pm.id
		LEFT JOIN (SELECT produk_merk_id, SUM(qty) qty FROM minta_toko
		           WHERE dari_store_id = ? AND ke_store_id = ? AND status = 'menunggu' AND produk_merk_id IS NOT NULL
		           GROUP BY produk_merk_id) mt ON mt.produk_merk_id = pm.id
		WHERE p.store_id = ?
		  AND (pm.stok_ideal > COALESCE(sk.stok, 0) + COALESCE(jl.qty, 0) + COALESCE(dr.qty, 0) OR mt.qty > 0)
		ORDER BY mt.qty IS NULL, np.nama, m.nama LIMIT 1000`,
		ke, sini, ke, sini, ke, ke, sini, api.KatalogID(c))
	if err != nil {
		api.Error(c, err)
		return
	}
	defer rows.Close()
	out := []orderanJSON{}
	var pmIDs []string
	for rows.Next() {
		var o orderanJSON
		if err := rows.Scan(&o.ProdukMerk, &o.Nama, &o.Merk, &o.Rak, &o.Ideal, &o.Stok, &o.Jalan, &o.Draft, &o.Diminta,
			&o.StokSini); err != nil {
			api.Error(c, err)
			return
		}
		o.Perlu = max(0, o.Ideal-o.Stok-o.Jalan-o.Draft)
		if o.Ideal > 0 {
			o.Kosong = max(0, (o.Ideal-o.Stok)*100/o.Ideal)
		}
		out = append(out, o)
		pmIDs = append(pmIDs, o.ProdukMerk)
	}
	if err := rows.Err(); err != nil {
		api.Error(c, err)
		return
	}
	mobil, err := katalog.MobilTeksByProdukMerk(c, h.db, pmIDs)
	if err != nil {
		api.Error(c, err)
		return
	}
	for i := range out {
		out[i].Mobil = mobil[out[i].ProdukMerk]
	}
	api.OK(c, out)
}

// stokRegional: GET /antar-toko/stok-regional/:pm — stok barang ini di semua toko aktif satu regional
// (popup Kirim Produk & Pilih Toko Cabang).
func (h *Handler) stokRegional(c *gin.Context) {
	pm := c.Param("pm")
	var ideal int
	var rak string
	err := h.db.QueryRowContext(c, `
		SELECT pm.stok_ideal, COALESCE(pm.rak, '') FROM produk_merk pm JOIN produk p ON p.id = pm.produk_id
		WHERE pm.id = ? AND p.store_id = ?`, pm, api.KatalogID(c)).Scan(&ideal, &rak)
	if errors.Is(err, sql.ErrNoRows) {
		api.Error(c, api.NotFound("Barang tidak ditemukan di katalog"))
		return
	}
	if err != nil {
		api.Error(c, err)
		return
	}
	rows, err := h.db.QueryContext(c, `
		SELECT s.id, s.nama, s.tipe,
		       COALESCE((SELECT SUM(x.sisa) FROM stok_masuk x WHERE x.store_id = s.id AND x.produk_merk_id = ?), 0)
		FROM stores s WHERE s.aktif = 1 AND s.id IN (`+api.TokoKelompokSQL+`)
		ORDER BY s.tipe = 'cabang', s.nama`, pm, api.KatalogID(c))
	if err != nil {
		api.Error(c, err)
		return
	}
	defer rows.Close()
	toko := []gin.H{}
	for rows.Next() {
		var id, nama, tipe string
		var stok int
		if err := rows.Scan(&id, &nama, &tipe, &stok); err != nil {
			api.Error(c, err)
			return
		}
		toko = append(toko, gin.H{"id": id, "nama": nama, "tipe": tipe, "stok": stok, "kosong": max(0, ideal-stok),
			"sini": id == api.StoreID(c)})
	}
	if err := rows.Err(); err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{"stok_ideal": ideal, "rak": rak, "toko": toko})
}

type mintaJSON struct {
	ID         string  `json:"id"`
	DariID     string  `json:"dari_id"`
	Dari       string  `json:"dari"`
	KeID       string  `json:"ke_id"`
	Ke         string  `json:"ke"`
	ProdukMerk *string `json:"produk_merk_id"`
	Nama       string  `json:"nama"`
	Mobil      string  `json:"mobil"`
	Merk       string  `json:"merk"`
	Manual     bool    `json:"manual"`
	Qty        int     `json:"qty"`
	Status     string  `json:"status"`
	Tanggal    string  `json:"tanggal"`
	Dibuat     string  `json:"dibuat_oleh"`
	NoKirim    string  `json:"no_kirim"`
	// Kode untuk file export (barcode batch terbaru / SKU) — bisa langsung di-import di Orderan dalam proses pusat.
	Kode string `json:"kode"`
	// Stok toko aktif + batch tertua (kode barcode & tanggal masuk) untuk popup Permintaan Barang di cabang.
	StokSini   int    `json:"stok_sini"`
	Barcode    string `json:"barcode"`
	TglMasukTu string `json:"tanggal_masuk"`
}

// listPermintaan: GET ?arah=masuk (diminta ke toko ini) | keluar (dibuat toko ini); ?status=menunggu|semua.
func (h *Handler) listPermintaan(c *gin.Context) {
	sini := api.StoreID(c)
	kol := "t.ke_store_id"
	if c.Query("arah") == "keluar" {
		kol = "t.dari_store_id"
	}
	where := kol + ` = ? AND t.status = 'menunggu'`
	if c.Query("status") == "semua" {
		where = kol + ` = ? AND (t.status = 'menunggu' OR t.created_at >= NOW() - INTERVAL 30 DAY)`
	}
	rows, err := h.db.QueryContext(c, `
		SELECT t.id, t.dari_store_id, d.nama, t.ke_store_id, ke.nama, t.produk_merk_id,
		       COALESCE(np.nama, t.nama_manual, ''), COALESCE(m.nama, ''), t.qty, t.status, t.created_at,
		       COALESCE(u.nama, ''), COALESCE(k.no_kirim, ''),
		       COALESCE((SELECT x.barcode FROM stok_masuk x WHERE x.produk_merk_id = t.produk_merk_id
		                 ORDER BY x.created_at DESC LIMIT 1), pm.sku, ''),
		       COALESCE((SELECT SUM(x.sisa) FROM stok_masuk x WHERE x.store_id = ? AND x.produk_merk_id = t.produk_merk_id), 0),
		       COALESCE((SELECT CONCAT(x.barcode, '|', x.tanggal_masuk) FROM stok_masuk x WHERE x.store_id = ?
		                 AND x.produk_merk_id = t.produk_merk_id AND x.sisa > 0 ORDER BY x.tanggal_masuk, x.created_at LIMIT 1), '')
		FROM minta_toko t
		JOIN stores d ON d.id = t.dari_store_id
		JOIN stores ke ON ke.id = t.ke_store_id
		LEFT JOIN produk_merk pm ON pm.id = t.produk_merk_id
		LEFT JOIN produk p ON p.id = pm.produk_id
		LEFT JOIN nama_produk np ON np.id = p.nama_produk_id
		LEFT JOIN merk m ON m.id = pm.merk_id
		LEFT JOIN users u ON u.id = t.dibuat_oleh
		LEFT JOIN kirim_toko k ON k.id = t.kirim_id
		WHERE `+where+`
		ORDER BY t.status <> 'menunggu', t.created_at DESC LIMIT 500`, sini, sini, sini)
	if err != nil {
		api.Error(c, err)
		return
	}
	defer rows.Close()
	out := []mintaJSON{}
	var pmIDs []string
	for rows.Next() {
		var x mintaJSON
		var pm sql.NullString
		var tgl time.Time
		var batch string
		if err := rows.Scan(&x.ID, &x.DariID, &x.Dari, &x.KeID, &x.Ke, &pm, &x.Nama, &x.Merk, &x.Qty, &x.Status, &tgl,
			&x.Dibuat, &x.NoKirim, &x.Kode, &x.StokSini, &batch); err != nil {
			api.Error(c, err)
			return
		}
		if pm.Valid {
			x.ProdukMerk = &pm.String
			pmIDs = append(pmIDs, pm.String)
		} else {
			x.Manual = true
		}
		if bc, t, ok := strings.Cut(batch, "|"); ok {
			x.Barcode, x.TglMasukTu = bc, t
		}
		x.Tanggal = tgl.Format("2006-01-02 15:04")
		out = append(out, x)
	}
	if err := rows.Err(); err != nil {
		api.Error(c, err)
		return
	}
	mobil, err := katalog.MobilTeksByProdukMerk(c, h.db, pmIDs)
	if err != nil {
		api.Error(c, err)
		return
	}
	for i := range out {
		if out[i].ProdukMerk != nil {
			out[i].Mobil = mobil[*out[i].ProdukMerk]
		}
	}
	api.OK(c, out)
}

// buatPermintaan: POST {items: [{ke_store_id, produk_merk_id | nama_manual, qty}]}. Dari cabang, tujuan selalu
// pusatnya (ke_store_id diabaikan); dari pusat, ke_store_id wajib cabang regionalnya.
func (h *Handler) buatPermintaan(c *gin.Context) {
	var b struct {
		Items []struct {
			KeStoreID    string `json:"ke_store_id"`
			ProdukMerkID string `json:"produk_merk_id"`
			NamaManual   string `json:"nama_manual"`
			Qty          int    `json:"qty"`
		} `json:"items"`
	}
	if !api.Bind(c, &b) {
		return
	}
	if len(b.Items) == 0 {
		api.Error(c, api.BadRequest("Belum ada barang yang diminta"))
		return
	}
	pusat := ""
	if api.TipeToko(c) == "cabang" {
		var err error
		if pusat, err = pusatSaya(c, h.db); err != nil {
			api.Error(c, err)
			return
		}
		if pusat == "" {
			api.Error(c, api.BadRequest("Toko ini belum punya toko pusat"))
			return
		}
	} else if api.TipeToko(c) != "pusat" {
		api.Error(c, api.BadRequest("Permintaan antar toko hanya untuk toko pusat / cabang"))
		return
	}
	err := h.tx(c, func(tx *sql.Tx) error {
		for _, it := range b.Items {
			ke := pusat
			if ke == "" {
				ke = it.KeStoreID
				if err := CabangTujuan(c, tx, ke); err != nil {
					return err
				}
			}
			if it.Qty < 1 {
				return api.BadRequest("Jumlah minimal 1")
			}
			var pm, manual any
			if it.ProdukMerkID != "" {
				var n int
				if err := tx.QueryRowContext(c, `
					SELECT COUNT(*) FROM produk_merk pm JOIN produk p ON p.id = pm.produk_id WHERE pm.id = ? AND p.store_id = ?`,
					it.ProdukMerkID, api.KatalogID(c)).Scan(&n); err != nil {
					return err
				}
				if n == 0 {
					return api.BadRequest("Barang tidak ditemukan di katalog")
				}
				pm = it.ProdukMerkID
			} else {
				nama := strings.TrimSpace(it.NamaManual)
				if nama == "" || len([]rune(nama)) > 150 {
					return api.BadRequest("Nama barang manual wajib diisi (maks 150 huruf)")
				}
				manual = nama
			}
			if _, err := tx.ExecContext(c, `
				INSERT INTO minta_toko (id, dari_store_id, ke_store_id, produk_merk_id, nama_manual, qty, dibuat_oleh)
				VALUES (?, ?, ?, ?, ?, ?, ?)`, uuid.NewString(), api.StoreID(c), ke, pm, manual, it.Qty, api.UserID(c)); err != nil {
				return err
			}
		}
		return nil
	})
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{"jumlah": len(b.Items)})
}

// batalPermintaan: peminta membatalkan, atau toko yang diminta menolak / menandai selesai manual (barang tulis
// manual dikirim lewat surat kirim biasa). body opsional {selesai: true}.
func (h *Handler) batalPermintaan(c *gin.Context) {
	var b struct {
		Selesai bool `json:"selesai"`
	}
	_ = c.ShouldBindJSON(&b)
	status := "batal"
	if b.Selesai {
		status = "selesai"
	}
	sini := api.StoreID(c)
	res, err := h.db.ExecContext(c, `
		UPDATE minta_toko SET status = ?, selesai_at = NOW()
		WHERE id = ? AND status = 'menunggu' AND (dari_store_id = ? OR ke_store_id = ?)`, status, c.Param("id"), sini, sini)
	if err != nil {
		api.Error(c, err)
		return
	}
	if n, _ := res.RowsAffected(); n == 0 {
		api.Error(c, api.NotFound("Permintaan tidak ditemukan atau sudah diproses"))
		return
	}
	api.OK(c, gin.H{"status": status})
}

// kirimPermintaan: cabang memenuhi permintaan pusat. POST {ids, qty: {id: jumlah}} — jumlah boleh kurang dari
// yang diminta (stok tidak cukup); permintaan ditandai selesai dengan surat kirim jenis "permintaan".
func (h *Handler) kirimPermintaan(c *gin.Context) {
	var b struct {
		IDs     []string       `json:"ids"`
		Qty     map[string]int `json:"qty"`
		Catatan string         `json:"catatan"`
		Koli    *int           `json:"koli"`
		Kurir   string         `json:"kurir"`
	}
	if !api.Bind(c, &b) {
		return
	}
	if len(b.IDs) == 0 {
		api.Error(c, api.BadRequest("Pilih permintaan yang dikirim"))
		return
	}
	sini := api.StoreID(c)
	jumlah := map[string]int{}
	var urut []string
	var ids []any
	pusat := ""
	for _, id := range b.IDs {
		var dari string
		var pm sql.NullString
		var qty int
		err := h.db.QueryRowContext(c, `
			SELECT dari_store_id, produk_merk_id, qty FROM minta_toko WHERE id = ? AND ke_store_id = ? AND status = 'menunggu'`,
			id, sini).Scan(&dari, &pm, &qty)
		if errors.Is(err, sql.ErrNoRows) {
			api.Error(c, api.NotFound("Permintaan tidak ditemukan atau sudah diproses"))
			return
		}
		if err != nil {
			api.Error(c, err)
			return
		}
		if !pm.Valid {
			api.Error(c, api.BadRequest("Barang tulis manual tidak bisa dikirim otomatis; kirim lewat Retur/kirim Barang"))
			return
		}
		if pusat != "" && dari != pusat {
			api.Error(c, api.BadRequest("Permintaan dari toko berbeda tidak bisa digabung"))
			return
		}
		pusat = dari
		if v, ok := b.Qty[id]; ok {
			qty = v
		}
		if qty < 1 {
			continue
		}
		if _, ok := jumlah[pm.String]; !ok {
			urut = append(urut, pm.String)
		}
		jumlah[pm.String] += qty
		ids = append(ids, id)
	}
	kb := kirimBody{KeStoreID: pusat, Catatan: b.Catatan, Koli: b.Koli, Kurir: b.Kurir, Jenis: "permintaan"}
	for _, pm := range urut {
		kb.Items = append(kb.Items, kirimItem{ProdukMerkID: pm, Qty: jumlah[pm]})
	}
	id, no, err := h.buatKirim(c, kb, func(tx *sql.Tx, kirimID string) error {
		return tandaiMinta(c, tx, kirimID, `id IN (?`+strings.Repeat(", ?", len(ids)-1)+`)`, ids...)
	})
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{"id": id, "no_kirim": no})
}

// tandaiMinta: permintaan yang menunggu (sesuai syarat) selesai dengan surat kirim kirimID.
func tandaiMinta(c *gin.Context, tx *sql.Tx, kirimID, syarat string, args ...any) error {
	_, err := tx.ExecContext(c, `
		UPDATE minta_toko SET status = 'selesai', selesai_at = NOW(), kirim_id = ?
		WHERE status = 'menunggu' AND `+syarat, append([]any{kirimID}, args...)...)
	return err
}

// returKePusat: cabang mengembalikan barang ke pusat. POST {items: [{produk_merk_id, qty}], catatan, koli, kurir}.
func (h *Handler) returKePusat(c *gin.Context) {
	var b kirimBody
	if !api.Bind(c, &b) {
		return
	}
	pusat, err := pusatSaya(c, h.db)
	if err != nil {
		api.Error(c, err)
		return
	}
	b.KeStoreID, b.Jenis = pusat, "retur"
	id, no, err := h.buatKirim(c, b, nil)
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{"id": id, "no_kirim": no})
}
