package order

import (
	"database/sql"
	"encoding/json"
	"errors"
	"math"
	"strings"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"

	"github.com/rakapos/backend/internal/api"
	"github.com/rakapos/backend/internal/katalog"
)

// Orderan dalam proses (PDF hal. 66-67): pusat menyiapkan daftar barang untuk satu cabang (tambah manual, scan
// barcode, import file), mengatur laba (satu-satu atau Terapkan Laba Massal), lalu Kirim Barang → surat kirim biasa.
// Stok belum berkurang selama masih di daftar ini.

func (h *Handler) registerOrderanProses(r gin.IRouter) {
	r.GET("/antar-toko/draft", h.listDraft)
	r.POST("/antar-toko/draft", h.tambahDraft)
	r.POST("/antar-toko/draft/import", h.importDraft)
	r.POST("/antar-toko/draft/laba", h.labaMassalDraft)
	r.POST("/antar-toko/draft/kirim", h.kirimDraft)
	r.PUT("/antar-toko/draft/:id", h.ubahDraft)
	r.DELETE("/antar-toko/draft/:id", h.hapusDraft)
	r.GET("/antar-toko/barang", h.cariKode)
	r.GET("/antar-toko/laba-massal", h.listLabaMassal)
	r.PUT("/antar-toko/laba-massal", h.simpanLabaMassal)
	r.DELETE("/antar-toko/laba-massal/:id", h.hapusLabaMassal)
}

// cocokKode: barcode label (lengkap / awalan yang tercetak di nota), SKU, atau kode barcode produk+merk — sama
// seperti scan di kasir.
const cocokKode = `(pm.sku = ? OR CONCAT(np.kode_barcode, m.kode_barcode) = ?
	OR EXISTS (SELECT 1 FROM stok_masuk s WHERE s.produk_merk_id = pm.id AND s.barcode = ?)
	OR (CHAR_LENGTH(?) >= 5 AND EXISTS (SELECT 1 FROM stok_masuk s WHERE s.produk_merk_id = pm.id AND s.barcode LIKE ?)))`

func argKode(kode string) []any {
	awalan := strings.NewReplacer(`\`, `\\`, `%`, `\%`, `_`, `\_`).Replace(kode) + "%"
	return []any{kode, kode, kode, kode, awalan}
}

// cariPM mencari satu barang katalog dari kode; error kalau tidak ada atau lebih dari satu barang cocok.
func (h *Handler) cariPM(c *gin.Context, kode string) (string, error) {
	kode = strings.TrimSpace(kode)
	if kode == "" {
		return "", api.BadRequest("Kode kosong")
	}
	rows, err := h.db.QueryContext(c, `
		SELECT DISTINCT pm.id FROM produk_merk pm
		JOIN produk p ON p.id = pm.produk_id JOIN nama_produk np ON np.id = p.nama_produk_id JOIN merk m ON m.id = pm.merk_id
		WHERE p.store_id = ? AND `+cocokKode+` LIMIT 2`, append([]any{api.KatalogID(c)}, argKode(kode)...)...)
	if err != nil {
		return "", err
	}
	defer rows.Close()
	var ids []string
	for rows.Next() {
		var id string
		if err := rows.Scan(&id); err != nil {
			return "", err
		}
		ids = append(ids, id)
	}
	if err := rows.Err(); err != nil {
		return "", err
	}
	switch len(ids) {
	case 0:
		return "", api.NotFound("Barang dengan kode " + kode + " tidak ditemukan")
	case 1:
		return ids[0], nil
	}
	return "", api.BadRequest("Kode " + kode + " cocok dengan lebih dari satu barang, pakai barcode lengkap")
}

// cariKode: GET /antar-toko/barang?kode= — untuk scan di popup Tambah Orderan Manual.
func (h *Handler) cariKode(c *gin.Context) {
	pm, err := h.cariPM(c, c.Query("kode"))
	if err != nil {
		api.Error(c, err)
		return
	}
	var nama, merk string
	var stok int
	if err := h.db.QueryRowContext(c, `
		SELECT np.nama, m.nama,
		       COALESCE((SELECT SUM(s.sisa) FROM stok_masuk s WHERE s.store_id = ? AND s.produk_merk_id = pm.id), 0)
		FROM produk_merk pm JOIN produk p ON p.id = pm.produk_id JOIN nama_produk np ON np.id = p.nama_produk_id
		JOIN merk m ON m.id = pm.merk_id WHERE pm.id = ?`, api.StoreID(c), pm).Scan(&nama, &merk, &stok); err != nil {
		api.Error(c, err)
		return
	}
	mobil, err := katalog.MobilTeksByProdukMerk(c, h.db, []string{pm})
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{"produk_merk_id": pm, "nama": nama, "mobil": mobil[pm], "merk": merk, "stok": stok})
}

type draftJSON struct {
	ID         string  `json:"id"`
	ProdukMerk string  `json:"produk_merk_id"`
	Nama       string  `json:"nama"`
	Mobil      string  `json:"mobil"`
	Merk       string  `json:"merk"`
	Barcode    string  `json:"barcode"`
	Qty        int     `json:"qty"`
	Laba       int64   `json:"laba"`
	LabaPersen float64 `json:"laba_persen"`
	StokSini   int     `json:"stok_sini"`
	StokCabang int     `json:"stok_cabang"`
	StokIdeal  int     `json:"stok_ideal"`
	// Taksiran dari batch FIFO saat ini (per unit rata-rata & total); angka pasti dihitung saat Kirim Barang.
	Modal      int64 `json:"modal"`
	Jual       int64 `json:"jual"`
	TotalModal int64 `json:"total_modal"`
	TotalJual  int64 `json:"total_jual"`
}

type batchModal struct {
	sisa  int
	modal int64
}

// taksirFIFO: total modal & jual untuk qty unit dari batch tertua dulu (sama seperti ambilFIFO).
// Kalau stok kurang, unit sisanya ditaksir dengan modal batch terakhir.
func taksirFIFO(bs []batchModal, qty int, laba int64, persen float64) (modal, jual int64) {
	sisa := qty
	for i, b := range bs {
		if sisa <= 0 {
			break
		}
		n := min(b.sisa, sisa)
		if i == len(bs)-1 {
			n = sisa
		}
		modal += b.modal * int64(n)
		jual += hargaJualCabang(b.modal, laba, persen) * int64(n)
		sisa -= n
	}
	return modal, jual
}

func bagi(total int64, n int) int64 {
	if n <= 0 {
		return 0
	}
	return int64(math.Round(float64(total) / float64(n)))
}

func (h *Handler) bacaDraft(c *gin.Context, ke string) ([]draftJSON, error) {
	sini := api.StoreID(c)
	rows, err := h.db.QueryContext(c, `
		SELECT d.id, d.produk_merk_id, np.nama, m.nama, d.qty, d.laba, d.laba_persen,
		       COALESCE((SELECT SUM(s.sisa) FROM stok_masuk s WHERE s.store_id = d.store_id AND s.produk_merk_id = d.produk_merk_id), 0),
		       COALESCE((SELECT SUM(s.sisa) FROM stok_masuk s WHERE s.store_id = d.ke_store_id AND s.produk_merk_id = d.produk_merk_id), 0),
		       COALESCE(km.stok_ideal, pm.stok_ideal),
		       COALESCE((SELECT s.barcode FROM stok_masuk s WHERE s.store_id = d.store_id AND s.produk_merk_id = d.produk_merk_id
		                 AND s.sisa > 0 ORDER BY s.tanggal_masuk, s.created_at LIMIT 1), '')
		FROM kirim_draft d
		JOIN produk_merk pm ON pm.id = d.produk_merk_id
		JOIN produk p ON p.id = pm.produk_id
		JOIN nama_produk np ON np.id = p.nama_produk_id
		JOIN merk m ON m.id = pm.merk_id
		LEFT JOIN kelompok_merk km ON km.id = pm.kelompok_id
		WHERE d.store_id = ? AND d.ke_store_id = ?
		ORDER BY d.created_at, np.nama, m.nama`, sini, ke)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []draftJSON{}
	var pmIDs []string
	for rows.Next() {
		var d draftJSON
		if err := rows.Scan(&d.ID, &d.ProdukMerk, &d.Nama, &d.Merk, &d.Qty, &d.Laba, &d.LabaPersen,
			&d.StokSini, &d.StokCabang, &d.StokIdeal, &d.Barcode); err != nil {
			return nil, err
		}
		out = append(out, d)
		pmIDs = append(pmIDs, d.ProdukMerk)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	if len(out) == 0 {
		return out, nil
	}
	mobil, err := katalog.MobilTeksByProdukMerk(c, h.db, pmIDs)
	if err != nil {
		return nil, err
	}
	batch, err := h.batchDraft(c, sini, ke)
	if err != nil {
		return nil, err
	}
	for i := range out {
		d := &out[i]
		d.Mobil = mobil[d.ProdukMerk]
		d.TotalModal, d.TotalJual = taksirFIFO(batch[d.ProdukMerk], d.Qty, d.Laba, d.LabaPersen)
		d.Modal, d.Jual = bagi(d.TotalModal, d.Qty), bagi(d.TotalJual, d.Qty)
	}
	return out, nil
}

// batchDraft: batch stok toko ini (FIFO) untuk barang-barang di daftar cabang ke.
func (h *Handler) batchDraft(c *gin.Context, sini, ke string) (map[string][]batchModal, error) {
	rows, err := h.db.QueryContext(c, `
		SELECT s.produk_merk_id, s.sisa, s.harga_modal FROM stok_masuk s
		WHERE s.store_id = ? AND s.sisa > 0
		  AND s.produk_merk_id IN (SELECT produk_merk_id FROM kirim_draft WHERE store_id = ? AND ke_store_id = ?)
		ORDER BY s.produk_merk_id, s.tanggal_masuk, s.created_at`, sini, sini, ke)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := map[string][]batchModal{}
	for rows.Next() {
		var pm string
		var b batchModal
		if err := rows.Scan(&pm, &b.sisa, &b.modal); err != nil {
			return nil, err
		}
		out[pm] = append(out[pm], b)
	}
	return out, rows.Err()
}

func (h *Handler) kirimDraftList(c *gin.Context, ke string) {
	out, err := h.bacaDraft(c, ke)
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, out)
}

func (h *Handler) listDraft(c *gin.Context) {
	ke := c.Query("ke")
	if err := CabangTujuan(c, h.db, ke); err != nil {
		api.Error(c, err)
		return
	}
	h.kirimDraftList(c, ke)
}

// tambahSatu menambah qty (bukan mengganti) — scan barcode berulang = jumlah bertambah.
func (h *Handler) tambahSatu(c *gin.Context, tx *sql.Tx, ke, pm string, qty int) error {
	var ada int
	if err := tx.QueryRowContext(c, `
		SELECT COUNT(*) FROM produk_merk pm JOIN produk p ON p.id = pm.produk_id WHERE pm.id = ? AND p.store_id = ?`,
		pm, api.KatalogID(c)).Scan(&ada); err != nil {
		return err
	}
	if ada == 0 {
		return api.BadRequest("Barang tidak ditemukan di katalog")
	}
	_, err := tx.ExecContext(c, `
		INSERT INTO kirim_draft (id, store_id, ke_store_id, produk_merk_id, qty) VALUES (?, ?, ?, ?, ?)
		ON DUPLICATE KEY UPDATE qty = qty + VALUES(qty)`, uuid.NewString(), api.StoreID(c), ke, pm, qty)
	return err
}

// tambahDraft: POST {ke_store_id, items: [{produk_merk_id, qty}]} — hasil popup Tambah Orderan Manual.
func (h *Handler) tambahDraft(c *gin.Context) {
	var b struct {
		KeStoreID string `json:"ke_store_id"`
		Items     []struct {
			ProdukMerkID string `json:"produk_merk_id"`
			Qty          int    `json:"qty"`
		} `json:"items"`
	}
	if !api.Bind(c, &b) {
		return
	}
	if err := CabangTujuan(c, h.db, b.KeStoreID); err != nil {
		api.Error(c, err)
		return
	}
	if err := h.tx(c, func(tx *sql.Tx) error {
		for _, it := range b.Items {
			if it.Qty < 1 {
				continue
			}
			if err := h.tambahSatu(c, tx, b.KeStoreID, it.ProdukMerkID, it.Qty); err != nil {
				return err
			}
		}
		return nil
	}); err != nil {
		api.Error(c, err)
		return
	}
	h.kirimDraftList(c, b.KeStoreID)
}

// importDraft: POST {ke_store_id, baris: [{kode, qty}]} — import file orderan & scan barcode (qty 1).
// Baris yang kodenya tidak dikenali dilewati dan dilaporkan; yang lain tetap masuk.
func (h *Handler) importDraft(c *gin.Context) {
	var b struct {
		KeStoreID string `json:"ke_store_id"`
		Baris     []struct {
			Kode string `json:"kode"`
			Qty  int    `json:"qty"`
		} `json:"baris"`
	}
	if !api.Bind(c, &b) {
		return
	}
	if err := CabangTujuan(c, h.db, b.KeStoreID); err != nil {
		api.Error(c, err)
		return
	}
	if len(b.Baris) > 2000 {
		api.Error(c, api.BadRequest("Maksimal 2000 baris sekali import"))
		return
	}
	type gagal struct {
		Baris  int    `json:"baris"`
		Kode   string `json:"kode"`
		Alasan string `json:"alasan"`
	}
	tambah := map[string]int{}
	var urut []string
	salah := []gagal{}
	for i, r := range b.Baris {
		if r.Qty < 1 {
			salah = append(salah, gagal{i + 1, r.Kode, "Jumlah minimal 1"})
			continue
		}
		pm, err := h.cariPM(c, r.Kode)
		if err != nil {
			var ae *api.Err
			if !errors.As(err, &ae) {
				api.Error(c, err)
				return
			}
			salah = append(salah, gagal{i + 1, r.Kode, ae.Pesan})
			continue
		}
		if _, ok := tambah[pm]; !ok {
			urut = append(urut, pm)
		}
		tambah[pm] += r.Qty
	}
	if err := h.tx(c, func(tx *sql.Tx) error {
		for _, pm := range urut {
			if err := h.tambahSatu(c, tx, b.KeStoreID, pm, tambah[pm]); err != nil {
				return err
			}
		}
		return nil
	}); err != nil {
		api.Error(c, err)
		return
	}
	items, err := h.bacaDraft(c, b.KeStoreID)
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{"items": items, "masuk": len(b.Baris) - len(salah), "gagal": salah})
}

// draftMilikSini: ke_store_id baris draft milik toko aktif (NotFound kalau bukan).
func (h *Handler) draftMilikSini(c *gin.Context, id string) (string, error) {
	var ke string
	err := h.db.QueryRowContext(c, `SELECT ke_store_id FROM kirim_draft WHERE id = ? AND store_id = ?`,
		id, api.StoreID(c)).Scan(&ke)
	if errors.Is(err, sql.ErrNoRows) {
		return "", api.NotFound("Barang tidak ada di orderan dalam proses")
	}
	return ke, err
}

func cekLaba(laba int64, persen float64) error {
	if laba < 0 || persen < 0 || persen > 1000 {
		return api.BadRequest("Laba ke cabang tidak boleh negatif")
	}
	return nil
}

// ubahDraft: PUT {qty, laba, laba_persen} (popup Edit Barang).
func (h *Handler) ubahDraft(c *gin.Context) {
	var b struct {
		Qty        int     `json:"qty"`
		Laba       int64   `json:"laba"`
		LabaPersen float64 `json:"laba_persen"`
	}
	if !api.Bind(c, &b) {
		return
	}
	if b.Qty < 1 {
		api.Error(c, api.BadRequest("Jumlah minimal 1"))
		return
	}
	if err := cekLaba(b.Laba, b.LabaPersen); err != nil {
		api.Error(c, err)
		return
	}
	ke, err := h.draftMilikSini(c, c.Param("id"))
	if err != nil {
		api.Error(c, err)
		return
	}
	if b.LabaPersen > 0 {
		b.Laba = 0
	}
	if _, err := h.db.ExecContext(c, `UPDATE kirim_draft SET qty = ?, laba = ?, laba_persen = ? WHERE id = ?`,
		b.Qty, b.Laba, b.LabaPersen, c.Param("id")); err != nil {
		api.Error(c, err)
		return
	}
	h.kirimDraftList(c, ke)
}

func (h *Handler) hapusDraft(c *gin.Context) {
	ke, err := h.draftMilikSini(c, c.Param("id"))
	if err != nil {
		api.Error(c, err)
		return
	}
	if _, err := h.db.ExecContext(c, `DELETE FROM kirim_draft WHERE id = ?`, c.Param("id")); err != nil {
		api.Error(c, err)
		return
	}
	h.kirimDraftList(c, ke)
}

// AturanLaba: modal per unit dalam [Dari, Sampai) → laba Rp, atau persen kalau Persen > 0. Sampai 0 = tanpa batas.
type AturanLaba struct {
	Dari   int64   `json:"dari"`
	Sampai int64   `json:"sampai"`
	Laba   int64   `json:"laba"`
	Persen float64 `json:"persen"`
}

func validasiAturan(a []AturanLaba) error {
	if len(a) == 0 {
		return api.BadRequest("Isi minimal satu aturan laba")
	}
	if len(a) > 50 {
		return api.BadRequest("Maksimal 50 aturan")
	}
	for _, x := range a {
		if x.Dari < 0 || (x.Sampai != 0 && x.Sampai <= x.Dari) {
			return api.BadRequest("Rentang harga tidak valid (sampai harus lebih besar dari dari)")
		}
		if err := cekLaba(x.Laba, x.Persen); err != nil {
			return err
		}
	}
	return nil
}

func cariAturan(a []AturanLaba, modal int64) (AturanLaba, bool) {
	for _, x := range a {
		if modal >= x.Dari && (x.Sampai == 0 || modal < x.Sampai) {
			return x, true
		}
	}
	return AturanLaba{}, false
}

// labaMassalDraft: POST {ke_store_id, ids (kosong = semua), aturan} — Terapkan Laba Massal. Rentang dicocokkan
// dengan modal per unit (taksiran FIFO); barang yang modalnya di luar semua rentang tidak diubah.
func (h *Handler) labaMassalDraft(c *gin.Context) {
	var b struct {
		KeStoreID string       `json:"ke_store_id"`
		IDs       []string     `json:"ids"`
		Aturan    []AturanLaba `json:"aturan"`
	}
	if !api.Bind(c, &b) {
		return
	}
	if err := CabangTujuan(c, h.db, b.KeStoreID); err != nil {
		api.Error(c, err)
		return
	}
	if err := validasiAturan(b.Aturan); err != nil {
		api.Error(c, err)
		return
	}
	pilih := map[string]bool{}
	for _, id := range b.IDs {
		pilih[id] = true
	}
	items, err := h.bacaDraft(c, b.KeStoreID)
	if err != nil {
		api.Error(c, err)
		return
	}
	berubah, lewat := 0, 0
	if err := h.tx(c, func(tx *sql.Tx) error {
		for _, d := range items {
			if len(pilih) > 0 && !pilih[d.ID] {
				continue
			}
			a, ok := cariAturan(b.Aturan, d.Modal)
			if !ok {
				lewat++
				continue
			}
			laba := a.Laba
			if a.Persen > 0 {
				laba = 0
			}
			if _, err := tx.ExecContext(c, `UPDATE kirim_draft SET laba = ?, laba_persen = ? WHERE id = ?`,
				laba, a.Persen, d.ID); err != nil {
				return err
			}
			berubah++
		}
		return nil
	}); err != nil {
		api.Error(c, err)
		return
	}
	items, err = h.bacaDraft(c, b.KeStoreID)
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{"items": items, "diubah": berubah, "dilewati": lewat})
}

// kirimDraft: POST {ke_store_id, ids (kosong = semua), koli, staf_gudang, kurir, catatan} — Kirim Barang.
// Baris yang dikirim dihapus dari daftar di transaksi yang sama.
func (h *Handler) kirimDraft(c *gin.Context) {
	var b struct {
		kirimBody
		IDs []string `json:"ids"`
	}
	if !api.Bind(c, &b) {
		return
	}
	if err := CabangTujuan(c, h.db, b.KeStoreID); err != nil {
		api.Error(c, err)
		return
	}
	pilih := map[string]bool{}
	for _, id := range b.IDs {
		pilih[id] = true
	}
	items, err := h.bacaDraft(c, b.KeStoreID)
	if err != nil {
		api.Error(c, err)
		return
	}
	var ids, pms []any
	b.Items = nil
	for _, d := range items {
		if len(pilih) > 0 && !pilih[d.ID] {
			continue
		}
		b.Items = append(b.Items, kirimItem{ProdukMerkID: d.ProdukMerk, Qty: d.Qty, Laba: d.Laba, LabaPersen: d.LabaPersen})
		ids = append(ids, d.ID)
		pms = append(pms, d.ProdukMerk)
	}
	id, no, err := h.buatKirim(c, b.kirimBody, func(tx *sql.Tx, kirimID string) error {
		if _, err := tx.ExecContext(c, `DELETE FROM kirim_draft WHERE store_id = ? AND id IN (?`+
			strings.Repeat(", ?", len(ids)-1)+`)`, append([]any{api.StoreID(c)}, ids...)...); err != nil {
			return err
		}
		// Permintaan cabang untuk barang-barang ini ikut selesai.
		return tandaiMinta(c, tx, kirimID, `dari_store_id = ? AND ke_store_id = ? AND produk_merk_id IN (?`+
			strings.Repeat(", ?", len(pms)-1)+`)`, append([]any{b.KeStoreID, api.StoreID(c)}, pms...)...)
	})
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{"id": id, "no_kirim": no})
}

// ---------------------------------------------------------------- Settingan laba massal

type labaMassalJSON struct {
	ID     string       `json:"id"`
	Nama   string       `json:"nama"`
	Aturan []AturanLaba `json:"aturan"`
}

func (h *Handler) bacaLabaMassal(c *gin.Context) ([]labaMassalJSON, error) {
	rows, err := h.db.QueryContext(c, `SELECT id, nama, aturan FROM laba_massal WHERE store_id = ? ORDER BY nama`,
		api.StoreID(c))
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []labaMassalJSON{}
	for rows.Next() {
		var x labaMassalJSON
		var raw []byte
		if err := rows.Scan(&x.ID, &x.Nama, &raw); err != nil {
			return nil, err
		}
		if err := json.Unmarshal(raw, &x.Aturan); err != nil {
			x.Aturan = []AturanLaba{}
		}
		out = append(out, x)
	}
	return out, rows.Err()
}

func (h *Handler) kirimLabaMassal(c *gin.Context) {
	out, err := h.bacaLabaMassal(c)
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, out)
}

func (h *Handler) listLabaMassal(c *gin.Context) { h.kirimLabaMassal(c) }

// simpanLabaMassal: PUT {nama, aturan} — Simpan Settingan (nama sama = ditimpa).
func (h *Handler) simpanLabaMassal(c *gin.Context) {
	var b struct {
		Nama   string       `json:"nama"`
		Aturan []AturanLaba `json:"aturan"`
	}
	if !api.Bind(c, &b) {
		return
	}
	b.Nama = strings.TrimSpace(b.Nama)
	if b.Nama == "" || len([]rune(b.Nama)) > 50 {
		api.Error(c, api.BadRequest("Nama settingan wajib diisi (maks 50 huruf)"))
		return
	}
	if err := validasiAturan(b.Aturan); err != nil {
		api.Error(c, err)
		return
	}
	raw, _ := json.Marshal(b.Aturan)
	if _, err := h.db.ExecContext(c, `
		INSERT INTO laba_massal (id, store_id, nama, aturan) VALUES (?, ?, ?, ?)
		ON DUPLICATE KEY UPDATE aturan = VALUES(aturan)`, uuid.NewString(), api.StoreID(c), b.Nama, raw); err != nil {
		api.Error(c, err)
		return
	}
	h.kirimLabaMassal(c)
}

func (h *Handler) hapusLabaMassal(c *gin.Context) {
	if _, err := h.db.ExecContext(c, `DELETE FROM laba_massal WHERE id = ? AND store_id = ?`,
		c.Param("id"), api.StoreID(c)); err != nil {
		api.Error(c, err)
		return
	}
	h.kirimLabaMassal(c)
}
