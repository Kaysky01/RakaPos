package katalog

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"regexp"
	"slices"
	"sort"
	"strconv"
	"strings"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/rakapos/backend/internal/api"
)

// Import Excel di Katalog Produk. Kolom (boleh kosong kecuali Nama Produk):
// Nama | Kata Kunci | Mobil | Tahun | Type | Merk | Jumlah Stok | Stok Ideal | Stok Ideal Minimal | Sales | Modal |
// Harga Pasaran Umum | Harga Pasaran Lainnya | Harga Pasaran Per Mobil | Kode Barcode | SKU | No Rak | Note.
// Mobil, Tahun, Type dipisah koma dengan urutan yang sama; 0 = tidak ada. Template lama yang menulis tahun & tipe di
// belakang nama mobil ("Sigra 10-15, Avanza 12 G") tetap diterima.
// Nama produk / mobil / merk / sales / rak yang belum ada di Setting Nama dibuat otomatis.
// Merk kosong = hanya produk + mobil; Jumlah Stok kosong/0 = masuk katalog tanpa stok (tidak ada label dicetak).

type barisImport struct {
	NamaProduk   string `json:"nama_produk"`
	Mobil        string `json:"mobil"`
	TahunMobil   string `json:"tahun_mobil"`
	TipeMobil    string `json:"tipe_mobil"`
	KataKunci    string `json:"kata_kunci"`
	Merk         string `json:"merk"`
	Sales        string `json:"sales"`
	HargaModal   int64  `json:"harga_modal"`
	Jumlah       int    `json:"jumlah"`
	Rak          string `json:"rak"`
	HargaPasaran int64  `json:"harga_pasaran"`
	// Harga pasaran bernama (Bengkel, Grosir, ...) dan harga khusus per mobil; yang tidak disebut tidak berubah.
	HargaLain        []hargaImport `json:"harga_lain"`
	HargaMobil       []hargaImport `json:"harga_mobil"`
	StokIdeal        *int          `json:"stok_ideal"` // nil = kolom kosong (stok ideal tetap otomatis)
	StokIdealMinimal *int          `json:"stok_ideal_minimal"`
	// BarisExcel: nomor baris di file, untuk pesan error. 0 = aplikasi versi lama (dihitung dari urutan).
	BarisExcel  int    `json:"baris_excel"`
	KodeBarcode string `json:"kode_barcode"`
	SKU         string `json:"sku"`
	Note        string `json:"note"`
}

type hargaImport struct {
	Nama  string `json:"nama"`
	Harga int64  `json:"harga"`
}

func (r barisImport) nomor(i int) int {
	if r.BarisExcel > 0 {
		return r.BarisExcel
	}
	return i + 2
}

// cekHarga memeriksa kolom harga pasaran lainnya & per mobil sebelum ada data yang masuk.
func (r barisImport) cekHarga() error {
	lain := make([]HargaLain, len(r.HargaLain))
	for i, h := range r.HargaLain {
		if strings.EqualFold(strings.TrimSpace(h.Nama), "umum") {
			return api.BadRequest("harga pasaran Umum diisi di kolom Harga Pasaran Umum")
		}
		lain[i] = HargaLain{Nama: h.Nama, Harga: h.Harga}
	}
	if _, err := rapikanHargaLain(lain); err != nil {
		return err
	}
	mobil, err := r.daftarMobil()
	if err != nil {
		return err
	}
	for _, m := range mobil {
		if len([]rune(m.tipe)) > maksTipeMobil {
			return api.BadRequest(fmt.Sprintf("tipe mobil %q terlalu panjang (pisahkan tiap mobil dengan koma)", m.tipe))
		}
		if m.dari != nil && m.sampai != nil && *m.sampai < *m.dari {
			return api.BadRequest(fmt.Sprintf("tahun mobil %s terbalik (%d-%d)", m.nama, *m.dari, *m.sampai))
		}
	}
	for _, h := range r.HargaMobil {
		if h.Harga < 0 {
			return api.BadRequest("harga per mobil tidak boleh negatif")
		}
		if _, err := cariMobilBaris(mobil, h.Nama); err != nil {
			return err
		}
	}
	return nil
}

// cariMobilBaris: nama mobil di kolom Mobil baris yang dimaksud teks (dari Harga Pasaran Per Mobil). Boleh memakai
// tahun ("Sigra 10-15") atau sebagian nama ("Panther" untuk "Panther New") asal hanya cocok ke satu mobil.
func cariMobilBaris(mobil []mobilImport, teks string) (string, error) {
	teks = strings.Join(strings.Fields(teks), " ")
	coba := []string{teks}
	if m := parseMobil(teks); len(m) == 1 && m[0].nama != teks {
		coba = append(coba, m[0].nama)
	}
	for _, t := range coba {
		for _, m := range mobil {
			if strings.EqualFold(m.nama, t) {
				return m.nama, nil
			}
		}
	}
	for _, t := range coba {
		cari := strings.Fields(strings.ToLower(t))
		ketemu := map[string]string{}
		for _, m := range mobil {
			punya := strings.Fields(strings.ToLower(m.nama))
			if len(cari) > 0 && !slices.ContainsFunc(cari, func(k string) bool { return !slices.Contains(punya, k) }) {
				ketemu[strings.ToLower(m.nama)] = m.nama
			}
		}
		if len(ketemu) > 1 {
			return "", api.BadRequest(fmt.Sprintf("mobil %q di Harga Pasaran Per Mobil cocok ke lebih dari satu mobil, tulis nama lengkapnya", teks))
		}
		for _, nama := range ketemu {
			return nama, nil
		}
	}
	return "", api.BadRequest(fmt.Sprintf("mobil %q di Harga Pasaran Per Mobil tidak ada di kolom Mobil", teks))
}

// pisahMobil memecah kolom Mobil per koma. Koma di antara dua angka adalah desimal, bukan pemisah:
// "PTH 2,5 P.UP RH" = satu mobil.
func pisahMobil(teks string) []string {
	angka := func(i int) bool { return i >= 0 && i < len(teks) && teks[i] >= '0' && teks[i] <= '9' }
	var out []string
	mulai := 0
	for i := 0; i < len(teks); i++ {
		if teks[i] == ',' && !(angka(i-1) && angka(i+1)) {
			out = append(out, teks[mulai:i])
			mulai = i + 1
		}
	}
	return append(out, teks[mulai:])
}

// isiPerMobil memecah kolom Tahun / Type menjadi satu isi per mobil. Satu isi = berlaku untuk semua mobil;
// kosong, "0", atau "-" = tidak ada.
func isiPerMobil(kolom, teks string, n int) ([]string, error) {
	out := make([]string, n)
	if strings.TrimSpace(teks) == "" || n == 0 {
		return out, nil
	}
	isi := strings.Split(teks, ",")
	if len(isi) != n {
		isi = pisahMobil(teks) // "2,5" = desimal, bukan dua isi
	}
	if len(isi) != n && len(isi) != 1 {
		return nil, api.BadRequest(fmt.Sprintf("kolom %s berisi %d, kolom Mobil berisi %d. Samakan urutannya, isi 0 untuk mobil yang tidak punya %s",
			kolom, len(isi), n, strings.ToLower(kolom)))
	}
	for i := range out {
		v := isi[0]
		if len(isi) == n {
			v = isi[i]
		}
		if v = strings.Join(strings.Fields(v), " "); v != "0" && v != "-" {
			out[i] = v
		}
	}
	return out, nil
}

// daftarMobil membaca kolom Mobil + Tahun + Type. Kalau kolom Tahun kosong, tahun & tipe di belakang nama mobil
// ("Avanza 10-25 G") tetap dikenali.
func (r barisImport) daftarMobil() ([]mobilImport, error) {
	var nama []string
	for _, m := range pisahMobil(r.Mobil) {
		if m = strings.Join(strings.Fields(m), " "); m != "" {
			nama = append(nama, m)
		}
	}
	tahun, err := isiPerMobil("Tahun", r.TahunMobil, len(nama))
	if err != nil {
		return nil, err
	}
	tipe, err := isiPerMobil("Type", r.TipeMobil, len(nama))
	if err != nil {
		return nil, err
	}
	out := make([]mobilImport, len(nama))
	for i, n := range nama {
		out[i].nama = n
		if strings.TrimSpace(r.TahunMobil) == "" {
			out[i] = parseMobil(n)[0]
		} else if tahun[i] != "" {
			g := polaTahun.FindStringSubmatch(tahun[i])
			if g == nil {
				return nil, api.BadRequest(fmt.Sprintf("tahun %q tidak dikenali. Tulis seperti 2015, 16-20, atau 2016-2020", tahun[i]))
			}
			d := tahunPenuh(g[1])
			out[i].dari = &d
			if g[2] != "" {
				s := tahunPenuh(g[2])
				out[i].sampai = &s
			}
		}
		if tipe[i] != "" {
			out[i].tipe = tipe[i]
		}
	}
	return out, nil
}

// mobilImport: satu mobil dari kolom Mobil, mis. "Sigra 10-15 G" → Sigra, 2010, 2015, G.
type mobilImport struct {
	nama, tipe   string
	dari, sampai *int
}

// polaRentang: "2010 - 2015" ditulis dengan spasi.
var polaRentang = regexp.MustCompile(`\b(\d{2}|\d{4})\s*-\s*(\d{2}|\d{4})\b`)

const maksTipeMobil = 30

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

// parseMobil: "Sigra 10-15 G, Avanza" → [{Sigra 2010 2015 G} {Avanza}]. Tahun = kata terakhir berbentuk 10, 10-15,
// 2012, atau 2010-2015; kata-kata sesudahnya = tipe.
func parseMobil(teks string) []mobilImport {
	var out []mobilImport
	for _, bagian := range pisahMobil(teks) {
		kata := strings.Fields(polaRentang.ReplaceAllString(bagian, "$1-$2"))
		if len(kata) == 0 {
			continue
		}
		m := mobilImport{}
		for i := len(kata) - 1; i > 0; i-- {
			if g := polaTahun.FindStringSubmatch(kata[i]); g != nil {
				d := tahunPenuh(g[1])
				m.dari = &d
				if g[2] != "" {
					s := tahunPenuh(g[2])
					m.sampai = &s
				}
				m.tipe = strings.Join(kata[i+1:], " ")
				kata = kata[:i]
				break
			}
		}
		m.nama = strings.Join(kata, " ")
		out = append(out, m)
	}
	return out
}

// cariAtauBuatMaster: id nama di Setting Nama (tanpa beda huruf besar/kecil dan jumlah spasi), dibuat kalau belum ada.
// Memakai isiMaster supaya kode barcode & nama turunan sama persis dengan tambah manual.
func (h *Handler) cariAtauBuatMaster(ctx context.Context, tx *sql.Tx, jenis, nama, storeID string, dibuat map[string]int) (string, error) {
	def := masters[jenis]
	nama = rapikanSpasi(nama)
	var id string
	err := tx.QueryRowContext(ctx, fmt.Sprintf(`SELECT id FROM %s WHERE store_id = ? AND LOWER(%s) = LOWER(?) LIMIT 1`,
		def.table, def.cols[0]), storeID, nama).Scan(&id)
	if err == sql.ErrNoRows {
		id, err = cariNamaMirip(ctx, tx, def, storeID, "", nama)
	}
	if err != nil {
		return "", err
	}
	if id != "" {
		return id, nil
	}
	vals, err := h.isiMaster(ctx, tx, def, map[string]*string{def.cols[0]: &nama}, storeID, "")
	if err != nil {
		return "", err
	}
	id = uuid.NewString()
	cols := append([]string{"id", "store_id"}, def.cols...)
	if _, err := tx.ExecContext(ctx, fmt.Sprintf(`INSERT INTO %s (%s) VALUES (%s)`, def.table, strings.Join(cols, ", "),
		strings.TrimSuffix(strings.Repeat("?, ", len(cols)), ", ")), append([]any{id, storeID}, vals...)...); err != nil {
		return "", err
	}
	dibuat[jenis]++
	return id, nil
}

type mobilProduk struct {
	mobilID, tipe string
	dari, sampai  *int
}

// mencakup: m (di katalog) sudah meliputi x (dari file): mobil & tipe sama, tahun x di dalam rentang m.
// "Panther 2015-2020" mencakup "Panther 2017". Tanpa tahun hanya cocok dengan tanpa tahun.
func (m mobilProduk) mencakup(x mobilProduk) bool {
	if m.mobilID != x.mobilID || !strings.EqualFold(m.tipe, x.tipe) {
		return false
	}
	if m.dari == nil || x.dari == nil {
		return m.dari == nil && x.dari == nil
	}
	akhir := func(p mobilProduk) int {
		if p.sampai != nil {
			return *p.sampai
		}
		return *p.dari
	}
	return *m.dari <= *x.dari && akhir(x) <= akhir(m)
}

// pilihProduk: indeks daftar mobil di ada yang cocok untuk mobil: yang sama persis dulu, lalu yang mencakup semua
// mobilnya (yang daftar mobilnya paling sedikit). -1 = belum ada.
func pilihProduk(ada [][]mobilProduk, mobil []mobilProduk) int {
	kunci := kunciMobil(mobil)
	for i, list := range ada {
		if kunciMobil(list) == kunci {
			return i
		}
	}
	if len(mobil) == 0 {
		return -1
	}
	pilih := -1
	for i, list := range ada {
		semua := true
		for _, x := range mobil {
			if !slices.ContainsFunc(list, func(m mobilProduk) bool { return m.mencakup(x) }) {
				semua = false
				break
			}
		}
		if semua && (pilih < 0 || len(list) < len(ada[pilih])) {
			pilih = i
		}
	}
	return pilih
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
		parts[i] = m.mobilID + ":" + d + ":" + s + ":" + strings.ToLower(m.tipe)
	}
	sort.Strings(parts)
	return strings.Join(parts, "|")
}

// cariAtauBuatProduk: produk dengan nama sama yang mobilnya (termasuk tahun & tipe) sama atau sudah mencakup mobil
// di file (lihat pilihProduk); dibuat kalau belum ada.
func cariAtauBuatProduk(ctx context.Context, tx *sql.Tx, storeID, namaProdukID string, mobil []mobilProduk) (string, bool, error) {
	rows, err := tx.QueryContext(ctx, `
		SELECT p.id, pm.mobil_id, pm.tahun_dari, pm.tahun_sampai, COALESCE(pm.tipe, '')
		FROM produk p LEFT JOIN produk_mobil pm ON pm.produk_id = p.id
		WHERE p.store_id = ? AND p.nama_produk_id = ?`, storeID, namaProdukID)
	if err != nil {
		return "", false, err
	}
	per := map[string][]mobilProduk{}
	var urut []string
	for rows.Next() {
		var pid, tipe string
		var mid sql.NullString
		var dari, sampai sql.NullInt64
		if err := rows.Scan(&pid, &mid, &dari, &sampai, &tipe); err != nil {
			rows.Close()
			return "", false, err
		}
		if _, ok := per[pid]; !ok {
			per[pid] = []mobilProduk{}
			urut = append(urut, pid)
		}
		if mid.Valid {
			per[pid] = append(per[pid], mobilProduk{mobilID: mid.String, dari: nullInt(dari), sampai: nullInt(sampai), tipe: strings.TrimSpace(tipe)})
		}
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return "", false, err
	}
	daftar := make([][]mobilProduk, len(urut))
	for i, pid := range urut {
		daftar[i] = per[pid]
	}
	if i := pilihProduk(daftar, mobil); i >= 0 {
		return urut[i], false, nil
	}

	id := uuid.NewString()
	if _, err := tx.ExecContext(ctx, `INSERT INTO produk (id, store_id, nama_produk_id) VALUES (?, ?, ?)`, id, storeID, namaProdukID); err != nil {
		return "", false, err
	}
	for i, m := range mobil {
		if _, err := tx.ExecContext(ctx, `
			INSERT INTO produk_mobil (id, produk_id, mobil_id, tahun_dari, tahun_sampai, tipe, urutan) VALUES (?, ?, ?, ?, ?, ?, ?)`,
			uuid.NewString(), id, m.mobilID, m.dari, m.sampai, nilaiAtauNil(m.tipe), i); err != nil {
			return "", false, err
		}
	}
	return id, true, nil
}

// simpanTambahanImport menyimpan stok ideal minimal, harga pasaran lainnya, dan harga per mobil dari satu baris.
// Harga yang tidak disebut di file dibiarkan seperti semula. idMobil: nama mobil (huruf kecil) → id.
func (h *Handler) simpanTambahanImport(ctx context.Context, tx *sql.Tx, katalogID, pmID string, r barisImport,
	mobil []mobilImport, idMobil map[string]string, dibuat map[string]int) error {
	if r.StokIdealMinimal == nil && len(r.HargaLain) == 0 && len(r.HargaMobil) == 0 {
		return nil
	}
	var lain []HargaLain
	for _, x := range r.HargaLain {
		nama := strings.Join(strings.Fields(x.Nama), " ")
		id, err := h.cariAtauBuatMaster(ctx, tx, "pasaran", nama, katalogID, dibuat)
		if err != nil {
			return err
		}
		// Pakai ejaan di Setting Nama ("bengkel" → "Bengkel").
		if err := tx.QueryRowContext(ctx, `SELECT nama FROM nama_pasaran WHERE id = ?`, id).Scan(&nama); err != nil {
			return err
		}
		lain = append(lain, HargaLain{Nama: nama, Harga: x.Harga})
	}
	if r.StokIdealMinimal != nil {
		if _, err := tx.ExecContext(ctx, `UPDATE produk_merk SET stok_ideal_minimal = ? WHERE id = ?`,
			*r.StokIdealMinimal, pmID); err != nil {
			return err
		}
		if _, err := tx.ExecContext(ctx, `
			UPDATE produk_merk SET stok_ideal_tanggal = CURDATE(), stok_ideal = stok_ideal_minimal
			WHERE id = ? AND kelompok_id IS NULL AND stok_ideal < stok_ideal_minimal`, pmID); err != nil {
			return err
		}
	}
	if len(lain) > 0 {
		ada, err := LoadHargaLain(ctx, tx, "pm.id = ?", pmID)
		if err != nil {
			return err
		}
		semua := ada[pmID]
		for _, x := range lain {
			ketemu := false
			for i := range semua {
				if strings.EqualFold(semua[i].Nama, x.Nama) {
					semua[i].Harga, ketemu = x.Harga, true
				}
			}
			if !ketemu {
				semua = append(semua, x)
			}
		}
		if err := simpanHargaLain(ctx, tx, pmID, semua); err != nil {
			return err
		}
	}
	for _, x := range r.HargaMobil {
		if x.Harga == 0 {
			continue
		}
		nama, err := cariMobilBaris(mobil, x.Nama)
		if err != nil {
			return err
		}
		if _, err := tx.ExecContext(ctx, `
			INSERT INTO produk_merk_harga_mobil (produk_merk_id, mobil_id, harga, diubah) VALUES (?, ?, ?, NOW())
			ON DUPLICATE KEY UPDATE diubah = IF(harga <> VALUES(harga), NOW(), diubah), harga = VALUES(harga)`,
			pmID, idMobil[strings.ToLower(nama)], x.Harga); err != nil {
			return err
		}
	}
	return nil
}

// importKatalog memproses baris berurutan. Kalau satu baris gagal, baris sebelumnya tetap tersimpan dan
// pesan error menyebut nomor barisnya di file Excel.
func (h *Handler) importKatalog(c *gin.Context) {
	var b struct {
		Rows []barisImport `json:"rows"`
		// SudahAda: tindakan untuk baris stok yang sama dengan stok yang baru masuk (lihat stokDulu).
		SudahAda string `json:"sudah_ada"`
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
		baris := r.nomor(i)
		perluMerk := r.Jumlah > 0 || r.HargaPasaran > 0 || r.StokIdeal != nil || r.StokIdealMinimal != nil ||
			len(r.HargaLain) > 0 || len(r.HargaMobil) > 0 ||
			strings.TrimSpace(r.SKU) != "" || strings.TrimSpace(r.KodeBarcode) != ""
		switch {
		case strings.TrimSpace(r.NamaProduk) == "":
			api.Error(c, api.BadRequest(fmt.Sprintf("Baris %d: Nama Produk kosong", baris)))
			return
		case strings.TrimSpace(r.Merk) == "" && perluMerk:
			api.Error(c, api.BadRequest(fmt.Sprintf("Baris %d: Merk wajib diisi kalau ada stok, harga, stok ideal, SKU, atau kode barcode", baris)))
			return
		case r.Jumlah < 0 || (r.StokIdeal != nil && *r.StokIdeal < 0) || (r.StokIdealMinimal != nil && *r.StokIdealMinimal < 0):
			api.Error(c, api.BadRequest(fmt.Sprintf("Baris %d: jumlah stok / stok ideal tidak boleh negatif", baris)))
			return
		case r.HargaModal < 0 || r.HargaPasaran < 0:
			api.Error(c, api.BadRequest(fmt.Sprintf("Baris %d: harga tidak boleh negatif", baris)))
			return
		case r.StokIdeal != nil && r.StokIdealMinimal != nil && *r.StokIdeal < *r.StokIdealMinimal:
			api.Error(c, api.BadRequest(fmt.Sprintf("Baris %d: Stok Ideal tidak boleh di bawah Stok Ideal Minimal", baris)))
			return
		}
		if err := r.cekHarga(); err != nil {
			api.Error(c, api.BadRequest(fmt.Sprintf("Baris %d: %s", baris, err)))
			return
		}
	}

	hasil, err := h.jalankanImport(c, api.KatalogID(c), api.StoreID(c), b.Rows, b.SudahAda)
	if errors.Is(err, errAdaDobel) {
		if b.SudahAda == dobelTanya {
			api.OK(c, hasil) // {"sudah_ada": [...]}: belum ada yang disimpan, aplikasi menanyakan ke pengguna
			return
		}
		// Aplikasi versi lama belum bisa memilih: tolak supaya stok tidak dobel.
		api.Error(c, api.Conflict(fmt.Sprintf("%d barang di file ini sudah masuk stok sebelumnya, jadi import dibatalkan supaya "+
			"stok tidak dobel. Pakai aplikasi Admin terbaru untuk memasukkan yang belum saja", len(hasil["sudah_ada"].([]gin.H)))))
		return
	}
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, hasil)
}

// Pilihan untuk baris stok yang sudah pernah masuk.
const (
	dobelTanya  = "tanya"  // jangan simpan apa pun, kembalikan daftarnya
	dobelLewati = "lewati" // stoknya tidak ditambah lagi; data katalognya tetap diperbarui
	dobelTambah = "tambah" // memang barang datang lagi: tetap ditambah
)

var errAdaDobel = errors.New("ada baris yang sudah masuk")

// jalankanImport menyimpan semua baris dalam satu transaksi: ada satu baris gagal = tidak ada yang masuk, jadi file
// yang sama aman diimport ulang. Import di katalog yang sama bergantian, supaya tombol yang ditekan dua kali atau
// kiriman ulang karena koneksi putus tidak saling mendahului pengecekan stok dobel.
func (h *Handler) jalankanImport(ctx context.Context, katalogID, tokoID string, rows []barisImport, mode string) (gin.H, error) {
	conn, err := h.db.Conn(ctx)
	if err != nil {
		return nil, err
	}
	defer conn.Close()
	kunci := "import:" + katalogID
	var dapat sql.NullInt64
	if err := conn.QueryRowContext(ctx, `SELECT GET_LOCK(?, 5)`, kunci).Scan(&dapat); err != nil {
		return nil, err
	}
	if dapat.Int64 != 1 {
		return nil, api.Conflict("Import lain masih berjalan. Tunggu sebentar lalu coba lagi")
	}
	defer func() {
		_, _ = conn.ExecContext(context.WithoutCancel(ctx), `DO RELEASE_LOCK(?)`, kunci)
	}()
	var hasil gin.H
	err = h.denganKodeCukup(ctx, katalogID, func() error {
		tx, err := conn.BeginTx(ctx, nil)
		if err != nil {
			return err
		}
		defer tx.Rollback() // tidak berpengaruh setelah Commit
		if hasil, err = h.simpanImport(ctx, tx, katalogID, tokoID, rows, mode); err != nil {
			return err
		}
		return tx.Commit()
	})
	return hasil, err
}

// hariCekDobel: stok yang masuk dalam sekian hari terakhir dibandingkan dengan isi file.
const hariCekDobel = 30

// stokDulu menghitung stok yang sudah ada sebelum import ini: produk + merk + sales + jumlah masuk sama. Harga modal
// tidak ikut dibandingkan supaya file yang harganya dibetulkan lalu diimport ulang tetap ketahuan.
type stokDulu map[string]*struct {
	sisa  int
	kapan string
}

// cek: true kalau baris ini cocok dengan stok yang sudah ada. Satu stok lama hanya dihitung untuk satu baris. Jumlahnya
// dibaca saat kombinasi itu pertama muncul, jadi baris lain di file yang sama tidak dianggap dobel.
func (s stokDulu) cek(ctx context.Context, tx *sql.Tx, tokoID, pmID string, salesID *string, jumlah int) (string, bool, error) {
	kunci := fmt.Sprintf("%s|%v|%d", pmID, salesID != nil, jumlah)
	if salesID != nil {
		kunci += "|" + *salesID
	}
	d, ok := s[kunci]
	if !ok {
		d = &struct {
			sisa  int
			kapan string
		}{}
		if err := tx.QueryRowContext(ctx, `
			SELECT COUNT(*), COALESCE(DATE_FORMAT(MAX(created_at), '%d/%m/%Y %H.%i'), '') FROM stok_masuk
			WHERE store_id = ? AND produk_merk_id = ? AND sales_id <=> ? AND jumlah = ? AND created_at >= NOW() - INTERVAL ? DAY`,
			tokoID, pmID, salesID, jumlah, hariCekDobel).Scan(&d.sisa, &d.kapan); err != nil {
			return "", false, err
		}
		s[kunci] = d
	}
	if d.sisa == 0 {
		return "", false, nil
	}
	d.sisa--
	return d.kapan, true, nil
}

func (h *Handler) simpanImport(ctx context.Context, tx *sql.Tx, katalogID, tokoID string, rows []barisImport, mode string) (gin.H, error) {
	dibuat := map[string]int{}
	hasil, sudahAda := []gin.H{}, []gin.H{}
	dulu := stokDulu{}
	masuk := 0
	gagal := func(i int, err error) error {
		var e *api.Err
		if !errors.As(err, &e) {
			return fmt.Errorf("import baris %d: %w", rows[i].nomor(i), err) // dicatat di log, pesan umum ke user
		}
		return api.BadRequest(fmt.Sprintf("Baris %d: %s (belum ada barang yang masuk, betulkan lalu import lagi)", rows[i].nomor(i), e.Pesan))
	}
	for i, r := range rows {
		r.NamaProduk, r.Merk, r.Sales = rapikanSpasi(r.NamaProduk), rapikanSpasi(r.Merk), rapikanSpasi(r.Sales)
		namaID, err := h.cariAtauBuatMaster(ctx, tx, "produk", r.NamaProduk, katalogID, dibuat)
		if err != nil {
			return nil, gagal(i, err)
		}
		if strings.TrimSpace(r.KataKunci) != "" {
			var lama sql.NullString
			err := tx.QueryRowContext(ctx, `SELECT kata_kunci FROM nama_produk WHERE id = ?`, namaID).Scan(&lama)
			if baru := gabungKataKunci(lama.String, r.KataKunci); err == nil && baru != lama.String {
				_, err = tx.ExecContext(ctx, `UPDATE nama_produk SET kata_kunci = ? WHERE id = ?`, baru, namaID)
			}
			if err != nil {
				return nil, gagal(i, err)
			}
		}
		var mobil []mobilProduk
		idMobil := map[string]string{}
		mobilFile, err := r.daftarMobil()
		if err != nil {
			return nil, gagal(i, err)
		}
		for _, m := range mobilFile {
			mid, err := h.cariAtauBuatMaster(ctx, tx, "mobil", m.nama, katalogID, dibuat)
			if err != nil {
				return nil, gagal(i, err)
			}
			idMobil[strings.ToLower(m.nama)] = mid
			mobil = append(mobil, mobilProduk{mobilID: mid, dari: m.dari, sampai: m.sampai, tipe: m.tipe})
		}
		produkID, baru, err := cariAtauBuatProduk(ctx, tx, katalogID, namaID, mobil)
		if err != nil {
			return nil, gagal(i, err)
		}
		if baru {
			dibuat["barang"]++
		}
		if note := strings.TrimSpace(r.Note); note != "" {
			if _, err := tx.ExecContext(ctx, `UPDATE produk SET note = ? WHERE id = ?`, note, produkID); err != nil {
				return nil, gagal(i, err)
			}
		}
		var salesID *string
		if s := strings.TrimSpace(r.Sales); s != "" {
			sid, err := h.cariAtauBuatMaster(ctx, tx, "sales", s, katalogID, dibuat)
			if err != nil {
				return nil, gagal(i, err)
			}
			salesID = &sid
		}
		rak := strings.ToUpper(strings.TrimSpace(r.Rak))
		if rak != "" {
			if _, err := h.cariAtauBuatMaster(ctx, tx, "rak", rak, katalogID, dibuat); err != nil {
				return nil, gagal(i, err)
			}
		}
		merk := strings.TrimSpace(r.Merk)
		if merk == "" { // hanya produk + mobil
			masuk++
			continue
		}
		merkID, err := h.cariAtauBuatMaster(ctx, tx, "merk", merk, katalogID, dibuat)
		if err != nil {
			return nil, gagal(i, err)
		}

		// Merk di produk: dibuat kalau belum ada; kolom yang diisi di Excel menimpa data lama.
		sku := strings.TrimSpace(r.SKU)
		var pmID string
		err = tx.QueryRowContext(ctx, `SELECT id FROM produk_merk WHERE produk_id = ? AND merk_id = ?`, produkID, merkID).Scan(&pmID)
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
			_, err = tx.ExecContext(ctx, `
				INSERT INTO produk_merk (id, produk_id, merk_id, harga_pasaran, harga_pasaran_tanggal, harga_pasaran_diubah,
				                         stok_ideal, stok_ideal_otomatis, stok_ideal_tanggal, sku, rak)
				VALUES (?, ?, ?, ?, ?, IF(? IS NULL, NULL, NOW()), ?, ?, ?, ?, ?)`, pmID, produkID, merkID, r.HargaPasaran, tgl, tgl,
				ideal, otomatis,
				tanggalKalau(!otomatis), nilaiAtauNil(sku), nilaiAtauNil(rak))
		} else if err == nil {
			if r.HargaPasaran > 0 {
				_, err = tx.ExecContext(ctx, `
					UPDATE produk_merk SET harga_pasaran_tanggal = IF(harga_pasaran <> ?, CURDATE(), harga_pasaran_tanggal),
					       harga_pasaran_diubah = IF(harga_pasaran <> ?, NOW(), harga_pasaran_diubah),
					       harga_pasaran = ? WHERE id = ?`, r.HargaPasaran, r.HargaPasaran, r.HargaPasaran, pmID)
			}
			if err == nil && r.StokIdeal != nil {
				_, err = tx.ExecContext(ctx, `
					UPDATE produk_merk SET stok_ideal_tanggal = IF(stok_ideal <> ?, CURDATE(), stok_ideal_tanggal),
					       stok_ideal = GREATEST(?, COALESCE(?, stok_ideal_minimal)), stok_ideal_otomatis = 0 WHERE id = ? AND kelompok_id IS NULL`,
					*r.StokIdeal, *r.StokIdeal, r.StokIdealMinimal, pmID)
			}
			if err == nil && sku != "" {
				_, err = tx.ExecContext(ctx, `UPDATE produk_merk SET sku = ? WHERE id = ?`, sku, pmID)
			}
		}
		if err != nil {
			return nil, gagal(i, err)
		}
		if err := h.simpanTambahanImport(ctx, tx, katalogID, pmID, r, mobilFile, idMobil, dibuat); err != nil {
			return nil, gagal(i, err)
		}
		masuk++
		if r.Jumlah <= 0 { // masuk katalog tanpa stok
			continue
		}
		kapan, dobel, err := dulu.cek(ctx, tx, tokoID, pmID, salesID, r.Jumlah)
		if err != nil {
			return nil, gagal(i, err)
		}
		if dobel && mode != dobelTambah {
			sudahAda = append(sudahAda, gin.H{"baris": r.nomor(i), "nama": strings.TrimSpace(r.NamaProduk),
				"mobil": strings.TrimSpace(r.Mobil), "merk": merk, "jumlah": r.Jumlah, "kapan": kapan})
			continue
		}

		barcode := strings.ToUpper(strings.ReplaceAll(strings.TrimSpace(r.KodeBarcode), " ", ""))
		if barcode == "" {
			if barcode, err = SusunBarcode(ctx, tx, katalogID, pmID, salesID); err != nil {
				return nil, gagal(i, err)
			}
		}
		stokID := uuid.NewString()
		if _, err := tx.ExecContext(ctx, `
			INSERT INTO stok_masuk (id, store_id, produk_merk_id, sales_id, harga_modal, jumlah, sisa, tanggal_masuk, barcode, rak)
			VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
			stokID, tokoID, pmID, salesID, r.HargaModal, r.Jumlah, r.Jumlah, hariIni(), barcode, nilaiAtauNil(rak)); err != nil {
			return nil, gagal(i, err)
		}
		hasil = append(hasil, gin.H{
			"baris": i, "stok_id": stokID, "nama": strings.TrimSpace(r.NamaProduk), "produk_id": produkID,
			"merk": merk, "barcode": barcode, "jumlah": r.Jumlah, "rak": rak,
		})
	}
	if len(sudahAda) > 0 && mode != dobelLewati {
		return gin.H{"sudah_ada": sudahAda}, errAdaDobel
	}
	// Teks mobil untuk stiker dimuat sekali di akhir, setelah semua produk baru dibuat.
	label, err := MobilLabelMap(ctx, tx, katalogID)
	if err != nil {
		return nil, err
	}
	for _, x := range hasil {
		x["mobil"] = label[x["produk_id"].(string)]
	}
	return gin.H{"label": hasil, "dibuat": dibuat, "masuk": masuk, "dilewati": len(sudahAda)}, nil
}
