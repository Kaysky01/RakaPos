package penjualan

import (
	"encoding/base64"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"

	"github.com/rakapos/backend/internal/api"
)

// maksIklan: batas ukuran satu gambar iklan (setelah decode base64).
const maksIklan = 4 << 20

// maksJumlahIklan membatasi isi rotasi supaya Layar Pelanggan tetap ringan.
const maksJumlahIklan = 20

var tipeGambar = map[string]bool{"image/png": true, "image/jpeg": true, "image/webp": true, "image/bmp": true}

// listIklan: daftar id tanpa isi gambar; Layar Pelanggan mengambil gambar yang belum dimilikinya.
func (h *Handler) listIklan(c *gin.Context) {
	rows, err := h.db.QueryContext(c, `SELECT id, urutan, LENGTH(gambar) FROM iklan WHERE store_id = ? ORDER BY urutan, created_at`,
		api.StoreID(c))
	if err != nil {
		api.Error(c, err)
		return
	}
	defer rows.Close()
	out := []gin.H{}
	for rows.Next() {
		var id string
		var urutan, ukuran int
		if err := rows.Scan(&id, &urutan, &ukuran); err != nil {
			api.Error(c, err)
			return
		}
		out = append(out, gin.H{"id": id, "urutan": urutan, "ukuran": ukuran})
	}
	if err := rows.Err(); err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, out)
}

func (h *Handler) getIklan(c *gin.Context) {
	var gambar []byte
	var tipe string
	if err := h.db.QueryRowContext(c, `SELECT gambar, tipe FROM iklan WHERE id = ? AND store_id = ?`,
		c.Param("id"), api.StoreID(c)).Scan(&gambar, &tipe); err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{"id": c.Param("id"), "tipe": tipe, "base64": base64.StdEncoding.EncodeToString(gambar)})
}

func (h *Handler) tambahIklan(c *gin.Context) {
	var b struct {
		Tipe   string `json:"tipe"`
		Base64 string `json:"base64"`
	}
	if !api.Bind(c, &b) {
		return
	}
	if !tipeGambar[b.Tipe] {
		api.Error(c, api.BadRequest("Iklan harus berupa gambar PNG, JPG, WEBP, atau BMP"))
		return
	}
	data, err := base64.StdEncoding.DecodeString(b.Base64)
	if err != nil || len(data) == 0 {
		api.Error(c, api.BadRequest("Data gambar tidak valid"))
		return
	}
	if len(data) > maksIklan {
		api.Error(c, api.BadRequest("Ukuran gambar iklan maksimal 4 MB"))
		return
	}
	var jumlah, urutan int
	if err := h.db.QueryRowContext(c, `SELECT COUNT(*), COALESCE(MAX(urutan), 0) + 1 FROM iklan WHERE store_id = ?`,
		api.StoreID(c)).Scan(&jumlah, &urutan); err != nil {
		api.Error(c, err)
		return
	}
	if jumlah >= maksJumlahIklan {
		api.Error(c, api.BadRequest("Maksimal 20 gambar iklan"))
		return
	}
	id := uuid.NewString()
	if _, err := h.db.ExecContext(c, `INSERT INTO iklan (id, store_id, gambar, tipe, urutan) VALUES (?, ?, ?, ?, ?)`,
		id, api.StoreID(c), data, b.Tipe, urutan); err != nil {
		api.Error(c, err)
		return
	}
	h.listIklan(c)
}

func (h *Handler) hapusIklan(c *gin.Context) {
	if _, err := h.db.ExecContext(c, `DELETE FROM iklan WHERE id = ? AND store_id = ?`, c.Param("id"), api.StoreID(c)); err != nil {
		api.Error(c, err)
		return
	}
	h.listIklan(c)
}
