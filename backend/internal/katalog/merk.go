package katalog

import (
	"context"
	"database/sql"
	"fmt"
	"strings"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/rakapos/backend/internal/api"
)

type merkBody struct {
	MerkID               string `json:"merk_id"`
	HargaPasaran         *int64 `json:"harga_pasaran"`
	HargaBengkel         *int64 `json:"harga_bengkel"`
	StokIdeal            *int   `json:"stok_ideal"`
	StokIdealMinimal     *int   `json:"stok_ideal_minimal"`
	StokIdealOtomatis    *bool  `json:"stok_ideal_otomatis"`
	HargaPasaranOtomatis *bool  `json:"harga_pasaran_otomatis"`
	// ModalOtomatis false = modal yang tampil di penjualan memakai ModalManual (wajib > 0).
	ModalOtomatis *bool   `json:"modal_otomatis"`
	ModalManual   *int64  `json:"modal_manual"`
	SKU           *string `json:"sku"`
	Rak           *string `json:"rak"`
	// nil = tidak diubah; berisi = mengganti semua harga per mobil merk ini.
	HargaMobil *[]hargaMobilBody `json:"harga_mobil"`
	// nil = tidak diubah; berisi = mengganti semua harga tambahan (Bengkel / Grosir / Oper toko ...).
	HargaLain *[]HargaLain `json:"harga_lain"`
}

// simpanTambahan: harga per mobil & harga tambahan setelah baris produk_merk dibuat / diubah.
func (b merkBody) simpanTambahan(ctx context.Context, tx *sql.Tx, produkID, pmID string) error {
	if b.HargaMobil != nil {
		if err := simpanHargaMobil(ctx, tx, produkID, pmID, *b.HargaMobil); err != nil {
			return err
		}
	}
	switch {
	case b.HargaLain != nil:
		return simpanHargaLain(ctx, tx, pmID, *b.HargaLain)
	case b.HargaBengkel != nil:
		return simpanBengkelLama(ctx, tx, pmID, *b.HargaBengkel)
	}
	return nil
}

func (b merkBody) validasi() error {
	switch {
	case b.HargaPasaran != nil && *b.HargaPasaran < 0,
		b.HargaBengkel != nil && *b.HargaBengkel < 0,
		b.StokIdeal != nil && *b.StokIdeal < 0:
		return api.BadRequest("Harga dan stok ideal tidak boleh negatif")
	}
	return nil
}

// produkMerk mengembalikan produk_id kalau produk_merk milik store ini.
func (h *Handler) produkMerk(ctx context.Context, q querier, id, storeID string) (string, error) {
	var produkID string
	err := q.QueryRowContext(ctx, `
		SELECT pm.produk_id FROM produk_merk pm JOIN produk p ON p.id = pm.produk_id
		WHERE pm.id = ? AND p.store_id = ?`, id, storeID).Scan(&produkID)
	if err == sql.ErrNoRows {
		return "", api.NotFound("Merk tidak ditemukan")
	}
	return produkID, err
}

func (h *Handler) tambahMerk(c *gin.Context) {
	var b merkBody
	if !api.Bind(c, &b) {
		return
	}
	storeID, produkID := api.KatalogID(c), c.Param("id")
	if err := b.validasi(); err != nil {
		api.Error(c, err)
		return
	}
	if !ada(c, h.db, `SELECT COUNT(*) FROM produk WHERE id = ? AND store_id = ?`, produkID, storeID) {
		api.Error(c, api.NotFound("Produk tidak ditemukan"))
		return
	}
	if !ada(c, h.db, `SELECT COUNT(*) FROM merk WHERE id = ? AND store_id = ?`, b.MerkID, storeID) {
		api.Error(c, api.BadRequest("Merk wajib dipilih"))
		return
	}
	if ada(c, h.db, `SELECT COUNT(*) FROM produk_merk WHERE produk_id = ? AND merk_id = ?`, produkID, b.MerkID) {
		api.Error(c, api.Conflict("Merk sudah ada di produk ini"))
		return
	}

	if b.HargaPasaran != nil {
		if err := h.bulatkanPasaran(c, b.HargaPasaranOtomatis != nil && *b.HargaPasaranOtomatis, b.HargaPasaran); err != nil {
			api.Error(c, err)
			return
		}
	}
	var harga, bengkel int64
	var ideal int
	if b.HargaPasaran != nil {
		harga = *b.HargaPasaran
	}
	if b.HargaBengkel != nil {
		bengkel = *b.HargaBengkel
	}
	if b.StokIdeal != nil {
		ideal = *b.StokIdeal
	}
	// Stok ideal yang diisi manual berarti owner tidak mau angka itu ditimpa hitungan otomatis.
	otomatis := ideal == 0
	if b.StokIdealOtomatis != nil {
		otomatis = *b.StokIdealOtomatis
	}
	var tglHarga any
	if harga > 0 {
		tglHarga = hariIni()
	}
	hargaOtomatis := b.HargaPasaranOtomatis != nil && *b.HargaPasaranOtomatis

	id := uuid.NewString()
	err := h.tx(c, func(tx *sql.Tx) error {
		if _, err := tx.ExecContext(c, `
			INSERT INTO produk_merk (id, produk_id, merk_id, harga_pasaran, harga_pasaran_tanggal, harga_pasaran_diubah,
			                         harga_pasaran_otomatis, harga_bengkel, stok_ideal, stok_ideal_otomatis, stok_ideal_tanggal, sku, rak)
			VALUES (?, ?, ?, ?, ?, IF(? IS NULL, NULL, NOW()), ?, ?, ?, ?, ?, ?, ?)`,
			id, produkID, b.MerkID, harga, tglHarga, tglHarga, hargaOtomatis, bengkel, ideal, otomatis, tanggalKalau(ideal > 0),
			strPtrOrNil(b.SKU), strPtrOrNil(b.Rak)); err != nil {
			return err
		}
		return b.simpanTambahan(c, tx, produkID, id)
	})
	if err != nil {
		api.Error(c, err)
		return
	}
	h.kirimMerk(c, produkID, id)
}

func (h *Handler) kirimMerk(c *gin.Context, produkID, pmID string) {
	d, err := h.detailProduk(c, api.KatalogID(c), api.StoreID(c), produkID)
	if err != nil {
		api.Error(c, err)
		return
	}
	all := append([]merkDetail{}, d.Merk...)
	for _, k := range d.Kelompok {
		all = append(all, k.Merk...)
	}
	for _, m := range all {
		if m.ID == pmID {
			api.OK(c, m)
			return
		}
	}
	api.Error(c, api.NotFound("Merk tidak ditemukan"))
}

func (h *Handler) ubahMerk(c *gin.Context) {
	var b merkBody
	if !api.Bind(c, &b) {
		return
	}
	if err := b.validasi(); err != nil {
		api.Error(c, err)
		return
	}
	id := c.Param("id")
	produkID, err := h.produkMerk(c, h.db, id, api.KatalogID(c))
	if err != nil {
		api.Error(c, err)
		return
	}
	if b.HargaPasaran != nil {
		otomatis := b.HargaPasaranOtomatis != nil && *b.HargaPasaranOtomatis
		if b.HargaPasaranOtomatis == nil {
			otomatis = ada(c, h.db, `SELECT COUNT(*) FROM produk_merk WHERE id = ? AND harga_pasaran_otomatis = 1`, id)
		}
		if err := h.bulatkanPasaran(c, otomatis, b.HargaPasaran); err != nil {
			api.Error(c, err)
			return
		}
	}

	var sets []string
	var args []any
	set := func(col string, v any) {
		sets = append(sets, col+" = ?")
		args = append(args, v)
	}
	if b.HargaPasaran != nil {
		set("harga_pasaran", *b.HargaPasaran)
		set("harga_pasaran_tanggal", hariIni())
		sets = append(sets, "harga_pasaran_diubah = NOW()")
	}
	if b.HargaPasaranOtomatis != nil {
		set("harga_pasaran_otomatis", *b.HargaPasaranOtomatis)
	}
	if b.HargaBengkel != nil {
		set("harga_bengkel", *b.HargaBengkel)
	}
	if b.ModalOtomatis != nil {
		if *b.ModalOtomatis {
			sets = append(sets, "modal_manual = NULL", "modal_manual_tanggal = NULL")
		} else {
			if b.ModalManual == nil || *b.ModalManual <= 0 {
				api.Error(c, api.BadRequest("Isi harga modal atau centang Dihitung Otomatis"))
				return
			}
			// Tanggal hanya berganti kalau angkanya berubah (kolom tanggal di-set sebelum angkanya).
			sets = append(sets, "modal_manual_tanggal = IF(modal_manual <=> ?, modal_manual_tanggal, CURDATE())")
			args = append(args, *b.ModalManual)
			set("modal_manual", *b.ModalManual)
		}
	}
	if b.StokIdeal != nil {
		set("stok_ideal", *b.StokIdeal)
		set("stok_ideal_tanggal", hariIni())
		if b.StokIdealOtomatis == nil {
			set("stok_ideal_otomatis", false)
		}
	}
	if b.StokIdealOtomatis != nil {
		set("stok_ideal_otomatis", *b.StokIdealOtomatis)
	}
	if b.StokIdealMinimal != nil {
		if *b.StokIdealMinimal < 0 {
			api.Error(c, api.BadRequest("Stok ideal minimal tidak boleh negatif"))
			return
		}
		set("stok_ideal_minimal", *b.StokIdealMinimal)
	}
	if b.SKU != nil {
		set("sku", strPtrOrNil(b.SKU))
	}
	if b.Rak != nil {
		set("rak", strPtrOrNil(b.Rak))
	}
	err = h.tx(c, func(tx *sql.Tx) error {
		if len(sets) > 0 {
			if _, err := tx.ExecContext(c, `UPDATE produk_merk SET `+strings.Join(sets, ", ")+` WHERE id = ?`,
				append(args, id)...); err != nil {
				return err
			}
			if err := cekStokIdealMinimal(c, tx, "produk_merk", id); err != nil {
				return err
			}
		}
		return b.simpanTambahan(c, tx, produkID, id)
	})
	if err != nil {
		api.Error(c, err)
		return
	}
	h.kirimMerk(c, produkID, id)
}

// tanggalKalau: tanggal hari ini kalau ok, NULL kalau tidak (mis. stok ideal awal 0 = belum diatur).
func tanggalKalau(ok bool) any {
	if ok {
		return hariIni()
	}
	return nil
}

func (h *Handler) hapusMerk(c *gin.Context) {
	id := c.Param("id")
	if _, err := h.produkMerk(c, h.db, id, api.KatalogID(c)); err != nil {
		api.Error(c, err)
		return
	}
	err := h.hapusKeSampah(c, "Merk produk", `SELECT CONCAT(np.nama, ' · ', m.nama) FROM produk_merk pm
		JOIN produk p ON p.id = pm.produk_id JOIN nama_produk np ON np.id = p.nama_produk_id JOIN merk m ON m.id = pm.merk_id
		WHERE pm.id = ?`, "produk_merk", id, `DELETE FROM produk_merk WHERE id = ?`, id)
	if err != nil && !errTidakAda(err) {
		api.Error(c, err)
		return
	}
	api.OK(c, nil)
}

type kelompokBody struct {
	Nama              *string        `json:"nama"`
	StokIdeal         *int           `json:"stok_ideal"`
	StokIdealMinimal  *int           `json:"stok_ideal_minimal"`
	StokIdealOtomatis *bool          `json:"stok_ideal_otomatis"`
	ProdukMerkIDs     []string       `json:"produk_merk_ids"`
	StokIdealKeluar   map[string]int `json:"stok_ideal_keluar"`
	// StokIdealKeluarOtomatis: merk yang keluar dari kelompok stok idealnya dihitung otomatis.
	// Kalau otomatis dan tidak ada angka di StokIdealKeluar, stok idealnya langsung dihitung.
	StokIdealKeluarOtomatis map[string]bool `json:"stok_ideal_keluar_otomatis"`
}

// bulatkanPasaran: harga pasaran merk "Dihitung Otomatis" yang diketik manual ikut dibulatkan sesuai pembulatan
// Setting Harga Pasaran Otomatis, sama seperti hasil hitung otomatis. Harga manual biasa dibiarkan apa adanya.
func (h *Handler) bulatkanPasaran(c *gin.Context, otomatis bool, harga *int64) error {
	if !otomatis || *harga <= 0 {
		return nil
	}
	s, err := bacaSettingHargaPasaran(c, h.db, api.KatalogID(c))
	if err != nil {
		return err
	}
	*harga = bulatkan(*harga, s.Pembulatan)
	return nil
}

// keluarkanDariKelompok: merk keluar dari kelompok (diedit atau kelompoknya dihapus) dengan stok ideal sendiri.
// Otomatis: angka boleh kosong (langsung dihitung); manual: angka wajib diisi.
func keluarkanDariKelompok(c *gin.Context, tx *sql.Tx, pmIDs []string, ideal map[string]int, otomatis map[string]bool) error {
	var hitung []string
	for _, pmID := range pmIDs {
		n, adaAngka := ideal[pmID]
		oto := otomatis[pmID]
		switch {
		case !adaAngka && !oto:
			return api.BadRequest("Isi stok ideal untuk merk yang dikeluarkan dari kelompok")
		case n < 0:
			return api.BadRequest("Stok ideal tidak boleh negatif")
		case adaAngka:
			if _, err := tx.ExecContext(c, `UPDATE produk_merk SET kelompok_id = NULL, stok_ideal = GREATEST(?, stok_ideal_minimal), stok_ideal_otomatis = ?,
				stok_ideal_tanggal = CURDATE() WHERE id = ?`, n, oto, pmID); err != nil {
				return err
			}
		default:
			if _, err := tx.ExecContext(c, `UPDATE produk_merk SET kelompok_id = NULL, stok_ideal_otomatis = 1 WHERE id = ?`, pmID); err != nil {
				return err
			}
			hitung = append(hitung, pmID)
		}
	}
	_, err := HitungStokIdealMerk(c, tx, api.KatalogID(c), hitung)
	return err
}

func (h *Handler) tambahKelompok(c *gin.Context) {
	var b kelompokBody
	if !api.Bind(c, &b) {
		return
	}
	storeID, produkID := api.KatalogID(c), c.Param("id")
	id := uuid.NewString()
	err := h.tx(c, func(tx *sql.Tx) error {
		if !ada(c, tx, `SELECT COUNT(*) FROM produk WHERE id = ? AND store_id = ?`, produkID, storeID) {
			return api.NotFound("Produk tidak ditemukan")
		}
		if b.Nama == nil || strings.TrimSpace(*b.Nama) == "" {
			return api.BadRequest("Nama kelompok wajib diisi")
		}
		if len(b.ProdukMerkIDs) < 2 {
			return api.BadRequest("Pilih minimal 2 merk untuk dikelompokkan")
		}
		ideal := 0
		if b.StokIdeal != nil {
			ideal = *b.StokIdeal
		}
		// Sama seperti merk: stok ideal yang diisi manual tidak ditimpa hitungan otomatis.
		otomatis := ideal == 0
		if b.StokIdealOtomatis != nil {
			otomatis = *b.StokIdealOtomatis
		}
		if _, err := tx.ExecContext(c, `INSERT INTO kelompok_merk (id, produk_id, nama, stok_ideal, stok_ideal_otomatis, stok_ideal_tanggal) VALUES (?, ?, ?, ?, ?, ?)`,
			id, produkID, strings.TrimSpace(*b.Nama), ideal, otomatis, tanggalKalau(ideal > 0)); err != nil {
			return err
		}
		if err := masukkanKeKelompok(c, tx, produkID, id, b.ProdukMerkIDs); err != nil {
			return err
		}
		_, err := HitungStokIdealKelompok(c, tx, storeID, id)
		return err
	})
	if err != nil {
		api.Error(c, err)
		return
	}
	h.getProdukByID(c, produkID)
}

func masukkanKeKelompok(ctx context.Context, tx *sql.Tx, produkID, kelompokID string, pmIDs []string) error {
	for _, pmID := range pmIDs {
		var kel sql.NullString
		err := tx.QueryRowContext(ctx, `SELECT kelompok_id FROM produk_merk WHERE id = ? AND produk_id = ? FOR UPDATE`,
			pmID, produkID).Scan(&kel)
		if err == sql.ErrNoRows {
			return api.BadRequest("Merk bukan milik produk ini")
		}
		if err != nil {
			return err
		}
		if kel.Valid && kel.String != kelompokID {
			return api.BadRequest("Merk sudah ada di kelompok lain")
		}
		if _, err := tx.ExecContext(ctx, `UPDATE produk_merk SET kelompok_id = ? WHERE id = ?`, kelompokID, pmID); err != nil {
			return err
		}
	}
	return nil
}

func (h *Handler) ubahKelompok(c *gin.Context) {
	var b kelompokBody
	if !api.Bind(c, &b) {
		return
	}
	id := c.Param("id")
	var produkID string
	err := h.tx(c, func(tx *sql.Tx) error {
		if err := h.ubahKelompokTx(c, tx, id, b, &produkID); err != nil {
			return err
		}
		// Kelompok otomatis langsung dihitung ulang (anggota bisa berubah); kelompok manual tidak tersentuh.
		_, err := HitungStokIdealKelompok(c, tx, api.KatalogID(c), id)
		return err
	})
	if err != nil {
		api.Error(c, err)
		return
	}
	h.getProdukByID(c, produkID)
}

func (h *Handler) ubahKelompokTx(c *gin.Context, tx *sql.Tx, id string, b kelompokBody, produkID *string) error {
	err := tx.QueryRowContext(c, `
		SELECT k.produk_id FROM kelompok_merk k JOIN produk p ON p.id = k.produk_id
		WHERE k.id = ? AND p.store_id = ?`, id, api.KatalogID(c)).Scan(produkID)
	if err == sql.ErrNoRows {
		return api.NotFound("Kelompok tidak ditemukan")
	}
	if err != nil {
		return err
	}
	if b.Nama != nil {
		if strings.TrimSpace(*b.Nama) == "" {
			return api.BadRequest("Nama kelompok wajib diisi")
		}
		if _, err := tx.ExecContext(c, `UPDATE kelompok_merk SET nama = ? WHERE id = ?`, strings.TrimSpace(*b.Nama), id); err != nil {
			return err
		}
	}
	if b.StokIdeal != nil {
		if *b.StokIdeal < 0 {
			return api.BadRequest("Stok ideal tidak boleh negatif")
		}
		if _, err := tx.ExecContext(c, `UPDATE kelompok_merk SET stok_ideal_tanggal = IF(stok_ideal <> ?, CURDATE(), stok_ideal_tanggal), stok_ideal = ? WHERE id = ?`,
			*b.StokIdeal, *b.StokIdeal, id); err != nil {
			return err
		}
	}
	if b.StokIdealMinimal != nil {
		if *b.StokIdealMinimal < 0 {
			return api.BadRequest("Stok ideal minimal tidak boleh negatif")
		}
		if _, err := tx.ExecContext(c, `UPDATE kelompok_merk SET stok_ideal_minimal = ? WHERE id = ?`, *b.StokIdealMinimal, id); err != nil {
			return err
		}
	}
	otomatis := b.StokIdealOtomatis
	if b.StokIdeal != nil && otomatis == nil {
		f := false
		otomatis = &f
	}
	if otomatis != nil {
		if _, err := tx.ExecContext(c, `UPDATE kelompok_merk SET stok_ideal_otomatis = ? WHERE id = ?`, *otomatis, id); err != nil {
			return err
		}
	}
	if err := cekStokIdealMinimal(c, tx, "kelompok_merk", id); err != nil {
		return err
	}
	if b.ProdukMerkIDs == nil {
		return nil
	}
	if len(b.ProdukMerkIDs) == 0 {
		return api.BadRequest("Kelompok minimal berisi 1 merk; hapus kelompok kalau tidak dipakai")
	}

	baru := map[string]bool{}
	for _, pmID := range b.ProdukMerkIDs {
		baru[pmID] = true
	}
	rows, err := tx.QueryContext(c, `SELECT id FROM produk_merk WHERE kelompok_id = ?`, id)
	if err != nil {
		return err
	}
	var keluar []string
	for rows.Next() {
		var pmID string
		if err := rows.Scan(&pmID); err != nil {
			rows.Close()
			return err
		}
		if !baru[pmID] {
			keluar = append(keluar, pmID)
		}
	}
	rows.Close()
	if err := keluarkanDariKelompok(c, tx, keluar, b.StokIdealKeluar, b.StokIdealKeluarOtomatis); err != nil {
		return err
	}
	return masukkanKeKelompok(c, tx, *produkID, id, b.ProdukMerkIDs)
}

// hapusKelompok: body (opsional) berisi stok ideal tiap merk anggota setelah kelompok dihapus, sama seperti
// merk yang dikeluarkan dari kelompok. Tanpa body (klien lama) merk keluar dengan stok ideal yang lama.
func (h *Handler) hapusKelompok(c *gin.Context) {
	var b kelompokBody
	if c.Request.ContentLength > 0 && !api.Bind(c, &b) {
		return
	}
	id := c.Param("id")
	err := h.tx(c, func(tx *sql.Tx) error {
		var ada int
		if err := tx.QueryRowContext(c, `SELECT COUNT(*) FROM kelompok_merk k JOIN produk p ON p.id = k.produk_id
			WHERE k.id = ? AND p.store_id = ?`, id, api.KatalogID(c)).Scan(&ada); err != nil {
			return err
		}
		if ada == 0 {
			return api.NotFound("Kelompok tidak ditemukan")
		}
		if b.StokIdealKeluar != nil || b.StokIdealKeluarOtomatis != nil {
			rows, err := tx.QueryContext(c, `SELECT id FROM produk_merk WHERE kelompok_id = ?`, id)
			if err != nil {
				return err
			}
			var anggota []string
			for rows.Next() {
				var pmID string
				if err := rows.Scan(&pmID); err != nil {
					rows.Close()
					return err
				}
				anggota = append(anggota, pmID)
			}
			rows.Close()
			if err := keluarkanDariKelompok(c, tx, anggota, b.StokIdealKeluar, b.StokIdealKeluarOtomatis); err != nil {
				return err
			}
		}
		_, err := tx.ExecContext(c, `DELETE FROM kelompok_merk WHERE id = ?`, id)
		return err
	})
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, nil)
}

type stokBody struct {
	SalesID      *string `json:"sales_id"`
	HargaModal   *int64  `json:"harga_modal"`
	Jumlah       *int    `json:"jumlah"`
	Barcode      *string `json:"barcode"`
	Rak          *string `json:"rak"`
	TanggalMasuk *string `json:"tanggal_masuk"`
}

func (h *Handler) cekSales(ctx context.Context, salesID *string, storeID string) error {
	if salesID == nil || *salesID == "" {
		return nil
	}
	if !ada(ctx, h.db, `SELECT COUNT(*) FROM sales WHERE id = ? AND store_id = ?`, *salesID, storeID) {
		return api.BadRequest("Sales tidak ditemukan")
	}
	return nil
}

// barcodeSaran: barcode stok baru (sama seperti yang dibuat server kalau isian dikosongkan) supaya langsung tampil
// di form Tambah Stok begitu sales dipilih, dan masih bisa diubah sebelum disimpan.
func (h *Handler) barcodeSaran(c *gin.Context) {
	storeID, pmID := api.KatalogID(c), c.Param("id")
	if _, err := h.produkMerk(c, h.db, pmID, storeID); err != nil {
		api.Error(c, err)
		return
	}
	var salesID *string
	if s := strings.TrimSpace(c.Query("sales_id")); s != "" {
		salesID = &s
	}
	barcode, err := SusunBarcode(c, h.db, storeID, pmID, salesID)
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{"barcode": barcode})
}

func (h *Handler) tambahStok(c *gin.Context) {
	var b stokBody
	if !api.Bind(c, &b) {
		return
	}
	storeID, pmID := api.KatalogID(c), c.Param("id")
	if _, err := h.produkMerk(c, h.db, pmID, storeID); err != nil {
		api.Error(c, err)
		return
	}
	switch {
	case b.Jumlah == nil || *b.Jumlah < 1:
		api.Error(c, api.BadRequest("Jumlah stok minimal 1"))
		return
	case b.HargaModal == nil || *b.HargaModal < 0:
		api.Error(c, api.BadRequest("Harga satuan wajib diisi"))
		return
	}
	if err := h.cekSales(c, b.SalesID, storeID); err != nil {
		api.Error(c, err)
		return
	}

	barcode := strings.TrimSpace(deref(b.Barcode))
	if barcode == "" {
		var err error
		if barcode, err = SusunBarcode(c, h.db, storeID, pmID, b.SalesID); err != nil {
			api.Error(c, err)
			return
		}
	}
	tanggal := hariIni()
	if b.TanggalMasuk != nil && *b.TanggalMasuk != "" {
		tanggal = *b.TanggalMasuk
	}

	id := uuid.NewString()
	_, err := h.db.ExecContext(c, `
		INSERT INTO stok_masuk (id, store_id, produk_merk_id, sales_id, harga_modal, jumlah, sisa, tanggal_masuk, barcode, rak)
		VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
		id, api.StoreID(c), pmID, strPtrOrNil(b.SalesID), *b.HargaModal, *b.Jumlah, *b.Jumlah, tanggal, barcode, strPtrOrNil(b.Rak))
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{"id": id, "barcode": barcode})
}

func (h *Handler) ubahStok(c *gin.Context) {
	var b stokBody
	if !api.Bind(c, &b) {
		return
	}
	storeID, id := api.KatalogID(c), c.Param("id")
	var jumlah int
	err := h.db.QueryRowContext(c, `
		SELECT jumlah FROM stok_masuk WHERE id = ? AND store_id = ?`, id, api.StoreID(c)).Scan(&jumlah)
	if err == sql.ErrNoRows {
		api.Error(c, api.NotFound("Stok tidak ditemukan"))
		return
	}
	if err != nil {
		api.Error(c, err)
		return
	}
	if err := h.cekSales(c, b.SalesID, storeID); err != nil {
		api.Error(c, err)
		return
	}

	var sets []string
	var args []any
	set := func(col string, v any) {
		sets = append(sets, col)
		args = append(args, v)
	}
	if b.SalesID != nil {
		set("sales_id = ?", strPtrOrNil(b.SalesID))
	}
	if b.HargaModal != nil {
		if *b.HargaModal < 0 {
			api.Error(c, api.BadRequest("Harga satuan tidak boleh negatif"))
			return
		}
		set("harga_modal = ?", *b.HargaModal)
	}
	if b.Jumlah != nil {
		if *b.Jumlah < 1 {
			api.Error(c, api.BadRequest("Jumlah stok minimal 1"))
			return
		}
		set("jumlah = ?", *b.Jumlah)
		set("sisa = GREATEST(sisa + ?, 0)", *b.Jumlah-jumlah)
	}
	if b.Barcode != nil && strings.TrimSpace(*b.Barcode) != "" {
		set("barcode = ?", strings.TrimSpace(*b.Barcode))
	}
	if b.Rak != nil {
		set("rak = ?", strPtrOrNil(b.Rak))
	}
	if len(sets) > 0 {
		if _, err := h.db.ExecContext(c, `UPDATE stok_masuk SET `+strings.Join(sets, ", ")+` WHERE id = ?`,
			append(args, id)...); err != nil {
			api.Error(c, err)
			return
		}
	}
	api.OK(c, gin.H{"id": id})
}

func (h *Handler) hapusStok(c *gin.Context) {
	res, err := h.db.ExecContext(c, `
		DELETE FROM stok_masuk WHERE id = ? AND store_id = ?`, c.Param("id"), api.StoreID(c))
	if err != nil {
		api.Error(c, err)
		return
	}
	if n, _ := res.RowsAffected(); n == 0 {
		api.Error(c, api.NotFound("Stok tidak ditemukan"))
		return
	}
	api.OK(c, nil)
}

// cekStokIdealMinimal: stok ideal tidak boleh di bawah Stok Ideal Minimal. Yang otomatis langsung dinaikkan ke
// minimal; yang diisi manual ditolak. tabel = produk_merk / kelompok_merk (merk di dalam kelompok dilewati).
func cekStokIdealMinimal(ctx context.Context, tx *sql.Tx, tabel, id string) error {
	luarKelompok := ""
	if tabel == "produk_merk" {
		luarKelompok = " AND kelompok_id IS NULL"
	}
	if _, err := tx.ExecContext(ctx, `UPDATE `+tabel+` SET stok_ideal_tanggal = CURDATE(), stok_ideal = stok_ideal_minimal
		WHERE id = ? AND stok_ideal_otomatis = 1 AND stok_ideal < stok_ideal_minimal`+luarKelompok, id); err != nil {
		return err
	}
	var ideal, minimal int
	err := tx.QueryRowContext(ctx, `SELECT stok_ideal, stok_ideal_minimal FROM `+tabel+` WHERE id = ?`+luarKelompok, id).
		Scan(&ideal, &minimal)
	if err == sql.ErrNoRows {
		return nil
	}
	if err != nil {
		return err
	}
	if ideal < minimal {
		return api.BadRequest(fmt.Sprintf("Stok ideal (%d) tidak boleh di bawah stok ideal minimal (%d)", ideal, minimal))
	}
	return nil
}
