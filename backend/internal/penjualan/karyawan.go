package penjualan

import (
	"time"

	"github.com/gin-gonic/gin"
	"github.com/rakapos/backend/internal/api"
	"github.com/rakapos/backend/internal/poin"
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
	// Daftar Karyawan (PDF hal. 57): pekerjaan (kosong = peran akun), tanggal masuk, punya akun login atau tidak.
	Pekerjaan    *string `json:"pekerjaan"`
	TanggalMasuk *string `json:"tanggal_masuk"`
	PunyaAkun    bool    `json:"punya_akun"`
	NilaiPoin    int64   `json:"nilai_poin"`
}

// poinKaryawan: total penjualan tiap akun (pembuat nota) dalam rentang tanggal dan point-nya menurut
// Setting sistem point (internal/poin). Nota menunggu/batal/terhapus tidak dihitung.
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
	aturan, err := poin.Muat(c, h.db, storeID)
	if err != nil {
		api.Error(c, err)
		return
	}
	hasil, err := aturan.PerKaryawan(c, h.db, storeID, dDari, dSampai.AddDate(0, 0, 1), "")
	if err != nil {
		api.Error(c, err)
		return
	}

	rows, err := h.db.QueryContext(c, `
		SELECT u.id, u.nama, COALESCE(u.username, ''), u.role, u.is_active, COUNT(pj.id), COALESCE(SUM(pj.total), 0),
		       u.gaji_bulanan, u.uang_harian, u.pekerjaan, DATE_FORMAT(u.tanggal_masuk, '%Y-%m-%d'),
		       u.username IS NOT NULL, u.nilai_poin
		FROM users u
		LEFT JOIN penjualan pj ON pj.kasir_id = u.id AND pj.store_id = u.store_id AND pj.deleted_at IS NULL
		     AND pj.status IN ('lunas', 'bon') AND pj.created_at >= ? AND pj.created_at < ?
		WHERE u.store_id = ? AND u.deleted_at IS NULL
		GROUP BY u.id, u.nama, u.username, u.role, u.is_active, u.gaji_bulanan, u.uang_harian, u.pekerjaan,
		         u.tanggal_masuk, u.nilai_poin
		ORDER BY u.tanggal_masuk IS NULL, u.tanggal_masuk, u.nama`, dDari, dSampai.AddDate(0, 0, 1), storeID)
	if err != nil {
		api.Error(c, err)
		return
	}
	defer rows.Close()
	list := []barisPoin{}
	var totalSemua, poinSemua int64
	for rows.Next() {
		var k barisPoin
		if err := rows.Scan(&k.ID, &k.Nama, &k.Username, &k.Role, &k.Aktif, &k.JumlahNota, &k.Total, &k.Gaji, &k.UangHarian,
			&k.Pekerjaan, &k.TanggalMasuk, &k.PunyaAkun, &k.NilaiPoin); err != nil {
			api.Error(c, err)
			return
		}
		k.Poin = hasil[k.ID].Total()
		totalSemua += k.Total
		poinSemua += k.Poin
		list = append(list, k)
	}
	if err := rows.Err(); err != nil {
		api.Error(c, err)
		return
	}
	setelan, _ := aturan.Terkini()
	api.OK(c, gin.H{
		"poin_per_nominal": setelan.Nominal,
		"poin_aktif":       aturan.Aktif,
		"keterangan":       setelan.Keterangan(),
		"dari":             dari,
		"sampai":           sampai,
		"karyawan":         list,
		"ringkasan":        gin.H{"total": totalSemua, "poin": poinSemua},
	})
}

// putPoinSetting: endpoint lama (aplikasi versi sebelumnya) — hanya mengubah nominal rumus lama.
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

// poinSaya: point akun yang login dan point seluruh toko bulan berjalan (bar atas aplikasi Penjualan:
// "Point Saya" & "Point Total"). Di layar penjualan hanya point barang yang dihitung, jasa tidak (PDF hal. 62).
func (h *Handler) poinSaya(c *gin.Context) {
	storeID := api.StoreID(c)
	now := time.Now()
	awal := time.Date(now.Year(), now.Month(), 1, 0, 0, 0, 0, time.Local)
	aturan, err := poin.Muat(c, h.db, storeID)
	if err != nil {
		api.Error(c, err)
		return
	}
	hasil, err := aturan.PerKaryawan(c, h.db, storeID, awal, awal.AddDate(0, 1, 0), "")
	if err != nil {
		api.Error(c, err)
		return
	}
	var toko int64
	for _, x := range hasil {
		toko += int64(x.Barang)
	}
	var jumlah int
	var total int64
	if err := h.db.QueryRowContext(c, `SELECT COUNT(*), COALESCE(SUM(total), 0) FROM penjualan
		WHERE store_id = ? AND kasir_id = ? AND deleted_at IS NULL AND status IN ('lunas', 'bon')
		  AND created_at >= ? AND created_at < ?`, storeID, api.UserID(c), awal, awal.AddDate(0, 1, 0)).Scan(&jumlah, &total); err != nil {
		api.Error(c, err)
		return
	}
	setelan, _ := aturan.Terkini()
	api.OK(c, gin.H{
		"aktif":            aturan.Aktif,
		"tampil_karyawan":  aturan.Aktif && aturan.TampilKaryawan,
		"tampil_toko":      aturan.Aktif && aturan.TampilToko,
		"poin":             int64(hasil[api.UserID(c)].Barang),
		"poin_toko":        toko,
		"total":            total,
		"jumlah_nota":      jumlah,
		"poin_per_nominal": setelan.Nominal,
		"keterangan":       setelan.Keterangan(),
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
