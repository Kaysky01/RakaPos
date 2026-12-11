package katalog

import (
	"context"
	"database/sql"
	"encoding/json"
	"fmt"
	"hash/fnv"
	"math/rand"
	"sort"
	"strconv"
	"strings"
	"sync"
	"unicode"

	"github.com/gin-gonic/gin"
	"github.com/rakapos/backend/internal/api"
	"github.com/rs/zerolog/log"
)

// KunciKode: angka yang punya huruf pengganti di Setting Kode.
var KunciKode = []string{"1", "2", "3", "4", "5", "6", "7", "8", "9", "0", "00", "000"}

// EncodeKode menyamarkan harga: digit depan → huruf, lalu huruf "000" sebanyak
// kelompok tiga nol di belakang, lalu huruf "00"/"0" untuk sisanya (PDF hal. 1: "CLJ" = 30000).
func EncodeKode(n int64, peta map[string]string) string {
	s := strconv.FormatInt(n, 10)
	if n == 0 {
		return peta["0"]
	}
	depan := strings.TrimRight(s, "0")
	nol := len(s) - len(depan)

	var b strings.Builder
	for _, d := range depan {
		b.WriteString(peta[string(d)])
	}
	for i := 0; i < nol/3; i++ {
		b.WriteString(peta["000"])
	}
	switch nol % 3 {
	case 2:
		b.WriteString(peta["00"])
	case 1:
		b.WriteString(peta["0"])
	}
	return b.String()
}

// KodeModal: peta huruf modal + jumlah huruf acak yang diselipkan supaya kode tidak mudah terbaca.
type KodeModal struct {
	Peta map[string]string
	Acak int
	// Bulat: Pembulatan Tampilan Harga Modal (PDF hal. 54), dibulatkan ke atas sebelum dijadikan kode.
	Bulat []Pembulatan
}

// Encode: kode modal dengan huruf acak di posisi acak (depan/tengah/belakang), mis. 125000 → ABEM → PABQEMY.
// Huruf acak diambil dari huruf yang TIDAK dipakai di peta, jadi kode asli tetap bisa dibaca dengan membuangnya.
// Acakan ditentukan dari seed (mis. id batch), jadi kode yang sama tidak berubah tiap layar dibuka ulang.
func (k KodeModal) Encode(n int64, seed string) string {
	n = k.Bulatkan(n)
	return sisipAcak(EncodeKode(n, k.Peta), k.Peta, k.Acak, seed+"|"+strconv.FormatInt(n, 10))
}

// Bulatkan: modal yang tampil sebagai angka asli, dibulatkan dengan Pembulatan Tampilan Harga Modal
// (sama dengan angka di balik kodenya).
func (k KodeModal) Bulatkan(n int64) int64 {
	return bulatkan(n, k.Bulat)
}

var poolAcak = sync.Pool{New: func() any { return rand.New(rand.NewSource(1)) }}

func sisipAcak(kode string, peta map[string]string, jumlah int, seed string) string {
	if jumlah <= 0 || kode == "" {
		return kode
	}
	dipakai := map[rune]bool{}
	for _, h := range peta {
		for _, r := range h {
			dipakai[unicode.ToUpper(r)] = true
		}
	}
	var bebas []rune
	for r := 'A'; r <= 'Z'; r++ {
		if !dipakai[r] {
			bebas = append(bebas, r)
		}
	}
	if len(bebas) == 0 {
		return kode
	}
	f := fnv.New64a()
	f.Write([]byte(seed))
	// Generator dipakai ulang dari pool lalu di-Seed: urutan acaknya identik dengan rand.New(rand.NewSource(seed)),
	// tapi tanpa alokasi ±5KB per kode (daftar ribuan barang jadi jauh lebih ringan).
	rng := poolAcak.Get().(*rand.Rand)
	defer poolAcak.Put(rng)
	rng.Seed(int64(f.Sum64()))
	out := []rune(kode)
	for i := 0; i < jumlah; i++ {
		pos := rng.Intn(len(out) + 1)
		huruf := bebas[rng.Intn(len(bebas))]
		out = append(out[:pos], append([]rune{huruf}, out[pos:]...)...)
	}
	return string(out)
}

func loadPeta(ctx context.Context, db *sql.DB, storeID, jenis string) (map[string]string, error) {
	rows, err := db.QueryContext(ctx, `SELECT angka, huruf FROM kode_harga WHERE store_id = ? AND jenis = ?`, storeID, jenis)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	peta := map[string]string{}
	for rows.Next() {
		var angka, huruf string
		if err := rows.Scan(&angka, &huruf); err != nil {
			return nil, err
		}
		peta[angka] = huruf
	}
	return peta, rows.Err()
}

func LoadKodeModal(ctx context.Context, db *sql.DB, storeID string) (KodeModal, error) {
	peta, err := loadPeta(ctx, db, storeID, "modal")
	if err != nil {
		return KodeModal{}, err
	}
	k := KodeModal{Peta: peta}
	var bulat []byte
	err = db.QueryRowContext(ctx, `SELECT kode_acak_modal, modal_pembulatan FROM stores WHERE id = ?`, storeID).Scan(&k.Acak, &bulat)
	if err == sql.ErrNoRows {
		err = nil
	}
	if err == nil && len(bulat) > 0 {
		if e := json.Unmarshal(bulat, &k.Bulat); e != nil {
			log.Warn().Err(e).Msg("modal_pembulatan rusak, diabaikan")
		}
	}
	return k, err
}

// LoadKodePasaran: peta huruf harga pasaran (tanpa kode acak).
func LoadKodePasaran(ctx context.Context, db *sql.DB, storeID string) (map[string]string, error) {
	return loadPeta(ctx, db, storeID, "pasaran")
}

const maksAcakModal = 5

func (h *Handler) getKodeHarga(c *gin.Context) {
	storeID := api.KatalogID(c)
	modal, err := LoadKodeModal(c, h.db, storeID)
	if err != nil {
		api.Error(c, err)
		return
	}
	pasaran, err := LoadKodePasaran(c, h.db, storeID)
	if err != nil {
		api.Error(c, err)
		return
	}
	bulat := modal.Bulat
	if bulat == nil {
		bulat = []Pembulatan{}
	}
	api.OK(c, gin.H{"modal": modal.Peta, "pasaran": pasaran, "acak_modal": modal.Acak, "maks_acak": maksAcakModal,
		"pembulatan_modal": bulat})
}

// putPembulatanModal: Setting Kode "Pembulatan Tampilan Harga Modal". Daftar kosong = tanpa pembulatan.
func (h *Handler) putPembulatanModal(c *gin.Context) {
	var b struct {
		Pembulatan []Pembulatan `json:"pembulatan"`
	}
	if !api.Bind(c, &b) {
		return
	}
	sort.Slice(b.Pembulatan, func(i, j int) bool { return b.Pembulatan[i].Dari < b.Pembulatan[j].Dari })
	if err := validasiPembulatan(b.Pembulatan); err != nil {
		api.Error(c, err)
		return
	}
	var nilai any
	if len(b.Pembulatan) > 0 {
		raw, _ := json.Marshal(b.Pembulatan)
		nilai = string(raw)
	}
	if _, err := h.db.ExecContext(c, `UPDATE stores SET modal_pembulatan = ? WHERE id = ?`, nilai, api.KatalogID(c)); err != nil {
		api.Error(c, err)
		return
	}
	h.getKodeHarga(c)
}

// validasiPeta: 12 angka wajib terisi, satu huruf A–Z per angka, tidak boleh ada huruf kembar (kode harus bisa dibaca balik).
func validasiPeta(nama string, peta map[string]string) (map[string]string, error) {
	out := map[string]string{}
	dipakai := map[string]string{}
	for _, a := range KunciKode {
		h := strings.ToUpper(strings.TrimSpace(peta[a]))
		if len(h) != 1 || h[0] < 'A' || h[0] > 'Z' {
			return nil, api.BadRequest(fmt.Sprintf("Kode %s: angka %s harus diisi satu huruf A–Z", nama, a))
		}
		if lain, ok := dipakai[h]; ok {
			return nil, api.BadRequest(fmt.Sprintf("Kode %s: huruf %s dipakai untuk %s dan %s", nama, h, lain, a))
		}
		dipakai[h] = a
		out[a] = h
	}
	return out, nil
}

func (h *Handler) putKodeHarga(c *gin.Context) {
	var b struct {
		Modal     map[string]string `json:"modal"`
		Pasaran   map[string]string `json:"pasaran"`
		AcakModal int               `json:"acak_modal"`
	}
	if !api.Bind(c, &b) {
		return
	}
	modal, err := validasiPeta("modal", b.Modal)
	if err != nil {
		api.Error(c, err)
		return
	}
	pasaran, err := validasiPeta("pasaran", b.Pasaran)
	if err != nil {
		api.Error(c, err)
		return
	}
	if b.AcakModal < 0 || b.AcakModal > maksAcakModal {
		api.Error(c, api.BadRequest(fmt.Sprintf("Jumlah kode acak 0 sampai %d", maksAcakModal)))
		return
	}
	storeID := api.KatalogID(c)
	err = h.tx(c, func(tx *sql.Tx) error {
		for jenis, peta := range map[string]map[string]string{"modal": modal, "pasaran": pasaran} {
			for angka, huruf := range peta {
				if _, err := tx.ExecContext(c, `
					INSERT INTO kode_harga (store_id, jenis, huruf, angka) VALUES (?, ?, ?, ?)
					ON DUPLICATE KEY UPDATE huruf = VALUES(huruf)`, storeID, jenis, huruf, angka); err != nil {
					return err
				}
			}
		}
		_, err := tx.ExecContext(c, `UPDATE stores SET kode_acak_modal = ? WHERE id = ?`, b.AcakModal, storeID)
		return err
	})
	if err != nil {
		api.Error(c, err)
		return
	}
	h.getKodeHarga(c)
}
