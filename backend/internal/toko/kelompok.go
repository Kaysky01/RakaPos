// Package toko: kelompok toko (Pengaturan Umum "Kelompokan toko").
// Satu kelompok = satu toko pusat + beberapa cabang di server yang sama. Pusat memegang katalog
// bersama dan mengatur kelompok; tiap toko punya stok, transaksi, dan akun sendiri.
package toko

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"net/http"
	"regexp"
	"strings"

	"github.com/gin-gonic/gin"
	"github.com/go-sql-driver/mysql"
	"github.com/google/uuid"

	"github.com/rakapos/backend/internal/api"
	"github.com/rakapos/backend/internal/auth"
)

type Handler struct {
	db *sql.DB
}

func NewHandler(db *sql.DB) *Handler { return &Handler{db: db} }

func (h *Handler) Register(r gin.IRouter) {
	r.GET("/kelompok-toko", h.lihat)
	r.PUT("/kelompok-toko", h.ubahNama)
	r.POST("/kelompok-toko/cabang", h.tambahCabang)
	r.PUT("/kelompok-toko/cabang/:id", h.ubahCabang)
}

type tokoJSON struct {
	ID         string  `json:"id"`
	Kode       string  `json:"kode"`
	Nama       string  `json:"nama"`
	Alamat     *string `json:"alamat"`
	Telp       *string `json:"telp"`
	Tipe       string  `json:"tipe"`
	JumlahAkun int     `json:"jumlah_akun"`
	TokoIni    bool    `json:"toko_ini"`
}

func (h *Handler) lihat(c *gin.Context) {
	var kelompokID, nama sql.NullString
	err := h.db.QueryRowContext(c, `
		SELECT k.id, k.nama FROM stores s LEFT JOIN kelompok_toko k ON k.id = s.kelompok_id WHERE s.id = ?`,
		api.StoreID(c)).Scan(&kelompokID, &nama)
	if err != nil {
		api.Error(c, err)
		return
	}
	rows, err := h.db.QueryContext(c, `
		SELECT s.id, s.kode, s.nama, s.alamat, s.telp, s.tipe,
		       (SELECT COUNT(*) FROM users u WHERE u.store_id = s.id AND u.deleted_at IS NULL)
		FROM stores s
		WHERE s.id IN (`+api.TokoKelompokSQL+`)
		ORDER BY s.tipe = 'cabang', s.created_at`, api.KatalogID(c))
	if err != nil {
		api.Error(c, err)
		return
	}
	defer rows.Close()
	list := []tokoJSON{}
	for rows.Next() {
		var t tokoJSON
		var alamat, telp sql.NullString
		if err := rows.Scan(&t.ID, &t.Kode, &t.Nama, &alamat, &telp, &t.Tipe, &t.JumlahAkun); err != nil {
			api.Error(c, err)
			return
		}
		if alamat.Valid {
			t.Alamat = &alamat.String
		}
		if telp.Valid {
			t.Telp = &telp.String
		}
		t.TokoIni = t.ID == api.StoreID(c)
		list = append(list, t)
	}
	if err := rows.Err(); err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{
		"id": kelompokID.String, "nama": nama.String,
		"tipe_toko_ini": api.TipeToko(c), "bisa_atur": api.TipeToko(c) == "pusat",
		"toko": list,
	})
}

// kelompokPusat: id kelompok toko ini; hanya admin toko pusat yang boleh mengubah kelompok.
func (h *Handler) kelompokPusat(ctx context.Context, c *gin.Context) (string, error) {
	if api.TipeToko(c) != "pusat" {
		return "", &api.Err{Status: http.StatusForbidden, Pesan: "Kelompok toko hanya bisa diatur dari toko pusat"}
	}
	var id sql.NullString
	if err := h.db.QueryRowContext(ctx, `SELECT kelompok_id FROM stores WHERE id = ?`, api.StoreID(c)).Scan(&id); err != nil {
		return "", err
	}
	if id.Valid {
		return id.String, nil
	}
	// Toko pusat lama tanpa kelompok: buatkan.
	baru := uuid.NewString()
	tx, err := h.db.BeginTx(ctx, nil)
	if err != nil {
		return "", err
	}
	defer tx.Rollback()
	var nama string
	if err := tx.QueryRowContext(ctx, `SELECT nama FROM stores WHERE id = ? FOR UPDATE`, api.StoreID(c)).Scan(&nama); err != nil {
		return "", err
	}
	if _, err := tx.ExecContext(ctx, `INSERT INTO kelompok_toko (id, nama) VALUES (?, ?)`, baru, namaKelompokUnik(ctx, tx, "Regional "+nama)); err != nil {
		return "", err
	}
	if _, err := tx.ExecContext(ctx, `UPDATE stores SET kelompok_id = ?, tipe = 'pusat' WHERE id = ?`, baru, api.StoreID(c)); err != nil {
		return "", err
	}
	return baru, tx.Commit()
}

func namaKelompokUnik(ctx context.Context, tx *sql.Tx, nama string) string {
	coba := nama
	for i := 2; i < 100; i++ {
		var n int
		if tx.QueryRowContext(ctx, `SELECT COUNT(*) FROM kelompok_toko WHERE nama = ?`, coba).Scan(&n) != nil || n == 0 {
			return coba
		}
		coba = fmt.Sprintf("%s %d", nama, i)
	}
	return nama + " " + uuid.NewString()[:4]
}

func (h *Handler) ubahNama(c *gin.Context) {
	var b struct {
		Nama string `json:"nama"`
	}
	if !api.Bind(c, &b) {
		return
	}
	nama := strings.TrimSpace(b.Nama)
	if nama == "" {
		api.Error(c, api.BadRequest("Nama kelompok wajib diisi"))
		return
	}
	id, err := h.kelompokPusat(c, c)
	if err != nil {
		api.Error(c, err)
		return
	}
	if _, err := h.db.ExecContext(c, `UPDATE kelompok_toko SET nama = ? WHERE id = ?`, nama, id); err != nil {
		if duplikat(err) {
			api.Error(c, api.Conflict("Nama kelompok sudah dipakai"))
			return
		}
		api.Error(c, err)
		return
	}
	h.lihat(c)
}

type cabangBody struct {
	Nama   string  `json:"nama"`
	Alamat *string `json:"alamat"`
	Telp   *string `json:"telp"`
	// Akun admin pertama cabang (hanya saat tambah).
	Admin *struct {
		Nama     string `json:"nama"`
		Username string `json:"username"`
		Password string `json:"password"`
	} `json:"admin"`
}

func (h *Handler) tambahCabang(c *gin.Context) {
	var b cabangBody
	if !api.Bind(c, &b) {
		return
	}
	if api.TipeToko(c) != "pusat" {
		api.Error(c, &api.Err{Status: http.StatusForbidden, Pesan: "Kelompok toko hanya bisa diatur dari toko pusat"})
		return
	}
	nama := strings.TrimSpace(b.Nama)
	switch {
	case nama == "":
		api.Error(c, api.BadRequest("Nama cabang wajib diisi"))
		return
	case b.Admin == nil || strings.TrimSpace(b.Admin.Nama) == "" || strings.TrimSpace(b.Admin.Username) == "":
		api.Error(c, api.BadRequest("Isi nama dan username admin cabang"))
		return
	case strings.ContainsAny(b.Admin.Username, " \t#"):
		api.Error(c, api.BadRequest("Username tidak boleh berisi spasi atau #"))
		return
	case len(b.Admin.Password) < 6:
		api.Error(c, api.BadRequest("Password admin cabang minimal 6 karakter"))
		return
	}
	kelompokID, err := h.kelompokPusat(c, c)
	if err != nil {
		api.Error(c, err)
		return
	}
	hash, err := auth.HashPassword(b.Admin.Password)
	if err != nil {
		api.Error(c, err)
		return
	}

	tx, err := h.db.BeginTx(c, nil)
	if err != nil {
		api.Error(c, err)
		return
	}
	defer tx.Rollback()
	tokoID := uuid.NewString()
	kode, err := kodeTokoUnik(c, tx, nama)
	if err != nil {
		api.Error(c, err)
		return
	}
	if _, err := tx.ExecContext(c, `
		INSERT INTO stores (id, kode, nama, alamat, telp, kelompok_id, tipe) VALUES (?, ?, ?, ?, ?, ?, 'cabang')`,
		tokoID, kode, nama, teks(b.Alamat), teks(b.Telp), kelompokID); err != nil {
		api.Error(c, err)
		return
	}
	adminID := uuid.NewString()
	if _, err := tx.ExecContext(c, `
		INSERT INTO users (id, store_id, nama, username, password, role, is_active) VALUES (?, ?, ?, ?, ?, ?, 1)`,
		adminID, tokoID, strings.TrimSpace(b.Admin.Nama), strings.TrimSpace(b.Admin.Username), hash, auth.RoleAdmin); err != nil {
		if duplikat(err) {
			api.Error(c, api.Conflict("Username admin sudah dipakai di toko lain"))
			return
		}
		api.Error(c, err)
		return
	}
	if err := auth.IsiAksesPeran(c, tx, adminID, tokoID, auth.RoleAdmin); err != nil {
		api.Error(c, err)
		return
	}
	if err := tx.Commit(); err != nil {
		api.Error(c, err)
		return
	}
	h.lihat(c)
}

func (h *Handler) ubahCabang(c *gin.Context) {
	var b cabangBody
	if !api.Bind(c, &b) {
		return
	}
	nama := strings.TrimSpace(b.Nama)
	if nama == "" {
		api.Error(c, api.BadRequest("Nama toko wajib diisi"))
		return
	}
	kelompokID, err := h.kelompokPusat(c, c)
	if err != nil {
		api.Error(c, err)
		return
	}
	res, err := h.db.ExecContext(c, `UPDATE stores SET nama = ?, alamat = ?, telp = ? WHERE id = ? AND kelompok_id = ?`,
		nama, teks(b.Alamat), teks(b.Telp), c.Param("id"), kelompokID)
	if err != nil {
		api.Error(c, err)
		return
	}
	if n, _ := res.RowsAffected(); n == 0 {
		var ada int
		_ = h.db.QueryRowContext(c, `SELECT COUNT(*) FROM stores WHERE id = ? AND kelompok_id = ?`, c.Param("id"), kelompokID).Scan(&ada)
		if ada == 0 {
			api.Error(c, api.NotFound("Toko tidak ada di kelompok ini"))
			return
		}
	}
	h.lihat(c)
}

var bukanHuruf = regexp.MustCompile(`[^A-Z0-9]+`)

// kodeTokoUnik: kode singkat dari nama ("Unit 2" → UNIT2), ditambah angka kalau sudah dipakai.
func kodeTokoUnik(ctx context.Context, tx *sql.Tx, nama string) (string, error) {
	dasar := bukanHuruf.ReplaceAllString(strings.ToUpper(nama), "")
	if dasar == "" {
		dasar = "CABANG"
	}
	if len(dasar) > 16 {
		dasar = dasar[:16]
	}
	kode := dasar
	for i := 2; ; i++ {
		var n int
		if err := tx.QueryRowContext(ctx, `SELECT COUNT(*) FROM stores WHERE kode = ?`, kode).Scan(&n); err != nil {
			return "", err
		}
		if n == 0 {
			return kode, nil
		}
		kode = fmt.Sprintf("%s%d", dasar, i)
	}
}

func teks(s *string) any {
	if s == nil || strings.TrimSpace(*s) == "" {
		return nil
	}
	return strings.TrimSpace(*s)
}

func duplikat(err error) bool {
	var me *mysql.MySQLError
	return errors.As(err, &me) && me.Number == 1062
}
