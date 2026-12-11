package toko

import (
	"crypto/rand"
	"fmt"
	"math/big"

	"github.com/gin-gonic/gin"

	"github.com/rakapos/backend/internal/api"
)

// ubahRegional: Pengaturan Toko (pemilik) "Kelompokkan daftar pelanggan (dikelompokkan/pisah tiap toko)".
// Saat digabung, no member yang kebetulan sama di dua toko se-regional diberi nomor baru (yang lebih baru
// terdaftar), supaya pencarian no member tidak menemukan dua orang.
func (h *Handler) ubahRegional(c *gin.Context) {
	var b struct {
		PelangganGabung *bool `json:"pelanggan_gabung"`
	}
	if !api.Bind(c, &b) {
		return
	}
	if b.PelangganGabung == nil {
		api.Error(c, api.BadRequest("Tidak ada yang diubah"))
		return
	}
	tx, err := h.db.BeginTx(c, nil)
	if err != nil {
		api.Error(c, err)
		return
	}
	defer tx.Rollback()
	res, err := tx.ExecContext(c, `UPDATE kelompok_toko SET pelanggan_gabung = ? WHERE id = ?`, *b.PelangganGabung, c.Param("id"))
	if err != nil {
		api.Error(c, err)
		return
	}
	if n, _ := res.RowsAffected(); n == 0 {
		var ada bool
		if err := tx.QueryRowContext(c, `SELECT EXISTS (SELECT 1 FROM kelompok_toko WHERE id = ?)`, c.Param("id")).Scan(&ada); err != nil || !ada {
			api.Error(c, api.NotFound("Regional tidak ditemukan"))
			return
		}
	}
	nomorBaru := 0
	if *b.PelangganGabung {
		rows, err := tx.QueryContext(c, `
			SELECT cu.id FROM customer cu JOIN stores s ON s.id = cu.store_id
			WHERE s.kelompok_id = ? AND EXISTS (
				SELECT 1 FROM customer lain JOIN stores s2 ON s2.id = lain.store_id
				WHERE s2.kelompok_id = s.kelompok_id AND lain.no_member = cu.no_member AND lain.id <> cu.id
				  AND (lain.created_at < cu.created_at OR (lain.created_at = cu.created_at AND lain.id < cu.id)))`,
			c.Param("id"))
		if err != nil {
			api.Error(c, err)
			return
		}
		var ids []string
		for rows.Next() {
			var id string
			if err := rows.Scan(&id); err != nil {
				rows.Close()
				api.Error(c, err)
				return
			}
			ids = append(ids, id)
		}
		rows.Close()
		for _, id := range ids {
			for coba := 0; ; coba++ {
				n, _ := rand.Int(rand.Reader, big.NewInt(900000))
				member := fmt.Sprintf("%06d", n.Int64()+100000)
				var dipakai bool
				if err := tx.QueryRowContext(c, `SELECT EXISTS (SELECT 1 FROM customer cu JOIN stores s ON s.id = cu.store_id
					WHERE s.kelompok_id = ? AND cu.no_member = ?)`, c.Param("id"), member).Scan(&dipakai); err != nil {
					api.Error(c, err)
					return
				}
				if dipakai && coba < 20 {
					continue
				}
				if _, err := tx.ExecContext(c, `UPDATE customer SET no_member = ? WHERE id = ?`, member, id); err != nil {
					api.Error(c, err)
					return
				}
				nomorBaru++
				break
			}
		}
		// Server lokal tiap toko menarik customer lewat sinkron_at: sentuh semua customer regional supaya
		// customer toko lain ikut tersalin.
		if _, err := tx.ExecContext(c, `UPDATE customer cu JOIN stores s ON s.id = cu.store_id
			SET cu.sinkron_at = CURRENT_TIMESTAMP(3) WHERE s.kelompok_id = ?`, c.Param("id")); err != nil {
			api.Error(c, err)
			return
		}
	}
	if err := tx.Commit(); err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{"pelanggan_gabung": *b.PelangganGabung, "no_member_baru": nomorBaru})
}
