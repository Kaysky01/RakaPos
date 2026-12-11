package penjualan

import (
	"encoding/json"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/rakapos/backend/internal/api"
	"github.com/rakapos/backend/internal/poin"
)

// ---- Setting sistem point karyawan (PDF hal. 62–63) ----

func (h *Handler) getPoinSistem(c *gin.Context) {
	storeID := api.StoreID(c)
	aturan, err := poin.Muat(c, h.db, storeID)
	if err != nil {
		api.Error(c, err)
		return
	}
	setelan, mulai := aturan.Terkini()
	var mulaiStr any
	if mulai != nil {
		mulaiStr = mulai.Format("2006-01-02")
	}
	rows, err := h.db.QueryContext(c, `SELECT id, nama, setelan FROM poin_perhitungan WHERE store_id = ? ORDER BY nama`, storeID)
	if err != nil {
		api.Error(c, err)
		return
	}
	defer rows.Close()
	daftar := []gin.H{}
	for rows.Next() {
		var id, nama string
		var raw []byte
		if err := rows.Scan(&id, &nama, &raw); err != nil {
			api.Error(c, err)
			return
		}
		daftar = append(daftar, gin.H{"id": id, "nama": nama, "setelan": json.RawMessage(raw)})
	}
	if err := rows.Err(); err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{
		"aktif": aturan.Aktif, "tampil_karyawan": aturan.TampilKaryawan, "tampil_toko": aturan.TampilToko,
		"setelan": setelan, "mulai": mulaiStr, "keterangan": setelan.Keterangan(), "perhitungan": daftar,
	})
}

type bodyPoinSistem struct {
	Aktif          bool          `json:"aktif"`
	TampilKaryawan bool          `json:"tampil_karyawan"`
	TampilToko     bool          `json:"tampil_toko"`
	Setelan        *poin.Setelan `json:"setelan"`
	Mulai          string        `json:"mulai"` // YYYY-MM-DD; wajib kalau setelan diisi
}

// putPoinSistem: simpan Aktifkan/Matikan & tampilan, dan (kalau setelan diisi) rumus yang berlaku mulai tanggal.
// Rumus untuk tanggal yang sama ditimpa; rumus tanggal lain tetap dipakai untuk nota di periodenya.
func (h *Handler) putPoinSistem(c *gin.Context) {
	var b bodyPoinSistem
	if !api.Bind(c, &b) {
		return
	}
	storeID := api.StoreID(c)
	var setelan []byte
	var mulai time.Time
	if b.Setelan != nil {
		if err := b.Setelan.Cek(); err != nil {
			api.Error(c, api.BadRequest(err.Error()))
			return
		}
		var err error
		if mulai, err = time.ParseInLocation("2006-01-02", strings.TrimSpace(b.Mulai), time.Local); err != nil {
			api.Error(c, api.BadRequest("Isi tanggal mulai berlaku"))
			return
		}
		if setelan, err = json.Marshal(b.Setelan); err != nil {
			api.Error(c, err)
			return
		}
	}
	tx, err := h.db.BeginTx(c, nil)
	if err != nil {
		api.Error(c, err)
		return
	}
	defer tx.Rollback()
	if _, err := tx.ExecContext(c, `UPDATE stores SET poin_aktif = ?, poin_tampil_karyawan = ?, poin_tampil_toko = ? WHERE id = ?`,
		b.Aktif, b.TampilKaryawan, b.TampilToko, storeID); err != nil {
		api.Error(c, err)
		return
	}
	if setelan != nil {
		if _, err := tx.ExecContext(c, `INSERT INTO poin_aturan (id, store_id, mulai, setelan, user_id) VALUES (?, ?, ?, ?, ?)
			ON DUPLICATE KEY UPDATE setelan = VALUES(setelan), user_id = VALUES(user_id), created_at = CURRENT_TIMESTAMP`,
			uuid.NewString(), storeID, mulai.Format("2006-01-02"), setelan, api.UserID(c)); err != nil {
			api.Error(c, err)
			return
		}
	}
	if err := tx.Commit(); err != nil {
		api.Error(c, err)
		return
	}
	h.getPoinSistem(c)
}

// simpanPerhitungan ("Simpan Perhitungan"): simpan rumus dengan nama (Perhitungan A / B / C); nama sama ditimpa.
func (h *Handler) simpanPerhitungan(c *gin.Context) {
	var b struct {
		Nama    string       `json:"nama"`
		Setelan poin.Setelan `json:"setelan"`
	}
	if !api.Bind(c, &b) {
		return
	}
	nama := strings.TrimSpace(b.Nama)
	if nama == "" || len([]rune(nama)) > 60 {
		api.Error(c, api.BadRequest("Nama perhitungan wajib diisi (maks. 60 huruf)"))
		return
	}
	if err := b.Setelan.Cek(); err != nil {
		api.Error(c, api.BadRequest(err.Error()))
		return
	}
	raw, err := json.Marshal(b.Setelan)
	if err != nil {
		api.Error(c, err)
		return
	}
	if _, err := h.db.ExecContext(c, `INSERT INTO poin_perhitungan (id, store_id, nama, setelan) VALUES (?, ?, ?, ?)
		ON DUPLICATE KEY UPDATE setelan = VALUES(setelan)`, uuid.NewString(), api.StoreID(c), nama, raw); err != nil {
		api.Error(c, err)
		return
	}
	h.getPoinSistem(c)
}

func (h *Handler) hapusPerhitungan(c *gin.Context) {
	res, err := h.db.ExecContext(c, `DELETE FROM poin_perhitungan WHERE id = ? AND store_id = ?`, c.Param("id"), api.StoreID(c))
	if err != nil {
		api.Error(c, err)
		return
	}
	if n, _ := res.RowsAffected(); n == 0 {
		api.Error(c, api.NotFound("Perhitungan tidak ditemukan"))
		return
	}
	h.getPoinSistem(c)
}
