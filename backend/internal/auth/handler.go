package auth

import (
	"database/sql"
	"errors"
	"net/http"
	"strings"
	"sync"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"

	"github.com/rakapos/backend/internal/api"
)

const (
	maksGagal     = 5
	lamaTerkunci  = 2 * time.Minute
	minPassword   = 6
	masaBerlaku   = 24 * time.Hour
	pesanSalahPwd = "Username atau password salah"
)

// hashPalsu: hash bcrypt acak untuk menyamakan waktu respons login saat username tidak ada.
var hashPalsu = func() string {
	h, _ := HashPassword("bukan-password-siapa-pun")
	return h
}()

type Handler struct {
	db *sql.DB

	mu    sync.Mutex
	gagal map[string]*percobaan // per username: menahan tebak password beruntun
}

type percobaan struct {
	jumlah   int
	sampai   time.Time
	terakhir time.Time
}

func NewHandler(db *sql.DB) *Handler {
	return &Handler{db: db, gagal: map[string]*percobaan{}}
}

// RegisterAkun: ganti password sendiri (semua peran) dan kelola akun (admin, dijaga middleware.Izin).
func (h *Handler) RegisterAkun(r gin.IRoutes) {
	r.GET("/auth/me", h.Me)
	r.PUT("/auth/password", h.gantiPassword)
	r.GET("/akun", h.listAkun)
	r.POST("/akun", h.simpanAkun)
	r.PUT("/akun/:id", h.simpanAkun)
	r.DELETE("/akun/:id", h.hapusAkun)
}

type loginRequest struct {
	Username string `json:"username" binding:"required"`
	Password string `json:"password" binding:"required"`
	// Aplikasi yang dipakai login: admin | kasir | penjualan.
	Aplikasi string `json:"aplikasi"`
}

func (h *Handler) terkunci(username string) time.Duration {
	h.mu.Lock()
	defer h.mu.Unlock()
	if p := h.gagal[username]; p != nil && time.Now().Before(p.sampai) {
		return time.Until(p.sampai)
	}
	return 0
}

func (h *Handler) catatGagal(username string) {
	h.mu.Lock()
	defer h.mu.Unlock()
	now := time.Now()
	for k, p := range h.gagal { // bersihkan catatan lama supaya map tidak membesar
		if now.Sub(p.terakhir) > time.Hour {
			delete(h.gagal, k)
		}
	}
	p := h.gagal[username]
	if p == nil {
		p = &percobaan{}
		h.gagal[username] = p
	}
	p.jumlah++
	p.terakhir = now
	if p.jumlah >= maksGagal {
		p.sampai = now.Add(lamaTerkunci)
		p.jumlah = 0
	}
}

func (h *Handler) Login(c *gin.Context) {
	var req loginRequest
	if !api.Bind(c, &req) {
		return
	}
	username := strings.TrimSpace(req.Username)
	kunci := strings.ToLower(username)
	if sisa := h.terkunci(kunci); sisa > 0 {
		api.Fail(c, http.StatusTooManyRequests,
			"Terlalu banyak percobaan salah. Coba lagi dalam "+sisa.Round(time.Second).String())
		return
	}

	var userID, storeID, hash, role string
	err := h.db.QueryRowContext(c, `
		SELECT id, store_id, password, role FROM users
		WHERE username = ? AND is_active = 1 AND deleted_at IS NULL`, username).
		Scan(&userID, &storeID, &hash, &role)
	if errors.Is(err, sql.ErrNoRows) {
		// Tetap jalankan bcrypt supaya username yang tidak ada tidak bisa ditebak dari cepatnya respons.
		_ = VerifyPassword(hashPalsu, req.Password)
	}
	if errors.Is(err, sql.ErrNoRows) || (err == nil && VerifyPassword(hash, req.Password) != nil) {
		h.catatGagal(kunci)
		api.Fail(c, http.StatusUnauthorized, pesanSalahPwd)
		return
	}
	if err != nil {
		api.Error(c, err)
		return
	}
	h.mu.Lock()
	delete(h.gagal, kunci)
	h.mu.Unlock()

	if !PeranValid(req.Aplikasi) {
		api.Fail(c, http.StatusBadRequest, "Aplikasi tidak dikenal, perbarui aplikasi RAKA POS")
		return
	}
	if !BolehBuka(role, req.Aplikasi) {
		api.Fail(c, http.StatusForbidden, "Akun "+role+" tidak boleh membuka aplikasi "+req.Aplikasi)
		return
	}

	expiresAt := time.Now().Add(masaBerlaku)
	token, err := GenerateToken(userID, username, storeID, expiresAt)
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{
		"token":      token,
		"user_id":    userID,
		"username":   username,
		"store_id":   storeID,
		"role":       role,
		"expires_at": expiresAt.Unix(),
	})
}

func (h *Handler) Me(c *gin.Context) {
	var id, username, nama, storeID, role string
	err := h.db.QueryRowContext(c, `
		SELECT id, username, nama, store_id, role FROM users
		WHERE id = ? AND deleted_at IS NULL`, api.UserID(c)).
		Scan(&id, &username, &nama, &storeID, &role)
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{"id": id, "username": username, "nama": nama, "store_id": storeID, "role": role})
}

func (h *Handler) gantiPassword(c *gin.Context) {
	var req struct {
		Lama string `json:"lama" binding:"required"`
		Baru string `json:"baru" binding:"required"`
	}
	if !api.Bind(c, &req) {
		return
	}
	if len(req.Baru) < minPassword {
		api.Fail(c, http.StatusBadRequest, "Password baru minimal 6 karakter")
		return
	}
	var hash string
	if err := h.db.QueryRowContext(c, `SELECT password FROM users WHERE id = ?`, api.UserID(c)).Scan(&hash); err != nil {
		api.Error(c, err)
		return
	}
	if VerifyPassword(hash, req.Lama) != nil {
		api.Fail(c, http.StatusBadRequest, "Password lama salah")
		return
	}
	baru, err := HashPassword(req.Baru)
	if err == nil {
		_, err = h.db.ExecContext(c, `UPDATE users SET password = ?, sesi_mulai = NOW() WHERE id = ?`, baru, api.UserID(c))
	}
	if err != nil {
		api.Error(c, err)
		return
	}
	// Sesi lama di semua perangkat dicabut; perangkat ini langsung dapat token baru.
	token, err := GenerateToken(api.UserID(c), c.GetString("username"), api.StoreID(c), time.Now().Add(masaBerlaku))
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{"ok": true, "token": token})
}

func (h *Handler) listAkun(c *gin.Context) {
	rows, err := h.db.QueryContext(c, `
		SELECT id, nama, username, role, is_active, created_at FROM users
		WHERE store_id = ? AND deleted_at IS NULL
		ORDER BY FIELD(role, 'admin', 'kasir', 'penjualan'), nama`, api.StoreID(c))
	if err != nil {
		api.Error(c, err)
		return
	}
	defer rows.Close()
	out := []gin.H{}
	for rows.Next() {
		var id, nama, username, role string
		var aktif bool
		var dibuat time.Time
		if err := rows.Scan(&id, &nama, &username, &role, &aktif, &dibuat); err != nil {
			api.Error(c, err)
			return
		}
		out = append(out, gin.H{"id": id, "nama": nama, "username": username, "role": role, "aktif": aktif,
			"dibuat": dibuat.Format("2006-01-02"), "saya": id == api.UserID(c)})
	}
	api.OK(c, out)
}

// adaAdminLain memastikan toko tidak kehilangan admin aktif terakhir.
func adaAdminLain(tx *sql.Tx, c *gin.Context, kecuali string) (bool, error) {
	var n int
	err := tx.QueryRowContext(c, `
		SELECT COUNT(*) FROM users
		WHERE store_id = ? AND role = 'admin' AND is_active = 1 AND deleted_at IS NULL AND id <> ?
		FOR UPDATE`, api.StoreID(c), kecuali).Scan(&n)
	return n > 0, err
}

func (h *Handler) simpanAkun(c *gin.Context) {
	var req struct {
		Nama     string  `json:"nama"`
		Username string  `json:"username"`
		Role     string  `json:"role"`
		Aktif    *bool   `json:"aktif"`
		Password *string `json:"password"`
	}
	if !api.Bind(c, &req) {
		return
	}
	req.Nama, req.Username = strings.TrimSpace(req.Nama), strings.TrimSpace(req.Username)
	id := c.Param("id")
	baru := id == ""
	aktif := req.Aktif == nil || *req.Aktif

	switch {
	case req.Nama == "" || req.Username == "":
		api.Fail(c, http.StatusBadRequest, "Nama dan username wajib diisi")
		return
	case strings.ContainsAny(req.Username, " \t#"):
		api.Fail(c, http.StatusBadRequest, "Username tidak boleh berisi spasi atau #")
		return
	case !PeranValid(req.Role):
		api.Fail(c, http.StatusBadRequest, "Peran harus admin, kasir, atau penjualan")
		return
	case baru && (req.Password == nil || len(*req.Password) < minPassword):
		api.Fail(c, http.StatusBadRequest, "Password minimal 6 karakter")
		return
	case !baru && req.Password != nil && *req.Password != "" && len(*req.Password) < minPassword:
		api.Fail(c, http.StatusBadRequest, "Password minimal 6 karakter")
		return
	}
	if !baru && id == api.UserID(c) && (req.Role != RoleAdmin || !aktif) {
		api.Fail(c, http.StatusBadRequest, "Tidak bisa menurunkan peran atau menonaktifkan akun sendiri")
		return
	}

	var hash string
	if req.Password != nil && *req.Password != "" {
		var err error
		if hash, err = HashPassword(*req.Password); err != nil {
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

	if baru {
		id = uuid.NewString()
		_, err = tx.ExecContext(c, `
			INSERT INTO users (id, store_id, nama, username, password, role, is_active) VALUES (?, ?, ?, ?, ?, ?, ?)`,
			id, api.StoreID(c), req.Nama, req.Username, hash, req.Role, aktif)
	} else {
		var roleLama string
		var aktifLama bool
		err = tx.QueryRowContext(c, `
			SELECT role, is_active FROM users WHERE id = ? AND store_id = ? AND deleted_at IS NULL FOR UPDATE`,
			id, api.StoreID(c)).Scan(&roleLama, &aktifLama)
		if err == nil && roleLama == RoleAdmin && aktifLama && (req.Role != RoleAdmin || !aktif) {
			var ada bool
			if ada, err = adaAdminLain(tx, c, id); err == nil && !ada {
				err = api.BadRequest("Harus ada minimal satu admin aktif")
			}
		}
		if err == nil {
			_, err = tx.ExecContext(c, `
				UPDATE users SET sesi_mulai = IF(? <> '' OR role <> ? OR is_active <> ?, NOW(), sesi_mulai),
				nama = ?, username = ?, role = ?, is_active = ?,
				password = IF(? = '', password, ?)
				WHERE id = ? AND store_id = ?`,
				hash, req.Role, aktif, req.Nama, req.Username, req.Role, aktif, hash, hash, id, api.StoreID(c))
		}
	}
	if err == nil {
		err = tx.Commit()
	}
	if err != nil {
		if strings.Contains(err.Error(), "Duplicate") {
			api.Fail(c, http.StatusConflict, "Username sudah dipakai")
			return
		}
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{"id": id})
}

func (h *Handler) hapusAkun(c *gin.Context) {
	id := c.Param("id")
	if id == api.UserID(c) {
		api.Fail(c, http.StatusBadRequest, "Tidak bisa menghapus akun sendiri")
		return
	}
	tx, err := h.db.BeginTx(c, nil)
	if err != nil {
		api.Error(c, err)
		return
	}
	defer tx.Rollback()

	var role string
	err = tx.QueryRowContext(c, `SELECT role FROM users WHERE id = ? AND store_id = ? AND deleted_at IS NULL FOR UPDATE`,
		id, api.StoreID(c)).Scan(&role)
	if err == nil && role == RoleAdmin {
		var ada bool
		if ada, err = adaAdminLain(tx, c, id); err == nil && !ada {
			err = api.BadRequest("Harus ada minimal satu admin aktif")
		}
	}
	if err == nil {
		// Username dibebaskan supaya bisa dipakai akun baru; riwayat transaksi tetap menunjuk id lama.
		_, err = tx.ExecContext(c, `
			UPDATE users SET deleted_at = NOW(), is_active = 0, username = CONCAT(username, '#', LEFT(id, 8))
			WHERE id = ?`, id)
	}
	if err == nil {
		err = tx.Commit()
	}
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{"ok": true})
}
