package middleware

import (
	"database/sql"
	"errors"
	"net/http"
	"strings"

	"github.com/gin-gonic/gin"
	"github.com/rs/zerolog/log"

	"github.com/rakapos/backend/internal/auth"
)

// CORS middleware
func CORS() gin.HandlerFunc {
	return func(c *gin.Context) {
		c.Writer.Header().Set("Access-Control-Allow-Origin", "*")
		c.Writer.Header().Set("Access-Control-Allow-Headers", "Content-Type, Content-Length, Accept-Encoding, Authorization, accept, origin, Cache-Control, X-Requested-With, X-Perangkat")
		c.Writer.Header().Set("Access-Control-Allow-Methods", "POST, OPTIONS, GET, PUT, DELETE, PATCH")

		if c.Request.Method == "OPTIONS" {
			c.AbortWithStatus(204)
			return
		}

		c.Next()
	}
}

// AuthMiddleware memeriksa token, lalu membaca ulang akun dari database supaya
// akun yang dinonaktifkan/dihapus atau perannya diubah langsung berlaku tanpa menunggu token habis.
func AuthMiddleware(db *sql.DB) gin.HandlerFunc {
	return func(c *gin.Context) {
		token, ok := strings.CutPrefix(c.GetHeader("Authorization"), "Bearer ")
		if !ok || token == "" {
			c.AbortWithStatusJSON(http.StatusUnauthorized, gin.H{"error": "Silakan login terlebih dahulu"})
			return
		}
		claims, err := auth.VerifyToken(token)
		if err != nil {
			c.AbortWithStatusJSON(http.StatusUnauthorized, gin.H{"error": "Sesi login sudah habis, silakan login ulang"})
			return
		}

		// Dibaca tiap request supaya pencabutan akses toko/panel, nonaktif akun/toko, dan perubahan kelompok
		// langsung berlaku tanpa menunggu token habis.
		var role, nama, katalogID, tipe, panel string
		var pemilik, punyaAkses bool
		err = db.QueryRowContext(c, `
			SELECT u.role, u.nama, u.pemilik, s.tipe,
			       COALESCE((SELECT p.id FROM stores p WHERE p.kelompok_id = s.kelompok_id AND p.tipe = 'pusat'
			                 ORDER BY p.created_at LIMIT 1), s.id),
			       EXISTS (SELECT 1 FROM akses_toko a WHERE a.user_id = u.id AND a.store_id = s.id),
			       COALESCE((SELECT GROUP_CONCAT(ap.panel) FROM akses_panel ap
			                 WHERE ap.user_id = u.id AND ap.store_id = s.id), '')
			FROM users u JOIN stores s ON s.id = ?
			WHERE u.id = ? AND (s.aktif = 1 OR u.pemilik = 1) AND u.is_active = 1 AND u.deleted_at IS NULL
			  AND (u.sesi_mulai IS NULL OR u.sesi_mulai <= FROM_UNIXTIME(?))`,
			claims.StoreID, claims.UserID, claims.IssuedAt.Unix()).
			Scan(&role, &nama, &pemilik, &tipe, &katalogID, &punyaAkses, &panel)
		if errors.Is(err, sql.ErrNoRows) || (err == nil && !pemilik && !punyaAkses) {
			c.AbortWithStatusJSON(http.StatusUnauthorized, gin.H{"error": "Sesi login sudah tidak berlaku, silakan login ulang"})
			return
		}
		if err != nil {
			log.Error().Err(err).Msg("cek akun gagal")
			c.AbortWithStatusJSON(http.StatusInternalServerError, gin.H{"error": "Terjadi kesalahan di server"})
			return
		}
		panelSet := map[string]bool{}
		for _, p := range strings.Split(panel, ",") {
			if p != "" {
				panelSet[p] = true
			}
		}

		c.Set("user_id", claims.UserID)
		c.Set("username", claims.Username)
		c.Set("store_id", claims.StoreID)
		c.Set("katalog_id", katalogID)
		c.Set("tipe_toko", tipe)
		c.Set("role", role)
		c.Set("nama", nama)
		c.Set("pemilik", pemilik)
		c.Set("panel", panelSet)
		c.Next()
	}
}
