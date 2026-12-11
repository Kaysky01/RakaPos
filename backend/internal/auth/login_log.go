package auth

import (
	"database/sql"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/rakapos/backend/internal/api"
	"github.com/rs/zerolog/log"
)

// ---- History login akun (Pengaturan Umum, PDF hal. 61) ----

func potong(s string, n int) string {
	r := []rune(strings.TrimSpace(s))
	if len(r) > n {
		r = r[:n]
	}
	return string(r)
}

// catatLogin menyimpan satu percobaan login. Gagal menyimpan tidak boleh menggagalkan login.
// tokoID kosong = toko asal akun (atau NULL kalau username tidak dikenal).
func (h *Handler) catatLogin(c *gin.Context, a akunLogin, username, aplikasi, tokoID string, berhasil bool, ket string) {
	if tokoID == "" {
		tokoID = a.tokoAsal
	}
	var userID, nama, toko any
	if a.id != "" {
		userID = a.id
		var n string
		if err := h.db.QueryRowContext(c, `SELECT nama FROM users WHERE id = ?`, a.id).Scan(&n); err == nil {
			nama = n
		}
	}
	if tokoID != "" {
		toko = tokoID
	}
	if _, err := h.db.ExecContext(c, `INSERT INTO login_log (user_id, username, nama, store_id, aplikasi, perangkat, ip, berhasil, keterangan)
		VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)`, userID, potong(username, 100), nama, toko, potong(aplikasi, 20),
		potong(c.GetHeader("X-Perangkat"), 100), potong(c.ClientIP(), 64), berhasil, potong(ket, 150)); err != nil {
		log.Warn().Err(err).Msg("gagal mencatat history login")
	}
}

// historyLogin: login ke toko ini (dan percobaan gagal akun toko ini). Pemilik bisa ?semua=1 untuk semua toko,
// termasuk percobaan dengan username yang tidak dikenal.
func (h *Handler) historyLogin(c *gin.Context) {
	hari := time.Now()
	dari, err1 := time.ParseInLocation("2006-01-02", c.DefaultQuery("dari", hari.AddDate(0, 0, -6).Format("2006-01-02")), time.Local)
	sampai, err2 := time.ParseInLocation("2006-01-02", c.DefaultQuery("sampai", hari.Format("2006-01-02")), time.Local)
	if err1 != nil || err2 != nil {
		api.Error(c, api.BadRequest("Format tanggal harus YYYY-MM-DD"))
		return
	}
	where := []string{"l.created_at >= ?", "l.created_at < ?"}
	args := []any{dari, sampai.AddDate(0, 0, 1)}
	if !(api.Pemilik(c) && c.Query("semua") == "1") {
		where = append(where, "l.store_id = ?")
		args = append(args, api.StoreID(c))
		if !api.Pemilik(c) {
			where = append(where, "(l.user_id IS NULL OR NOT EXISTS (SELECT 1 FROM users p WHERE p.id = l.user_id AND p.pemilik = 1))")
		}
	}
	if q := strings.TrimSpace(c.Query("q")); q != "" {
		where = append(where, "(l.username LIKE ? OR l.nama LIKE ? OR l.perangkat LIKE ?)")
		like := "%" + q + "%"
		args = append(args, like, like, like)
	}
	switch c.Query("status") {
	case "berhasil":
		where = append(where, "l.berhasil = 1")
	case "gagal":
		where = append(where, "l.berhasil = 0")
	}
	rows, err := h.db.QueryContext(c, `SELECT l.id, l.username, l.nama, s.nama, l.aplikasi, l.perangkat, l.ip, l.berhasil,
		       l.keterangan, l.created_at
		FROM login_log l LEFT JOIN stores s ON s.id = l.store_id
		WHERE `+strings.Join(where, " AND ")+` ORDER BY l.created_at DESC, l.id DESC LIMIT 1000`, args...)
	if err != nil {
		api.Error(c, err)
		return
	}
	defer rows.Close()
	out := []gin.H{}
	for rows.Next() {
		var id int64
		var username, aplikasi, perangkat, ip, ket string
		var nama, toko sql.NullString
		var berhasil bool
		var waktu time.Time
		if err := rows.Scan(&id, &username, &nama, &toko, &aplikasi, &perangkat, &ip, &berhasil, &ket, &waktu); err != nil {
			api.Error(c, err)
			return
		}
		out = append(out, gin.H{"id": id, "username": username, "nama": nama.String, "toko": toko.String,
			"aplikasi": namaAplikasiLog(aplikasi), "perangkat": perangkat, "ip": ip, "berhasil": berhasil,
			"keterangan": ket, "waktu": waktu.Format("2006-01-02 15:04:05")})
	}
	if err := rows.Err(); err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, out)
}

func namaAplikasiLog(a string) string {
	switch a {
	case RoleAdmin:
		return "Admin"
	case RoleKasir:
		return "Kasir"
	case RolePenjualan:
		return "Penjualan"
	}
	return a
}
