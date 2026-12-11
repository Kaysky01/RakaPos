package katalog

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"regexp"
	"sort"
	"strconv"
	"strings"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/rakapos/backend/internal/api"
)

// Import Excel di Katalog Produk. Kolom (boleh kosong kecuali Nama Produk):
// Nama Produk | Mobil (pisah koma) | Tahun Mobil (mis. "10-15", pisah koma per mobil) | Merk | Jumlah Stok | Sales |
// Modal | Harga Pasaran | Stok Ideal | Kode Barcode | SKU | No Rak | Note.
// Nama produk / mobil / merk / sales / rak yang belum ada di Setting Nama dibuat otomatis.
// Merk kosong = hanya produk + mobil; Jumlah Stok kosong/0 = masuk katalog tanpa stok (tidak ada label dicetak).

type barisImport struct {
	NamaProduk   string `json:"nama_produk"`
	Mobil        string `json:"mobil"`
	TahunMobil   string `json:"tahun_mobil"`
	Merk         string `json:"merk"`
	Sales        string `json:"sales"`
	HargaModal   int64  `json:"harga_modal"`
	Jumlah       int    `json:"jumlah"`
	Rak          string `json:"rak"`
	HargaPasaran int64  `json:"harga_pasaran"`
	StokIdeal    *int   `json:"stok_ideal"` // nil = kolom kosong (stok ideal tetap otomatis)
	KodeBarcode  string `json:"kode_barcode"`
	SKU          string `json:"sku"`
	Note         string `json:"note"`
}

// gabungTahun menempelkan kolom Tahun Mobil ke kolom Mobil: satu tahun per mobil (urutan sama),
// atau satu tahun untuk semua mobil. "Sigra, Avanza" + "10-15, 12" -> "Sigra 10-15, Avanza 12".
func gabungTahun(mobil, tahun string) string {
	tahun = strings.TrimSpace(tahun)
	if tahun == "" || strings.TrimSpace(mobil) == "" {
		return mobil
	}
	var tt []string
	for _, t := range strings.Split(tahun, ",") {
		tt = append(tt, strings.ReplaceAll(strings.TrimSpace(t), " ", ""))
	}
	mm := strings.Split(mobil, ",")
	for i := range mm {
		t := tt[0]
		if len(tt) == len(mm) {
			t = tt[i]
		}
		if t != "" {
			mm[i] = strings.TrimSpace(mm[i]) + " " + t
		}
	}
	return strings.Join(mm, ",")
}

// mobilImport: satu mobil dari kolom Mobil, mis. "Sigra 10-15" → Sigra, 2010, 2015.
type mobilImport struct {
	nama         string
	dari, sampai *int
}

var polaTahun = regexp.MustCompile(`^(\d{2}|\d{4})(?:\s*-\s*(\d{2}|\d{4}))?$`)

func tahunPenuh(s string) int {
	n, _ := strconv.Atoi(s)
	switch {
	case len(s) == 4:
		return n
	case n <= 50:
		return 2000 + n
	default:
		return 1900 + n
	}
}

// parseMobil: "Sigra 10-15, Avanza" → [{Sigra 2010 2015} {Avanza}]. Tahun = kata terakhir berbentuk 10, 10-15, 2010-2015.
func parseMobil(teks string) []mobilImport {
	var out []mobilImport
	for _, bagian := range strings.Split(teks, ",") {
		kata := strings.Fields(bagian)
		if len(kata) == 0 {
			continue
		}
		m := mobilImport{}
		if len(kata) > 1 {
			if g := polaTahun.FindStringSubmatch(kata[len(kata)-1]); g != nil {
				d := tahunPenuh(g[1])
				m.dari = &d
				if g[2] != "" {
					s := tahunPenuh(g[2])
					m.sampai = &s
				}
				kata = kata[:len(kata)-1]
			}
		}
		m.nama = strings.Join(kata, " ")
		out = append(out, m)
	}
	return out
}

// cariAtauBuatMaster: id nama di Setting Nama (tanpa beda huruf besar/kecil), dibuat kalau belum ada.
// Memakai isiMaster supaya kode barcode & nama turunan sama persis dengan tambah manual.
func (h *Handler) cariAtauBuatMaster(ctx context.Context, jenis, nama, storeID string, dibuat map[string]int) (string, error) {
	def := masters[jenis]
	var id string
	err := h.db.QueryRowContext(ctx, fmt.Sprintf(`SELECT id FROM %s WHERE store_id = ? AND LOWER(%s) = LOWER(?) LIMIT 1`,
		def.table, def.cols[0]), storeID, nama).Scan(&id)
	if err == nil {
		return id, nil
	}
	if err != sql.ErrNoRows {
		return "", err
	}
	vals, err := h.isiMaster(ctx, def, map[string]*string{def.cols[0]: &nama}, storeID, "")
	if err != nil {
		return "", err
	}
	id = uuid.NewString()
	cols := append([]string{"id", "store_id"}, def.cols...)
	if _, err := h.db.ExecContext(ctx, fmt.Sprintf(`INSERT INTO %s (%s) VALUES (%s)`, def.table, strings.Join(cols, ", "),
		strings.TrimSuffix(strings.Repeat("?, ", len(cols)), ", ")), append([]any{id, storeID}, vals...)...); err != nil {
		return "", err
	}
	dibuat[jenis]++
	return id, nil
}

type mobilProduk struct {
	mobilID      string
	dari, sampai *int
}

func kunciMobil(list []mobilProduk) string {
	parts := make([]string, len(list))
	for i, m := range list {
		d, s := "", ""
		if m.dari != nil {
			d = strconv.Itoa(*m.dari)
		}
		if m.sampai != nil {
			s = strconv.Itoa(*m.sampai)
		}
		parts[i] = m.mobilID + ":" + d + ":" + s
	}
	sort.Strings(parts)
	return strings.Join(parts, "|")
}

// cariAtauBuatProduk: produk dengan nama sama dan daftar mobil (termasuk tahun) sama persis; dibuat kalau belum ada.
func (h *Handler) cariAtauBuatProduk(ctx context.Context, storeID, namaProdukID string, mobil []mobilProduk) (string, bool, error) {
	rows, err := h.db.QueryContext(ctx, `
		SELECT p.id, pm.mobil_id, pm.tahun_dari, pm.tahun_sampai
		FROM produk p LEFT JOIN produk_mobil pm ON pm.produk_id = p.id
		WHERE p.store_id = ? AND p.nama_produk_id = ?`, storeID, namaProdukID)
	if err != nil {
		return "", false, err
	}
	per := map[string][]mobilProduk{}
	var urut []string
	for rows.Next() {
		var pid string
		var mid sql.NullString
		var dari, sampai sql.NullInt64
		if err := rows.Scan(&pid, &mid, &dari, &sampai); err != nil {
			rows.Close()
			return "", false, err
		}
		if _, ok := per[pid]; !ok {
			per[pid] = []mobilProduk{}
			urut = append(urut, pid)
		}
		if mid.Valid {
			per[pid] = append(per[pid], mobilProduk{mobilID: mid.String, dari: nullInt(dari), sampai: nullInt(sampai)})
		}
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return "", false, err
	}
	kunci := kunciMobil(mobil)
	for _, pid := range urut {
		if kunciMobil(per[pid]) == kunci {
			return pid, false, nil
		}
	}

	id := uuid.NewString()
	err = h.tx(ctx, func(tx *sql.Tx) error {
		if _, err := tx.ExecContext(ctx, `INSERT INTO produk (id, store_id, nama_produk_id) VALUES (?, ?, ?)`, id, storeID, namaProdukID); err != nil {
			return err
		}
		for i, m := range mobil {
			if _, err := tx.ExecContext(ctx, `
				INSERT INTO produk_mobil (id, produk_id, mobil_id, tahun_dari, tahun_sampai, urutan) VALUES (?, ?, ?, ?, ?, ?)`,
				uuid.NewString(), id, m.mobilID, m.dari, m.sampai, i); err != nil {
				return err
			}
		}
		return nil
	})
	return id, true, err
}

// importKatalog memproses baris berurutan. Kalau satu baris gagal, baris sebelumnya tetap tersimpan dan
// pesan error menyebut nomor barisnya (baris Excel = indeks + 2 karena ada header).
func (h *Handler) importKatalog(c *gin.Context) {
	var b struct {
		Rows []barisImport `json:"rows"`
	}
	if !api.Bind(c, &b) {
		return
	}
	if len(b.Rows) == 0 {
		api.Error(c, api.BadRequest("File tidak berisi barang"))
		return
	}
	// Validasi semua baris dulu supaya file yang salah tidak masuk setengah.
	for i, r := range b.Rows {
		baris := i + 2
		perluMerk := r.Jumlah > 0 || r.HargaPasaran > 0 || r.StokIdeal != nil ||
			strings.TrimSpace(r.SKU) != "" || strings.TrimSpace(r.KodeBarcode) != ""
		switch {
		case strings.TrimSpace(r.NamaProduk) == "":
			api.Error(c, api.BadRequest(fmt.Sprintf("Baris %d: Nama Produk kosong", baris)))
			return
		case strings.TrimSpace(r.Merk) == "" && perluMerk:
			api.Error(c, api.BadRequest(fmt.Sprintf("Baris %d: Merk wajib diisi kalau ada stok, harga, stok ideal, SKU, atau kode barcode", baris)))
			return
		case r.Jumlah < 0 || (r.StokIdeal != nil && *r.StokIdeal < 0):
			api.Error(c, api.BadRequest(fmt.Sprintf("Baris %d: jumlah stok / stok ideal tidak boleh negatif", baris)))
			return
		case r.HargaModal < 0 || r.HargaPasaran < 0:
			api.Error(c, api.BadRequest(fmt.Sprintf("Baris %d: harga tidak boleh negatif", baris)))
			return
		}
	}

	katalogID, tokoID := api.KatalogID(c), api.StoreID(c)
	label, err := MobilLabelMap(c, h.db, katalogID)
	if err != nil {
		api.Error(c, err)
		return
	}
	dibuat := map[string]int{}
	hasil := []gin.H{}
	masuk := 0
	gagal := func(i int, err error) {
		var e *api.Err
		if !errors.As(err, &e) {
			api.Error(c, err) // error server: dicatat di log, pesan umum ke user
			return
		}
		api.Error(c, api.BadRequest(fmt.Sprintf("Baris %d: %s (baris sebelumnya sudah masuk: %d)", i+2, e.Pesan, masuk)))
	}
	for i, r := range b.Rows {
		namaID, err := h.cariAtauBuatMaster(c, "produk", strings.TrimSpace(r.NamaProduk), katalogID, dibuat)
		if err != nil {
			gagal(i, err)
			return
		}
		var mobil []mobilProduk
		for _, m := range parseMobil(gabungTahun(r.Mobil, r.TahunMobil)) {
			mid, err := h.cariAtauBuatMaster(c, "mobil", m.nama, katalogID, dibuat)
			if err != nil {
				gagal(i, err)
				return
			}
			mobil = append(mobil, mobilProduk{mobilID: mid, dari: m.dari, sampai: m.sampai})
		}
		produkID, baru, err := h.cariAtauBuatProduk(c, katalogID, namaID, mobil)
		if err != nil {
			gagal(i, err)
			return
		}
		if baru {
			dibuat["barang"]++
		}
		if note := strings.TrimSpace(r.Note); note != "" {
			if _, err := h.db.ExecContext(c, `UPDATE produk SET note = ? WHERE id = ?`, note, produkID); err != nil {
				gagal(i, err)
				return
			}
		}
		var salesID *string
		if s := strings.TrimSpace(r.Sales); s != "" {
			sid, err := h.cariAtauBuatMaster(c, "sales", s, katalogID, dibuat)
			if err != nil {
				gagal(i, err)
				return
			}
			salesID = &sid
		}
		rak := strings.ToUpper(strings.TrimSpace(r.Rak))
		if rak != "" {
			if _, err := h.cariAtauBuatMaster(c, "rak", rak, katalogID, dibuat); err != nil {
				gagal(i, err)
				return
			}
		}
		merk := strings.TrimSpace(r.Merk)
		if merk == "" { // hanya produk + mobil
			masuk++
			continue
		}
		merkID, err := h.cariAtauBuatMaster(c, "merk", merk, katalogID, dibuat)
		if err != nil {
			gagal(i, err)
			return
		}

		// Merk di produk: dibuat kalau belum ada; kolom yang diisi di Excel menimpa data lama.
		sku := strings.TrimSpace(r.SKU)
		var pmID string
		err = h.db.QueryRowContext(c, `SELECT id FROM produk_merk WHERE produk_id = ? AND merk_id = ?`, produkID, merkID).Scan(&pmID)
		if err == sql.ErrNoRows {
			pmID = uuid.NewString()
			var tgl any
			if r.HargaPasaran > 0 {
				tgl = hariIni()
			}
			ideal, otomatis := 0, true
			if r.StokIdeal != nil {
				ideal, otomatis = *r.StokIdeal, false
			}
			_, err = h.db.ExecContext(c, `
				INSERT INTO produk_merk (id, produk_id, merk_id, harga_pasaran, harga_pasaran_tanggal, harga_pasaran_diubah,
				                         stok_ideal, stok_ideal_otomatis, stok_ideal_tanggal, sku, rak)
				VALUES (?, ?, ?, ?, ?, IF(? IS NULL, NULL, NOW()), ?, ?, ?, ?, ?)`, pmID, produkID, merkID, r.HargaPasaran, tgl, tgl,
				ideal, otomatis,
				tanggalKalau(!otomatis), nilaiAtauNil(sku), nilaiAtauNil(rak))
		} else if err == nil {
			if r.HargaPasaran > 0 {
				_, err = h.db.ExecContext(c, `
					UPDATE produk_merk SET harga_pasaran_tanggal = IF(harga_pasaran <> ?, CURDATE(), harga_pasaran_tanggal),
					       harga_pasaran_diubah = IF(harga_pasaran <> ?, NOW(), harga_pasaran_diubah),
					       harga_pasaran = ? WHERE id = ?`, r.HargaPasaran, r.HargaPasaran, r.HargaPasaran, pmID)
			}
			if err == nil && r.StokIdeal != nil {
				_, err = h.db.ExecContext(c, `
					UPDATE produk_merk SET stok_ideal_tanggal = IF(stok_ideal <> ?, CURDATE(), stok_ideal_tanggal),
					       stok_ideal = GREATEST(?, stok_ideal_minimal), stok_ideal_otomatis = 0 WHERE id = ? AND kelompok_id IS NULL`,
					*r.StokIdeal, *r.StokIdeal, pmID)
			}
			if err == nil && sku != "" {
				_, err = h.db.ExecContext(c, `UPDATE produk_merk SET sku = ? WHERE id = ?`, sku, pmID)
			}
		}
		if err != nil {
			gagal(i, err)
			return
		}
		masuk++
		if r.Jumlah <= 0 { // masuk katalog tanpa stok
			continue
		}

		barcode := strings.ToUpper(strings.ReplaceAll(strings.TrimSpace(r.KodeBarcode), " ", ""))
		if barcode == "" {
			if barcode, err = SusunBarcode(c, h.db, katalogID, pmID, salesID); err != nil {
				gagal(i, err)
				return
			}
		}
		stokID := uuid.NewString()
		if _, err := h.db.ExecContext(c, `
			INSERT INTO stok_masuk (id, store_id, produk_merk_id, sales_id, harga_modal, jumlah, sisa, tanggal_masuk, barcode, rak)
			VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
			stokID, tokoID, pmID, salesID, r.HargaModal, r.Jumlah, r.Jumlah, hariIni(), barcode, nilaiAtauNil(rak)); err != nil {
			gagal(i, err)
			return
		}
		if baru {
			// Daftar mobil produk baru belum ada di peta label yang dimuat di awal.
			if label, err = MobilLabelMap(c, h.db, katalogID); err != nil {
				gagal(i, err)
				return
			}
		}
		hasil = append(hasil, gin.H{
			"baris": i, "stok_id": stokID, "nama": strings.TrimSpace(r.NamaProduk), "mobil": label[produkID],
			"merk": merk, "barcode": barcode, "jumlah": r.Jumlah, "rak": rak,
		})
	}
	api.OK(c, gin.H{"label": hasil, "dibuat": dibuat, "masuk": masuk})
}
