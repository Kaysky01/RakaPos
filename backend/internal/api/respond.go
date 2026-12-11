package api

import (
	"database/sql"
	"errors"
	"net/http"

	"github.com/gin-gonic/gin"
	"github.com/go-sql-driver/mysql"
	"github.com/rs/zerolog/log"
)

func OK(c *gin.Context, data any) {
	c.JSON(http.StatusOK, gin.H{"data": data})
}

func Fail(c *gin.Context, status int, pesan string) {
	c.AbortWithStatusJSON(status, gin.H{"error": pesan})
}

// Error memetakan error ke respon HTTP: *Err dipakai apa adanya, error MySQL
// duplikat/FK jadi 409, sisanya dicatat dan disembunyikan dari user.
func Error(c *gin.Context, err error) {
	var e *Err
	if errors.As(err, &e) {
		Fail(c, e.Status, e.Pesan)
		return
	}
	if errors.Is(err, sql.ErrNoRows) {
		Fail(c, http.StatusNotFound, "Data tidak ditemukan")
		return
	}
	var me *mysql.MySQLError
	if errors.As(err, &me) {
		switch me.Number {
		case 1062:
			Fail(c, http.StatusConflict, "Nama sudah ada")
			return
		case 1451:
			Fail(c, http.StatusConflict, "Data masih dipakai, tidak bisa dihapus")
			return
		}
	}
	log.Error().Err(err).Str("path", c.FullPath()).Msg("request gagal")
	Fail(c, http.StatusInternalServerError, "Terjadi kesalahan di server")
}

type Err struct {
	Status int
	Pesan  string
}

func (e *Err) Error() string { return e.Pesan }

func BadRequest(pesan string) error { return &Err{http.StatusBadRequest, pesan} }
func NotFound(pesan string) error   { return &Err{http.StatusNotFound, pesan} }
func Conflict(pesan string) error   { return &Err{http.StatusConflict, pesan} }

// StoreID: toko tempat akun login. Stok, transaksi, akun, dan pengaturan toko memakai ini.
func StoreID(c *gin.Context) string { return c.GetString("store_id") }

// KatalogID: toko pusat kelompok, pemilik katalog bersama (nama produk, mobil, merk, sales, produk,
// kode modal, aturan barcode). Untuk toko pusat atau toko tanpa kelompok sama dengan StoreID.
func KatalogID(c *gin.Context) string { return c.GetString("katalog_id") }

// TipeToko: "pusat" atau "cabang".
func TipeToko(c *gin.Context) string { return c.GetString("tipe_toko") }

// TokoKelompokSQL: subquery id semua toko satu kelompok dengan toko pusat (parameter: KatalogID).
const TokoKelompokSQL = `SELECT t.id FROM stores t JOIN stores k ON k.id = ?
	WHERE t.id = k.id OR (k.kelompok_id IS NOT NULL AND t.kelompok_id = k.kelompok_id)`

// TokoPelangganSQL: subquery id toko yang berbagi daftar pelanggan dengan toko ini (parameter: StoreID).
// Regional dengan pelanggan_gabung = 1: semua toko regional itu; selain itu hanya toko ini sendiri.
const TokoPelangganSQL = `SELECT t.id FROM stores s JOIN stores t ON t.id = s.id
	OR (t.kelompok_id = s.kelompok_id AND EXISTS (SELECT 1 FROM kelompok_toko k WHERE k.id = s.kelompok_id AND k.pelanggan_gabung = 1))
	WHERE s.id = ?`

func UserID(c *gin.Context) string { return c.GetString("user_id") }

// Pemilik: akun pemilik, boleh semua toko & semua panel.
func Pemilik(c *gin.Context) bool { return c.GetBool("pemilik") }

// PunyaPanel: akun boleh membuka panel ini di toko yang sedang aktif (pemilik selalu boleh).
func PunyaPanel(c *gin.Context, panel string) bool {
	if Pemilik(c) {
		return true
	}
	p, _ := c.Get("panel")
	m, _ := p.(map[string]bool)
	return m[panel]
}

// PanelAktif: panel akun di toko yang sedang aktif (kosong untuk pemilik: artinya semua).
func PanelAktif(c *gin.Context) map[string]bool {
	p, _ := c.Get("panel")
	m, _ := p.(map[string]bool)
	return m
}

// Bind membaca body JSON; pesan error generik karena detail validasi Go tidak berguna bagi kasir.
func Bind(c *gin.Context, v any) bool {
	if err := c.ShouldBindJSON(v); err != nil {
		Fail(c, http.StatusBadRequest, "Data yang dikirim tidak valid")
		return false
	}
	return true
}
