package auth

import (
	"database/sql"
	"net/http"

	"github.com/gin-gonic/gin"

	"github.com/rakapos/backend/internal/api"
)

// RegisterAkses: atur toko & panel tiap akun (panel Kelola Akun; pemilik bebas semua toko).
func (h *Handler) RegisterAkses(r gin.IRoutes) {
	r.GET("/akun/:id/akses", h.lihatAkses)
	r.PUT("/akun/:id/akses", h.simpanAkses)
}

// BolehBeriPanel: selain pemilik hanya boleh memberi panel yang ia punya sendiri di toko aktif
// (mencegah admin toko menaikkan akses akun lain melebihi dirinya).
func BolehBeriPanel(c *gin.Context, panel []string) bool {
	if api.Pemilik(c) {
		return true
	}
	punya := api.PanelAktif(c)
	for _, p := range panel {
		if !punya[p] {
			return false
		}
	}
	return true
}

// akunDalamLingkup memastikan akun target boleh dikelola dan mengembalikan status pemiliknya.
func (h *Handler) akunDalamLingkup(c *gin.Context, id string) (pemilik bool, err error) {
	cond, args := lingkupAkun(c, true)
	err = h.db.QueryRowContext(c, `SELECT pemilik FROM users WHERE id = ? AND deleted_at IS NULL AND `+cond,
		append([]any{id}, args...)...).Scan(&pemilik)
	if err == sql.ErrNoRows {
		err = api.NotFound("Akun tidak ditemukan")
	}
	return
}

// lihatAkses: toko & panel akun. Pemilik melihat semua toko; admin toko hanya toko aktif.
func (h *Handler) lihatAkses(c *gin.Context) {
	id := c.Param("id")
	pemilik, err := h.akunDalamLingkup(c, id)
	if err != nil {
		api.Error(c, err)
		return
	}
	list, err := DaftarTokoAkses(c, h.db, id, pemilik)
	if err != nil {
		api.Error(c, err)
		return
	}
	if !api.Pemilik(c) {
		saring := []TokoAkses{}
		for _, t := range list {
			if t.ID == api.StoreID(c) {
				saring = append(saring, t)
			}
		}
		list = saring
	}
	api.OK(c, gin.H{"pemilik": pemilik, "akses": list})
}

type aksesBody struct {
	Akses []struct {
		StoreID string   `json:"store_id"`
		Panel   []string `json:"panel"`
	} `json:"akses"`
}

// simpanAkses menulis ulang akses akun. Pemilik: daftar lengkap semua toko (toko yang tidak dikirim dicabut).
// Admin toko: hanya toko aktif, panel yang diberikan harus ia punya sendiri. Panel kosong = akses toko dicabut.
// Berlaku langsung di request berikutnya karena middleware membaca akses tiap request.
func (h *Handler) simpanAkses(c *gin.Context) {
	id := c.Param("id")
	var b aksesBody
	if !api.Bind(c, &b) {
		return
	}
	targetPemilik, err := h.akunDalamLingkup(c, id)
	if err != nil {
		api.Error(c, err)
		return
	}
	switch {
	case targetPemilik:
		api.Fail(c, http.StatusBadRequest, "Akun pemilik selalu punya akses ke semua toko")
		return
	case id == api.UserID(c):
		api.Fail(c, http.StatusBadRequest, "Tidak bisa mengubah akses akun sendiri")
		return
	}
	dilihat := map[string]bool{}
	for _, a := range b.Akses {
		if a.StoreID == "" || dilihat[a.StoreID] {
			api.Fail(c, http.StatusBadRequest, "Daftar toko tidak valid")
			return
		}
		dilihat[a.StoreID] = true
		if !api.Pemilik(c) && a.StoreID != api.StoreID(c) {
			api.Fail(c, http.StatusForbidden, "Hanya pemilik yang bisa memberi akses ke toko lain")
			return
		}
		for _, p := range a.Panel {
			if !PanelValid(p) {
				api.Fail(c, http.StatusBadRequest, "Panel tidak dikenal: "+p)
				return
			}
		}
		if !BolehBeriPanel(c, a.Panel) {
			api.Fail(c, http.StatusForbidden, "Tidak bisa memberi panel yang Anda sendiri tidak punya")
			return
		}
	}

	tx, err := h.db.BeginTx(c, nil)
	if err != nil {
		api.Error(c, err)
		return
	}
	defer tx.Rollback()

	// Pemilik mengirim daftar lengkap: toko lain yang tidak disebut dicabut. Admin toko hanya menyentuh toko aktif.
	if api.Pemilik(c) {
		_, err = tx.ExecContext(c, `DELETE FROM akses_toko WHERE user_id = ?`, id)
	} else {
		_, err = tx.ExecContext(c, `DELETE FROM akses_toko WHERE user_id = ? AND store_id = ?`, id, api.StoreID(c))
	}
	for _, a := range b.Akses {
		panel := UrutPanel(a.Panel)
		if err != nil || len(panel) == 0 {
			continue
		}
		var ada int
		if err = tx.QueryRowContext(c, `SELECT COUNT(*) FROM stores WHERE id = ?`, a.StoreID).Scan(&ada); err == nil && ada == 0 {
			err = api.BadRequest("Toko tidak ditemukan")
		}
		if err == nil {
			_, err = tx.ExecContext(c, `INSERT INTO akses_toko (user_id, store_id, peran) VALUES (?, ?, ?)`,
				id, a.StoreID, PeranDariPanel(panel))
		}
		for _, p := range panel {
			if err == nil {
				_, err = tx.ExecContext(c, `INSERT INTO akses_panel (user_id, store_id, panel) VALUES (?, ?, ?)`, id, a.StoreID, p)
			}
		}
	}
	if err == nil {
		err = tx.Commit()
	}
	if err != nil {
		api.Error(c, err)
		return
	}
	h.lihatAkses(c)
}
