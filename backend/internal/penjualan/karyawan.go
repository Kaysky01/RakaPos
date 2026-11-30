package penjualan

import (
	"time"

	"github.com/gin-gonic/gin"
	"github.com/rakapos/backend/internal/api"
)

// minPoinPerNominal mencegah nominal terlalu kecil (poin jadi tidak bermakna / pembagian nol).
const minPoinPerNominal = 1000

type barisPoin struct {
	ID         string `json:"id"`
	Nama       string `json:"nama"`
	Username   string `json:"username"`
	Role       string `json:"role"`
	Aktif      bool   `json:"aktif"`
	JumlahNota int    `json:"jumlah_nota"`
	Total      int64  `json:"total"`
	Poin       int64  `json:"poin"`
	Gaji       int64  `json:"gaji_bulanan"`
	UangHarian int64  `json:"uang_harian"`
}

// poinKaryawan: total penjualan tiap akun (pembuat nota) dalam rentang tanggal, dan poinnya
// = floor(total / poin_per_nominal). Nota menunggu/batal/terhapus tidak dihitung.
func (h *Handler) poinKaryawan(c *gin.Context) {
	storeID := api.StoreID(c)
	hari := time.Now()
	awalBulan := time.Date(hari.Year(), hari.Month(), 1, 0, 0, 0, 0, time.Local).Format("2006-01-02")
	dari, sampai := c.DefaultQuery("dari", awalBulan), c.DefaultQuery("sampai", hari.Format("2006-01-02"))
	dDari, err1 := time.ParseInLocation("2006-01-02", dari, time.Local)
	dSampai, err2 := time.ParseInLocation("2006-01-02", sampai, time.Local)
	if err1 != nil || err2 != nil {
		api.Error(c, api.BadRequest("Format tanggal harus YYYY-MM-DD"))
		return
	}

	var nominal int64
	if err := h.db.QueryRowContext(c, `SELECT poin_per_nominal FROM stores WHERE id = ?`, storeID).Scan(&nominal); err != nil {
		api.Error(c, err)
		return
	}
	if nominal < 1 {
		nominal = minPoinPerNominal
	}

	rows, err := h.db.QueryContext(c, `
		SELECT u.id, u.nama, u.username, u.role, u.is_active, COUNT(pj.id), COALESCE(SUM(pj.total), 0),
		       u.gaji_bulanan, u.uang_harian
		FROM users u
		LEFT JOIN penjualan pj ON pj.kasir_id = u.id AND pj.store_id = u.store_id AND pj.deleted_at IS NULL
		     AND pj.status IN ('lunas', 'bon') AND pj.created_at >= ? AND pj.created_at < ?
		WHERE u.store_id = ? AND u.deleted_at IS NULL
		GROUP BY u.id, u.nama, u.username, u.role, u.is_active, u.gaji_bulanan, u.uang_harian
		ORDER BY COALESCE(SUM(pj.total), 0) DESC, u.nama`, dDari, dSampai.AddDate(0, 0, 1), storeID)
	if err != nil {
		api.Error(c, err)
		return
	}
	defer rows.Close()
	list := []barisPoin{}
	var totalSemua, poinSemua int64
	for rows.Next() {
		var k barisPoin
		if err := rows.Scan(&k.ID, &k.Nama, &k.Username, &k.Role, &k.Aktif, &k.JumlahNota, &k.Total, &k.Gaji, &k.UangHarian); err != nil {
			api.Error(c, err)
			return
		}
		k.Poin = k.Total / nominal
		totalSemua += k.Total
		poinSemua += k.Poin
		list = append(list, k)
	}
	if err := rows.Err(); err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{
		"poin_per_nominal": nominal,
		"dari":             dari,
		"sampai":           sampai,
		"karyawan":         list,
		"ringkasan":        gin.H{"total": totalSemua, "poin": poinSemua},
	})
}

func (h *Handler) putPoinSetting(c *gin.Context) {
	var b struct {
		PoinPerNominal int64 `json:"poin_per_nominal"`
	}
	if !api.Bind(c, &b) {
		return
	}
	if b.PoinPerNominal < minPoinPerNominal {
		api.Error(c, api.BadRequest("Nominal per poin minimal Rp 1.000"))
		return
	}
	if _, err := h.db.ExecContext(c, `UPDATE stores SET poin_per_nominal = ? WHERE id = ?`,
		b.PoinPerNominal, api.StoreID(c)); err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{"poin_per_nominal": b.PoinPerNominal})
}

// poinSaya: poin akun yang sedang login untuk bulan berjalan (ditampilkan di pojok aplikasi Penjualan).
func (h *Handler) poinSaya(c *gin.Context) {
	storeID := api.StoreID(c)
	now := time.Now()
	awal := time.Date(now.Year(), now.Month(), 1, 0, 0, 0, 0, time.Local)
	var nominal, total int64
	var jumlah int
	if err := h.db.QueryRowContext(c, `
		SELECT s.poin_per_nominal, COUNT(pj.id), COALESCE(SUM(pj.total), 0)
		FROM stores s
		LEFT JOIN penjualan pj ON pj.store_id = s.id AND pj.kasir_id = ? AND pj.deleted_at IS NULL
		     AND pj.status IN ('lunas', 'bon') AND pj.created_at >= ? AND pj.created_at < ?
		WHERE s.id = ?
		GROUP BY s.poin_per_nominal`, api.UserID(c), awal, awal.AddDate(0, 1, 0), storeID).Scan(&nominal, &jumlah, &total); err != nil {
		api.Error(c, err)
		return
	}
	if nominal < 1 {
		nominal = minPoinPerNominal
	}
	api.OK(c, gin.H{
		"poin":             total / nominal,
		"total":            total,
		"jumlah_nota":      jumlah,
		"poin_per_nominal": nominal,
		"kurang":           nominal - total%nominal, // penjualan lagi sampai poin berikutnya
		"bulan":            awal.Format("2006-01"),
	})
}

// putGaji: gaji bulanan (dasar sisa gaji untuk bon/ambil gaji) dan uang harian bawaan di Pembukuan.
func (h *Handler) putGaji(c *gin.Context) {
	var b struct {
		GajiBulanan int64 `json:"gaji_bulanan"`
		UangHarian  int64 `json:"uang_harian"`
	}
	if !api.Bind(c, &b) {
		return
	}
	if b.GajiBulanan < 0 || b.UangHarian < 0 {
		api.Error(c, api.BadRequest("Nominal tidak boleh minus"))
		return
	}
	res, err := h.db.ExecContext(c, `UPDATE users SET gaji_bulanan = ?, uang_harian = ? WHERE id = ? AND store_id = ? AND deleted_at IS NULL`,
		b.GajiBulanan, b.UangHarian, c.Param("id"), api.StoreID(c))
	if err != nil {
		api.Error(c, err)
		return
	}
	if n, _ := res.RowsAffected(); n == 0 {
		var ada int
		if err := h.db.QueryRowContext(c, `SELECT COUNT(*) FROM users WHERE id = ? AND store_id = ? AND deleted_at IS NULL`,
			c.Param("id"), api.StoreID(c)).Scan(&ada); err != nil || ada == 0 {
			api.Error(c, api.NotFound("Karyawan tidak ditemukan"))
			return
		}
	}
	api.OK(c, gin.H{"gaji_bulanan": b.GajiBulanan, "uang_harian": b.UangHarian})
}
