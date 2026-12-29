package katalog

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"net/http"
	"strings"

	"github.com/gin-gonic/gin"
	"github.com/go-sql-driver/mysql"
	"github.com/google/uuid"
	"github.com/rakapos/backend/internal/api"
	"github.com/rs/zerolog/log"
)

type masterDef struct {
	jenis string
	table string
	cols  []string // cols[0] wajib diisi dan jadi urutan
	kode  string   // kolom kode barcode (panjang tetap sesuai AturanBarcode), di-generate dari cols[0] kalau kosong
}

var masters = map[string]masterDef{
	"produk": {"produk", "nama_produk", []string{"nama", "kode_barcode", "kata_kunci"}, "kode_barcode"},
	"mobil":  {"mobil", "mobil", []string{"nama", "nama_layar", "nama_barcode", "kode_barcode"}, "kode_barcode"},
	"merk":   {"merk", "merk", []string{"nama", "kode_barcode"}, "kode_barcode"},
	"sales":  {"sales", "sales", []string{"nama", "kode_barcode"}, "kode_barcode"},
	"rak":    {"rak", "rak", []string{"kode"}, ""},
	// Nama harga pasaran tambahan (pilihan "Lainnya" di isian Harga Pasaran Tambahan).
	"pasaran": {"pasaran", "nama_pasaran", []string{"nama"}, ""},
}

func (h *Handler) master(c *gin.Context) (masterDef, bool) {
	def, ok := masters[c.Param("jenis")]
	if !ok {
		api.Fail(c, http.StatusNotFound, "Jenis nama tidak dikenal")
	}
	return def, ok
}

func (h *Handler) listMaster(c *gin.Context) {
	def, ok := h.master(c)
	if !ok {
		return
	}
	query := fmt.Sprintf(`SELECT id, %s FROM %s WHERE store_id = ?`, strings.Join(def.cols, ", "), def.table)
	args := []any{api.KatalogID(c)}
	if q := strings.TrimSpace(c.Query("q")); q != "" {
		var ors []string
		for _, col := range def.cols {
			ors = append(ors, col+" LIKE ?")
			args = append(args, "%"+q+"%")
		}
		query += " AND (" + strings.Join(ors, " OR ") + ")"
	}
	query += " ORDER BY " + def.cols[0]

	rows, err := h.db.QueryContext(c, query, args...)
	if err != nil {
		api.Error(c, err)
		return
	}
	defer rows.Close()

	out := []map[string]any{}
	for rows.Next() {
		vals := make([]sql.NullString, len(def.cols)+1)
		ptrs := make([]any, len(vals))
		for i := range vals {
			ptrs[i] = &vals[i]
		}
		if err := rows.Scan(ptrs...); err != nil {
			api.Error(c, err)
			return
		}
		out = append(out, masterJSON(def, vals))
	}
	if err := rows.Err(); err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, out)
}

func masterJSON(def masterDef, vals []sql.NullString) map[string]any {
	m := map[string]any{"id": vals[0].String}
	for i, col := range def.cols {
		m[col] = nullStr(vals[i+1])
	}
	return m
}

func (h *Handler) simpanMaster(c *gin.Context) {
	def, ok := h.master(c)
	if !ok {
		return
	}
	var body map[string]*string
	if !api.Bind(c, &body) {
		return
	}
	storeID := api.KatalogID(c)
	id := c.Param("id")

	var vals []any
	err := h.denganKodeCukup(c, storeID, func() (err error) {
		vals, err = h.isiMaster(c, h.db, def, body, storeID, id)
		return err
	})
	if err != nil {
		api.Error(c, err)
		return
	}

	if id == "" {
		id = uuid.NewString()
		cols := append([]string{"id", "store_id"}, def.cols...)
		args := append([]any{id, storeID}, vals...)
		_, err = h.db.ExecContext(c, fmt.Sprintf(`INSERT INTO %s (%s) VALUES (%s)`,
			def.table, strings.Join(cols, ", "), strings.TrimSuffix(strings.Repeat("?, ", len(cols)), ", ")), args...)
	} else {
		sets := make([]string, len(def.cols))
		for i, col := range def.cols {
			sets[i] = col + " = ?"
		}
		var res sql.Result
		res, err = h.db.ExecContext(c, fmt.Sprintf(`UPDATE %s SET %s WHERE id = ? AND store_id = ?`,
			def.table, strings.Join(sets, ", ")), append(vals, id, storeID)...)
		if err == nil {
			if n, _ := res.RowsAffected(); n == 0 {
				var ada int
				_ = h.db.QueryRowContext(c, fmt.Sprintf(`SELECT COUNT(*) FROM %s WHERE id = ? AND store_id = ?`, def.table), id, storeID).Scan(&ada)
				if ada == 0 {
					err = api.NotFound("Data tidak ditemukan")
				}
			}
		}
	}
	if err != nil {
		api.Error(c, err)
		return
	}

	out := map[string]any{"id": id}
	for i, col := range def.cols {
		out[col] = vals[i]
	}
	api.OK(c, out)
}

// kodeSaran: kode barcode otomatis untuk nama yang sedang diketik di form (belum disimpan), supaya langsung
// tampil di isian dan masih bisa diubah. Hasilnya sama dengan kode yang dibuat server kalau isian dikosongkan.
func (h *Handler) kodeSaran(c *gin.Context) {
	def, ok := h.master(c)
	if !ok {
		return
	}
	nama := strings.TrimSpace(c.Query("nama"))
	if def.kode == "" || nama == "" {
		api.OK(c, gin.H{"kode": ""})
		return
	}
	storeID := api.KatalogID(c)
	a, err := LoadAturan(c, h.db, storeID)
	if err != nil {
		api.Error(c, err)
		return
	}
	panjang := a.panjangMaster(def.jenis)
	kode, err := h.kodeUnik(c, h.db, def, storeID, c.Query("id"), nama, kodeDasarJenis(def.jenis, nama, panjang, a.huruf()), a.huruf(), nil)
	if errors.As(err, new(errKodeHabis)) {
		// Kode sepanjang ini habis: isian dibiarkan kosong, panjang kode ditambah saat namanya disimpan.
		api.OK(c, gin.H{"kode": ""})
		return
	}
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{"kode": kode})
}

// isiMaster memvalidasi body dan mengisi kode/nama turunan yang kosong. q: h.db, atau transaksi yang sedang berjalan
// supaya kode dari nama yang baru dibuat di transaksi itu ikut dihitung.
func (h *Handler) isiMaster(ctx context.Context, q Querier, def masterDef, body map[string]*string, storeID, id string) ([]any, error) {
	get := func(col string) string {
		if v := body[col]; v != nil {
			return strings.TrimSpace(*v)
		}
		return ""
	}
	utama, err := namaUtama(ctx, q, def, storeID, id, get(def.cols[0]))
	if err != nil {
		return nil, err
	}

	panjang, huruf := 0, hurufAsliDefault
	if def.kode != "" {
		a, err := LoadAturan(ctx, q, storeID)
		if err != nil {
			return nil, err
		}
		panjang, huruf = a.panjangMaster(def.jenis), a.huruf()
	}

	vals := make([]any, len(def.cols))
	for i, col := range def.cols {
		v := get(col)
		if i == 0 {
			v = utama
		}
		switch {
		case v != "" && col == def.kode:
			kode, err := h.cekKodeManual(ctx, q, def, storeID, id, v, panjang, utama, huruf)
			if err != nil {
				return nil, err
			}
			vals[i] = kode
		case v != "":
			vals[i] = v
		case col == def.kode:
			kode, err := h.kodeUnik(ctx, q, def, storeID, id, utama, kodeDasarJenis(def.jenis, utama, panjang, huruf), huruf, nil)
			if err != nil {
				return nil, err
			}
			vals[i] = kode
		case col == "nama_layar":
			vals[i] = utama
		case col == "nama_barcode":
			// Nama lengkap dengan spasi: "Panther 2.5" → "PANTHER 2.5".
			s := strings.ToUpper(strings.Join(strings.Fields(utama), " "))
			if r := []rune(s); len(r) > 30 {
				s = strings.TrimSpace(string(r[:30]))
			}
			vals[i] = s
		default:
			vals[i] = nil
		}
	}
	return vals, nil
}

// rapikanSpasi: "Hanger  Ekstra " → "Hanger Ekstra". Spasi dobel tidak kelihatan di layar, tetapi membuat nama yang
// sama tersimpan sebagai dua nama berbeda.
func rapikanSpasi(s string) string { return strings.Join(strings.Fields(s), " ") }

// cariNamaMirip: id nama yang sama kalau spasi dobel dan huruf besar/kecil diabaikan (data lama belum dirapikan).
// "" = tidak ada.
func cariNamaMirip(ctx context.Context, q Querier, def masterDef, storeID, kecualiID, nama string) (string, error) {
	var id string
	err := q.QueryRowContext(ctx, fmt.Sprintf(`SELECT id FROM %s WHERE store_id = ? AND id <> ?
		AND LOWER(TRIM(REGEXP_REPLACE(%s, '[[:space:]]+', ' '))) = LOWER(?) LIMIT 1`, def.table, def.cols[0]),
		storeID, kecualiID, nama).Scan(&id)
	if err == sql.ErrNoRows {
		return "", nil
	}
	return id, err
}

// namaUtama merapikan nama yang disimpan dan menolak nama yang sudah ada. Nama lama yang tidak diubah dibiarkan
// apa adanya supaya isian lainnya tetap bisa disimpan walau kembarannya masih ada.
func namaUtama(ctx context.Context, q Querier, def masterDef, storeID, id, ketikan string) (string, error) {
	nama := rapikanSpasi(ketikan)
	if nama == "" {
		return "", api.BadRequest(strings.ToUpper(def.cols[0][:1]) + def.cols[0][1:] + " wajib diisi")
	}
	if id != "" {
		var lama string
		err := q.QueryRowContext(ctx, fmt.Sprintf(`SELECT %s FROM %s WHERE id = ? AND store_id = ?`, def.cols[0], def.table),
			id, storeID).Scan(&lama)
		if err != nil && err != sql.ErrNoRows {
			return "", err
		}
		if err == nil && strings.TrimSpace(lama) == ketikan {
			return lama, nil
		}
	}
	kembar, err := cariNamaMirip(ctx, q, def, storeID, id, nama)
	if err != nil {
		return "", err
	}
	if kembar != "" {
		return "", api.Conflict("Nama \"" + nama + "\" sudah ada")
	}
	return nama, nil
}

// cekKodeManual: kode yang diketik user harus sepanjang aturan dan belum dipakai.
// Kode lama yang tidak diubah dibiarkan walau panjangnya beda (dirapikan lewat "Samakan kode lama").
func (h *Handler) cekKodeManual(ctx context.Context, q Querier, def masterDef, storeID, id, v string, panjang int, nama, huruf string) (string, error) {
	kode := strings.ToUpper(v)
	if id != "" {
		var lama string
		err := q.QueryRowContext(ctx, fmt.Sprintf(`SELECT %s FROM %s WHERE id = ? AND store_id = ?`, def.kode, def.table),
			id, storeID).Scan(&lama)
		if err == nil && lama == v {
			return v, nil
		}
	}
	if r := bersih(kode); string(r) != kode || len(r) != panjang {
		return "", api.BadRequest(fmt.Sprintf("Kode barcode %s harus %d huruf/angka", def.jenis, panjang))
	}
	if !kodeBolehJenis(def.jenis, nama, kode, huruf) {
		if MerkAsli(nama) {
			return "", api.BadRequest("Merk mengandung asli/original/ori/genuine: kode barcode harus diawali " + hurufAtau(huruf))
		}
		return "", api.BadRequest("Kode barcode diawali " + hurufAtau(huruf) + " khusus merk yang mengandung asli/original/ori/genuine; pakai huruf depan lain")
	}
	var ada int
	if err := q.QueryRowContext(ctx, fmt.Sprintf(`SELECT COUNT(*) FROM %s WHERE store_id = ? AND %s = ? AND id <> ?`,
		def.table, def.kode), storeID, kode, id).Scan(&ada); err != nil {
		return "", err
	}
	if ada > 0 {
		return "", api.Conflict("Kode barcode " + kode + " sudah dipakai")
	}
	return kode, nil
}

// kodeUnik mencari variasi kode dasar (panjang tetap) yang belum dipakai. Dasar dicoba berurutan
// (merk asli: satu per huruf asli, urutan acak): variasi dasar pertama habis → lanjut dasar berikutnya.
// `terpakai` (opsional) berisi kode yang sudah dipesan dalam proses yang sama dan belum tersimpan.
func (h *Handler) kodeUnik(ctx context.Context, q Querier, def masterDef, storeID, id, nama string, dasar []string, huruf string, terpakai map[string]bool) (string, error) {
	var errDB error
	kode, err := kodeBebas(dasar, func(kode string) bool {
		if errDB != nil || terpakai[kode] || !kodeBolehJenis(def.jenis, nama, kode, huruf) {
			return false
		}
		var ada int
		errDB = q.QueryRowContext(ctx, fmt.Sprintf(
			`SELECT COUNT(*) FROM %s WHERE store_id = ? AND %s = ? AND id <> ?`, def.table, def.kode),
			storeID, kode, id).Scan(&ada)
		return errDB == nil && ada == 0
	})
	if errDB != nil {
		return "", errDB
	}
	if err != nil {
		if len(dasar) == 0 {
			return "", err
		}
		return "", errKodeHabis{jenis: def.jenis, panjang: len(dasar[0])}
	}
	return kode, nil
}

// errKodeHabis: semua kode barcode sepanjang ini sudah dipakai (lihat denganKodeCukup).
type errKodeHabis struct {
	jenis   string
	panjang int
}

func (e errKodeHabis) Error() string {
	return fmt.Sprintf("kode barcode %s %d karakter sudah habis", e.jenis, e.panjang)
}

// denganKodeCukup menjalankan kerja; kalau kode barcode habis, panjang kode jenis itu ditambah 1 lalu kerja diulang
// dari awal. kerja tidak boleh meninggalkan data setengah jadi saat gagal (transaksinya sudah dibatalkan), karena
// panjang kode disimpan di luar transaksi supaya baris toko tidak terkunci selama import berjalan.
func (h *Handler) denganKodeCukup(ctx context.Context, storeID string, kerja func() error) error {
	for range maksSegmen * len(jenisBerkode) {
		err := kerja()
		var habis errKodeHabis
		if !errors.As(err, &habis) {
			return err
		}
		if habis.panjang >= maksSegmen {
			break
		}
		kolom := "panjang_kode_" + habis.jenis
		if _, err := h.db.ExecContext(ctx, fmt.Sprintf(`UPDATE stores SET %s = ? WHERE id = ? AND %s <= ?`, kolom, kolom),
			habis.panjang+1, storeID, habis.panjang); err != nil {
			return err
		}
		log.Info().Str("toko", storeID).Str("jenis", habis.jenis).Int("panjang", habis.panjang+1).
			Msg("kode barcode habis, panjang kode ditambah otomatis")
	}
	return api.Conflict("Kode barcode sudah habis. Hapus nama yang tidak dipakai di Daftar Nama")
}

func (h *Handler) hapusMaster(c *gin.Context) {
	def, ok := h.master(c)
	if !ok {
		return
	}
	jenis := map[string]string{"produk": "Nama produk", "mobil": "Mobil", "merk": "Merk", "sales": "Sales", "rak": "Rak", "pasaran": "Nama pasaran"}[def.jenis]
	err := h.hapusKeSampah(c, jenis, fmt.Sprintf(`SELECT %s FROM %s WHERE id = ?`, def.cols[0], def.table), def.table,
		c.Param("id"), fmt.Sprintf(`DELETE FROM %s WHERE id = ? AND store_id = ?`, def.table), c.Param("id"), api.KatalogID(c))
	var me *mysql.MySQLError
	if errors.As(err, &me) && me.Number == 1451 {
		api.Fail(c, http.StatusConflict, "Nama masih dipakai produk")
		return
	}
	if errTidakAda(err) {
		api.Fail(c, http.StatusNotFound, "Data tidak ditemukan")
		return
	}
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, nil)
}
