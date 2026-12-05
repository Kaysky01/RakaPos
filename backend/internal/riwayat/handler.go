package riwayat

import (
	"database/sql"
	"strings"
	"time"

	"github.com/gin-gonic/gin"

	"github.com/rakapos/backend/internal/api"
)

type Handler struct{ db *sql.DB }

func NewHandler(db *sql.DB) *Handler { return &Handler{db: db} }

func (h *Handler) Register(r gin.IRouter) {
	r.GET("/riwayat", h.daftar)
}

type baris struct {
	ID        int64   `json:"id"`
	Grup      string  `json:"grup"`
	Waktu     string  `json:"waktu"`
	Toko      string  `json:"toko"`
	Jenis     string  `json:"jenis"`
	Judul     string  `json:"judul"`
	Aksi      string  `json:"aksi"`
	Kolom     string  `json:"kolom"`
	Label     string  `json:"label"`
	Lama      *string `json:"lama"`
	Baru      *string `json:"baru"`
	User      string  `json:"user"`
	Perangkat string  `json:"perangkat"`
	Sumber    string  `json:"sumber"`
}

// daftar: riwayat perubahan, terbaru dulu (maks 500 baris).
// ?dari=&sampai= (YYYY-MM-DD), ?q= (judul/user/nilai), ?jenis=, ?semua=1 (pemilik: semua toko).
func (h *Handler) daftar(c *gin.Context) {
	hari := time.Now().Format("2006-01-02")
	dari, err1 := time.ParseInLocation("2006-01-02", c.DefaultQuery("dari", hari), time.Local)
	sampai, err2 := time.ParseInLocation("2006-01-02", c.DefaultQuery("sampai", hari), time.Local)
	if err1 != nil || err2 != nil {
		api.Error(c, api.BadRequest("Format tanggal harus YYYY-MM-DD"))
		return
	}
	where := ` WHERE r.created_at >= ? AND r.created_at < ?`
	args := []any{dari, sampai.AddDate(0, 0, 1)}
	if !(api.Pemilik(c) && c.Query("semua") == "1") {
		where += ` AND r.store_id = ?`
		args = append(args, api.StoreID(c))
	}
	if j := c.Query("jenis"); j != "" {
		where += ` AND r.jenis = ?`
		args = append(args, j)
	}
	if q := strings.TrimSpace(c.Query("q")); q != "" {
		like := "%" + q + "%"
		where += ` AND (r.judul LIKE ? OR r.user_nama LIKE ? OR r.perangkat LIKE ? OR r.nilai_lama LIKE ? OR r.nilai_baru LIKE ?)`
		args = append(args, like, like, like, like, like)
	}
	rows, err := h.db.QueryContext(c, `
		SELECT r.id, r.grup, r.created_at, COALESCE(s.nama, ''), r.jenis, r.judul, r.aksi, r.kolom, r.label_kolom,
		       r.nilai_lama, r.nilai_baru, r.user_nama, r.perangkat, r.sumber
		FROM riwayat_ubah r LEFT JOIN stores s ON s.id = r.store_id`+where+`
		ORDER BY r.created_at DESC, r.id DESC LIMIT 500`, args...)
	if err != nil {
		api.Error(c, err)
		return
	}
	defer rows.Close()
	out := []baris{}
	for rows.Next() {
		var b baris
		var w time.Time
		var lama, baru sql.NullString
		if err := rows.Scan(&b.ID, &b.Grup, &w, &b.Toko, &b.Jenis, &b.Judul, &b.Aksi, &b.Kolom, &b.Label,
			&lama, &baru, &b.User, &b.Perangkat, &b.Sumber); err != nil {
			api.Error(c, err)
			return
		}
		b.Waktu = w.Format("2006-01-02 15:04:05")
		if lama.Valid {
			b.Lama = &lama.String
		}
		if baru.Valid {
			b.Baru = &baru.String
		}
		out = append(out, b)
	}
	if err := rows.Err(); err != nil {
		api.Error(c, err)
		return
	}
	// Pilihan filter jenis data.
	jenis := []string{}
	jr, err := h.db.QueryContext(c, `SELECT DISTINCT jenis FROM riwayat_ubah ORDER BY jenis`)
	if err == nil {
		defer jr.Close()
		for jr.Next() {
			var j string
			if jr.Scan(&j) == nil {
				jenis = append(jenis, j)
			}
		}
	}
	api.OK(c, gin.H{"rows": out, "jenis": jenis})
}
