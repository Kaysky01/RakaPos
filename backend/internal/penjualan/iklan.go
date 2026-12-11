package penjualan

import (
	"encoding/base64"
	"strings"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"

	"github.com/rakapos/backend/internal/api"
	"github.com/rakapos/backend/internal/gambar"
)

// maksIklan: batas ukuran file asli satu gambar iklan (setelah decode base64). Yang disimpan hasil kompresi WebP.
const maksIklan = 10 << 20

// maksVideo: batas ukuran video iklan (disimpan apa adanya). Body upload base64 ±40 MB, lihat BatasBody di main.go.
const maksVideo = 30 << 20

// maksJumlahIklan membatasi isi rotasi per posisi supaya Layar Pelanggan tetap ringan.
const maksJumlahIklan = 20

var tipeGambar = map[string]bool{"image/png": true, "image/jpeg": true, "image/webp": true, "image/bmp": true}

// Video hanya untuk bagian tengah layar pelanggan; MP4 (H.264) diputar Windows Media Foundation tanpa codec tambahan.
var tipeVideo = map[string]bool{"video/mp4": true}

// posisiIklan (PDF hal. 73): atas / tengah / bawah layar pelanggan, atau banner di layar penjualan.
var posisiIklan = map[string]bool{"atas": true, "tengah": true, "bawah": true, "penjualan": true}

// listIklan: daftar id tanpa isi gambar; Layar Pelanggan mengambil gambar yang belum dimilikinya.
// ?posisi= membatasi ke satu posisi; tanpa parameter semua posisi.
func (h *Handler) listIklan(c *gin.Context) {
	query := `SELECT id, posisi, tipe, urutan, LENGTH(gambar) FROM iklan WHERE store_id = ?`
	args := []any{api.StoreID(c)}
	if p := c.Query("posisi"); p != "" {
		query += ` AND posisi = ?`
		args = append(args, p)
	}
	rows, err := h.db.QueryContext(c, query+` ORDER BY posisi, urutan, created_at`, args...)
	if err != nil {
		api.Error(c, err)
		return
	}
	defer rows.Close()
	out := []gin.H{}
	for rows.Next() {
		var id, posisi, tipe string
		var urutan, ukuran int
		if err := rows.Scan(&id, &posisi, &tipe, &urutan, &ukuran); err != nil {
			api.Error(c, err)
			return
		}
		out = append(out, gin.H{"id": id, "posisi": posisi, "tipe": tipe, "video": strings.HasPrefix(tipe, "video/"),
			"urutan": urutan, "ukuran": ukuran})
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
		Posisi string `json:"posisi"`
		Tipe   string `json:"tipe"`
		Base64 string `json:"base64"`
	}
	if !api.Bind(c, &b) {
		return
	}
	if b.Posisi == "" {
		b.Posisi = "tengah" // aplikasi versi lama
	}
	if !posisiIklan[b.Posisi] {
		api.Error(c, api.BadRequest("Posisi gambar harus atas, tengah, bawah, atau penjualan"))
		return
	}
	video := tipeVideo[b.Tipe]
	switch {
	case video && b.Posisi != "tengah":
		api.Error(c, api.BadRequest("Video hanya bisa dipasang di bagian tengah layar pelanggan"))
		return
	case !video && !tipeGambar[b.Tipe]:
		api.Error(c, api.BadRequest("File harus gambar PNG, JPG, WEBP, BMP, atau video MP4"))
		return
	}
	data, err := base64.StdEncoding.DecodeString(b.Base64)
	if err != nil || len(data) == 0 {
		api.Error(c, api.BadRequest("Data file tidak valid"))
		return
	}
	tipe := b.Tipe
	if video {
		if len(data) > maksVideo {
			api.Error(c, api.BadRequest("Ukuran video maksimal 30 MB"))
			return
		}
		// Cek tanda file MP4 ("ftyp" di byte 4–8), bukan sekadar percaya tipe dari client.
		if len(data) < 12 || string(data[4:8]) != "ftyp" {
			api.Error(c, api.BadRequest("File bukan video MP4"))
			return
		}
	} else {
		if len(data) > maksIklan {
			api.Error(c, api.BadRequest("Ukuran gambar maksimal 10 MB"))
			return
		}
		// Isi file didekode (bukan percaya tipe dari client), diperkecil ke Full HD, dikompres ke WebP.
		data, tipe, err = gambar.KompresWebP(data, gambar.OpsiIklan)
		if err != nil {
			api.Error(c, api.BadRequest("Gambar tidak bisa dibaca: "+err.Error()))
			return
		}
	}
	var jumlah, urutan int
	if err := h.db.QueryRowContext(c, `SELECT COUNT(*), COALESCE(MAX(urutan), 0) + 1 FROM iklan WHERE store_id = ? AND posisi = ?`,
		api.StoreID(c), b.Posisi).Scan(&jumlah, &urutan); err != nil {
		api.Error(c, err)
		return
	}
	if jumlah >= maksJumlahIklan {
		api.Error(c, api.BadRequest("Maksimal 20 gambar per bagian"))
		return
	}
	id := uuid.NewString()
	if _, err := h.db.ExecContext(c, `INSERT INTO iklan (id, store_id, posisi, gambar, tipe, urutan) VALUES (?, ?, ?, ?, ?, ?)`,
		id, api.StoreID(c), b.Posisi, data, tipe, urutan); err != nil {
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
