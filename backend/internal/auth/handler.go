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
	r.GET("/auth/toko", h.daftarToko)
	r.POST("/auth/toko", h.gantiToko)
	r.GET("/auth/panel", h.daftarPanel)
	r.GET("/akun", h.listAkun)
	r.POST("/akun", h.simpanAkun)
	r.PUT("/akun/:id", h.simpanAkun)
	r.DELETE("/akun/:id", h.hapusAkun)
	r.GET("/history-login", h.historyLogin)
}

type loginRequest struct {
	Username string `json:"username" binding:"required"`
	Password string `json:"password" binding:"required"`
	// Aplikasi yang dipakai login: admin | kasir | penjualan.
	Aplikasi string `json:"aplikasi"`
	// Toko yang ingin dibuka (diingat per komputer); kosong = toko asal akun.
	StoreID string `json:"store_id"`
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
		h.catatLogin(c, akunLogin{}, username, req.Aplikasi, "", false, "Terkunci karena terlalu banyak percobaan salah")
		api.Fail(c, http.StatusTooManyRequests,
			"Terlalu banyak percobaan salah. Coba lagi dalam "+sisa.Round(time.Second).String())
		return
	}

	var a akunLogin
	var hash string
	err := h.db.QueryRowContext(c, `
		SELECT id, username, store_id, password, role, pemilik FROM users
		WHERE username = ? AND is_active = 1 AND deleted_at IS NULL`, username).
		Scan(&a.id, &a.username, &a.tokoAsal, &hash, &a.role, &a.pemilik)
	if errors.Is(err, sql.ErrNoRows) {
		// Tetap jalankan bcrypt supaya username yang tidak ada tidak bisa ditebak dari cepatnya respons.
		_ = VerifyPassword(hashPalsu, req.Password)
	}
	if errors.Is(err, sql.ErrNoRows) || (err == nil && VerifyPassword(hash, req.Password) != nil) {
		h.catatGagal(kunci)
		ket := "Password salah"
		if errors.Is(err, sql.ErrNoRows) {
			ket = "Username tidak ada / nonaktif"
			a = akunLogin{}
		}
		h.catatLogin(c, a, username, req.Aplikasi, "", false, ket)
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

	h.terbitkan(c, a, req.Aplikasi, req.StoreID)
	if c.Writer.Status() == http.StatusOK {
		h.catatLogin(c, a, username, req.Aplikasi, c.GetString("login_toko"), true, "")
	} else {
		h.catatLogin(c, a, username, req.Aplikasi, "", false, "Tidak punya akses ke aplikasi / toko ini")
	}
}

// akunLogin: data akun yang dibutuhkan untuk menerbitkan token.
type akunLogin struct {
	id, username, tokoAsal, role string
	pemilik                      bool
}

// terbitkan: token untuk satu toko. storeID kosong = toko asal akun (atau toko pertama yang boleh).
// Respons berisi semua toko yang boleh dibuka di aplikasi ini supaya aplikasi bisa menampilkan pilihan toko.
func (h *Handler) terbitkan(c *gin.Context, a akunLogin, aplikasi, storeID string) {
	if !PeranValid(aplikasi) {
		api.Fail(c, http.StatusBadRequest, "Aplikasi tidak dikenal, perbarui aplikasi RAKA POS")
		return
	}
	semua, err := DaftarTokoAkses(c, h.db, a.id, a.pemilik)
	if err != nil {
		api.Error(c, err)
		return
	}
	boleh := []TokoAkses{}
	for _, t := range semua {
		if BolehAplikasi(aplikasi, t.Panel) {
			boleh = append(boleh, t)
		}
	}
	if len(boleh) == 0 {
		api.Fail(c, http.StatusForbidden, "Akun ini belum diberi akses ke aplikasi "+namaAplikasi(aplikasi))
		return
	}
	pilih := -1
	for i, t := range boleh {
		if t.ID == storeID || (storeID == "" && t.ID == a.tokoAsal) {
			pilih = i
		}
	}
	switch {
	case pilih < 0 && storeID != "":
		api.Fail(c, http.StatusForbidden, "Akun ini tidak punya akses ke toko tersebut di aplikasi "+namaAplikasi(aplikasi))
		return
	case pilih < 0:
		pilih = 0
	}
	t := boleh[pilih]
	c.Set("login_toko", t.ID)

	expiresAt := time.Now().Add(masaBerlaku)
	token, err := GenerateToken(a.id, a.username, t.ID, expiresAt)
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{
		"token":      token,
		"user_id":    a.id,
		"username":   a.username,
		"store_id":   t.ID,
		"toko_nama":  t.Nama,
		"role":       a.role,
		"pemilik":    a.pemilik,
		"panel":      t.Panel,
		"toko":       boleh,
		"expires_at": expiresAt.Unix(),
	})
}

func namaAplikasi(a string) string {
	switch a {
	case RoleKasir:
		return "Kasir"
	case RolePenjualan:
		return "Penjualan"
	}
	return "Menu Admin"
}

// gantiToko: pindah toko tanpa login ulang; akses dicek ulang dan token baru diterbitkan untuk toko itu.
func (h *Handler) gantiToko(c *gin.Context) {
	var req struct {
		StoreID  string `json:"store_id" binding:"required"`
		Aplikasi string `json:"aplikasi" binding:"required"`
	}
	if !api.Bind(c, &req) {
		return
	}
	a, err := h.akunIni(c)
	if err != nil {
		api.Error(c, err)
		return
	}
	h.terbitkan(c, a, req.Aplikasi, req.StoreID)
}

func (h *Handler) akunIni(c *gin.Context) (akunLogin, error) {
	a := akunLogin{id: api.UserID(c)}
	err := h.db.QueryRowContext(c, `
		SELECT username, store_id, role, pemilik FROM users WHERE id = ? AND deleted_at IS NULL`, a.id).
		Scan(&a.username, &a.tokoAsal, &a.role, &a.pemilik)
	return a, err
}

// daftarToko: semua toko yang boleh dibuka akun ini (untuk pemilih toko), dengan panelnya.
func (h *Handler) daftarToko(c *gin.Context) {
	list, err := DaftarTokoAkses(c, h.db, api.UserID(c), api.Pemilik(c))
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, list)
}

// daftarPanel: semua panel yang bisa diberikan (untuk Menu Akun).
func (h *Handler) daftarPanel(c *gin.Context) {
	api.OK(c, gin.H{"panel": DaftarPanel, "template": gin.H{
		RoleAdmin: PanelPeran(RoleAdmin), RoleKasir: PanelPeran(RoleKasir), RolePenjualan: PanelPeran(RolePenjualan),
	}})
}

func (h *Handler) Me(c *gin.Context) {
	var id, username, nama, storeID, role, tokoNama string
	var pemilik bool
	err := h.db.QueryRowContext(c, `
		SELECT u.id, u.username, u.nama, u.store_id, u.role, u.pemilik, s.nama FROM users u
		JOIN stores s ON s.id = ?
		WHERE u.id = ? AND u.deleted_at IS NULL`, api.StoreID(c), api.UserID(c)).
		Scan(&id, &username, &nama, &storeID, &role, &pemilik, &tokoNama)
	if err != nil {
		api.Error(c, err)
		return
	}
	panel := PanelPeran(RoleAdmin)
	if !pemilik {
		panel = []string{}
		for p := range api.PanelAktif(c) {
			panel = append(panel, p)
		}
		panel = UrutPanel(panel)
	}
	api.OK(c, gin.H{
		"id": id, "username": username, "nama": nama, "role": role, "pemilik": pemilik,
		// store_id = toko yang sedang dibuka (bukan toko asal akun).
		"store_id": api.StoreID(c), "toko_asal": storeID, "toko_nama": tokoNama,
		"tipe_toko": api.TipeToko(c), "panel": panel,
	})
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

// lingkupAkun: syarat SQL akun yang boleh dikelola. Pemilik: semua akun (semua=true) atau akun toko aktif.
// Selain pemilik: akun yang berasal dari / punya akses ke toko aktif, dan bukan akun pemilik.
func lingkupAkun(c *gin.Context, semua bool) (string, []any) {
	if api.Pemilik(c) && semua {
		return "1 = 1", nil
	}
	cond := `(users.store_id = ? OR EXISTS (SELECT 1 FROM akses_toko a WHERE a.user_id = users.id AND a.store_id = ?))`
	args := []any{api.StoreID(c), api.StoreID(c)}
	if !api.Pemilik(c) {
		cond += ` AND (users.pemilik = 0 OR users.id = ?)`
		args = append(args, api.UserID(c))
	}
	return cond, args
}

// listAkun: akun toko aktif; pemilik bisa ?semua=1 untuk seluruh akun di semua toko.
func (h *Handler) listAkun(c *gin.Context) {
	cond, args := lingkupAkun(c, c.Query("semua") == "1")
	rows, err := h.db.QueryContext(c, `
		SELECT users.id, users.nama, users.username, users.role, users.pemilik, users.is_active, users.created_at,
		       s.nama,
		       COALESCE((SELECT a.peran FROM akses_toko a WHERE a.user_id = users.id AND a.store_id = ?), ''),
		       COALESCE((SELECT GROUP_CONCAT(t.nama ORDER BY t.nama SEPARATOR ', ')
		                 FROM akses_toko a JOIN stores t ON t.id = a.store_id WHERE a.user_id = users.id), '')
		FROM users JOIN stores s ON s.id = users.store_id
		WHERE users.deleted_at IS NULL AND users.username IS NOT NULL AND `+cond+`
		ORDER BY users.pemilik DESC, FIELD(users.role, 'admin', 'kasir', 'penjualan'), users.nama`,
		append([]any{api.StoreID(c)}, args...)...)
	if err != nil {
		api.Error(c, err)
		return
	}
	defer rows.Close()
	out := []gin.H{}
	for rows.Next() {
		var id, nama, username, role, tokoAsal, peranDiSini, daftarToko string
		var pemilik, aktif bool
		var dibuat time.Time
		if err := rows.Scan(&id, &nama, &username, &role, &pemilik, &aktif, &dibuat, &tokoAsal, &peranDiSini, &daftarToko); err != nil {
			api.Error(c, err)
			return
		}
		out = append(out, gin.H{"id": id, "nama": nama, "username": username, "role": role, "aktif": aktif,
			"pemilik": pemilik, "toko_asal": tokoAsal, "peran_di_sini": peranDiSini, "akses_toko": daftarToko,
			"dibuat": dibuat.Format("2006-01-02"), "saya": id == api.UserID(c)})
	}
	if err := rows.Err(); err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, out)
}

// hanyaDiTokoIni: selain pemilik, akun yang berasal dari / punya akses ke toko lain hanya boleh diubah atau dihapus
// pemilik. Kalau tidak, admin satu toko bisa mengganti password akun itu lalu login dengan hak akun tersebut di
// toko lain (ambil alih akun lintas toko). Mengubah akun sendiri tetap boleh.
func hanyaDiTokoIni(c *gin.Context, tx *sql.Tx, id string) error {
	if api.Pemilik(c) || id == api.UserID(c) {
		return nil
	}
	var n int
	if err := tx.QueryRowContext(c, `
		SELECT COUNT(*) FROM users u WHERE u.id = ?
		  AND (u.store_id <> ? OR EXISTS (SELECT 1 FROM akses_toko a WHERE a.user_id = u.id AND a.store_id <> ?))`,
		id, api.StoreID(c), api.StoreID(c)).Scan(&n); err != nil {
		return err
	}
	if n > 0 {
		return &api.Err{Status: http.StatusForbidden,
			Pesan: "Akun ini juga punya akses ke toko lain; hanya pemilik yang bisa mengubah atau menghapusnya"}
	}
	return nil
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
		// KaryawanID: buat akun login untuk karyawan di Daftar Karyawan yang belum punya akun (baris users yang sama,
		// jadi gaji, uang harian, dan point-nya tetap tersambung).
		KaryawanID string `json:"karyawan_id"`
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
	if !BolehBeriPanel(c, PanelPeran(req.Role)) {
		api.Fail(c, http.StatusForbidden, "Tidak bisa memberi peran "+req.Role+": ada panel yang Anda sendiri tidak punya")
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

	if baru && req.KaryawanID != "" {
		id = req.KaryawanID
		var res sql.Result
		res, err = tx.ExecContext(c, `UPDATE users SET nama = ?, username = ?, password = ?, role = ?, is_active = ?, sesi_mulai = NOW()
			WHERE id = ? AND store_id = ? AND username IS NULL AND deleted_at IS NULL`,
			req.Nama, req.Username, hash, req.Role, aktif, id, api.StoreID(c))
		if err == nil {
			if n, _ := res.RowsAffected(); n == 0 {
				err = api.NotFound("Karyawan tidak ditemukan atau sudah punya akun")
			}
		}
		if err == nil {
			err = IsiAksesPeran(c, tx, id, api.StoreID(c), req.Role)
		}
	} else if baru {
		id = uuid.NewString()
		_, err = tx.ExecContext(c, `
			INSERT INTO users (id, store_id, nama, username, password, role, is_active) VALUES (?, ?, ?, ?, ?, ?, ?)`,
			id, api.StoreID(c), req.Nama, req.Username, hash, req.Role, aktif)
		if err == nil {
			err = IsiAksesPeran(c, tx, id, api.StoreID(c), req.Role)
		}
	} else {
		var roleLama string
		var aktifLama bool
		cond, args := lingkupAkun(c, true)
		err = tx.QueryRowContext(c, `
			SELECT role, is_active FROM users WHERE id = ? AND deleted_at IS NULL AND `+cond+` FOR UPDATE`,
			append([]any{id}, args...)...).Scan(&roleLama, &aktifLama)
		if err == nil {
			err = hanyaDiTokoIni(c, tx, id)
		}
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
				WHERE id = ?`,
				hash, req.Role, aktif, req.Nama, req.Username, req.Role, aktif, hash, hash, id)
		}
		// Peran diganti: panel di toko ini ikut template peran baru.
		if err == nil && roleLama != req.Role {
			err = IsiAksesPeran(c, tx, id, api.StoreID(c), req.Role)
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
	var pemilik bool
	cond, args := lingkupAkun(c, true)
	err = tx.QueryRowContext(c, `SELECT role, pemilik FROM users WHERE id = ? AND deleted_at IS NULL AND `+cond+` FOR UPDATE`,
		append([]any{id}, args...)...).Scan(&role, &pemilik)
	if err == nil && pemilik {
		err = api.BadRequest("Akun pemilik tidak bisa dihapus")
	}
	if err == nil {
		err = hanyaDiTokoIni(c, tx, id)
	}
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
		_, err = tx.ExecContext(c, `DELETE FROM akses_toko WHERE user_id = ?`, id)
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
