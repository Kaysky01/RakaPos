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
		c.Writer.Header().Set("Access-Control-Allow-Headers", "Content-Type, Content-Length, Accept-Encoding, Authorization, accept, origin, Cache-Control, X-Requested-With")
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

		// Pusat kelompok dibaca tiap request supaya perubahan kelompok toko langsung berlaku.
		var role, nama, katalogID, tipe string
		err = db.QueryRowContext(c, `
			SELECT u.role, u.nama, s.tipe,
			       COALESCE((SELECT p.id FROM stores p WHERE p.kelompok_id = s.kelompok_id AND p.tipe = 'pusat'
			                 ORDER BY p.created_at LIMIT 1), s.id)
			FROM users u JOIN stores s ON s.id = u.store_id
			WHERE u.id = ? AND u.store_id = ? AND u.is_active = 1 AND u.deleted_at IS NULL
			  AND (u.sesi_mulai IS NULL OR u.sesi_mulai <= FROM_UNIXTIME(?))`,
			claims.UserID, claims.StoreID, claims.IssuedAt.Unix()).Scan(&role, &nama, &tipe, &katalogID)
		if errors.Is(err, sql.ErrNoRows) {
			c.AbortWithStatusJSON(http.StatusUnauthorized, gin.H{"error": "Sesi login sudah tidak berlaku, silakan login ulang"})
			return
		}
		if err != nil {
			log.Error().Err(err).Msg("cek akun gagal")
			c.AbortWithStatusJSON(http.StatusInternalServerError, gin.H{"error": "Terjadi kesalahan di server"})
			return
		}

		c.Set("user_id", claims.UserID)
		c.Set("username", claims.Username)
		c.Set("store_id", claims.StoreID)
		c.Set("katalog_id", katalogID)
		c.Set("tipe_toko", tipe)
		c.Set("role", role)
		c.Set("nama", nama)
		c.Next()
	}
}

// izinNonAdmin: route yang boleh dibuka peran selain admin. Route yang tidak ada di daftar ini
// HANYA untuk admin, jadi route baru otomatis tertutup sampai sengaja dibuka di sini.
var izinNonAdmin = map[string][]string{
	// Semua peran
	"GET /api/v1/auth/me":       {auth.RoleKasir, auth.RolePenjualan},
	"PUT /api/v1/auth/password": {auth.RoleKasir, auth.RolePenjualan},
	"GET /api/v1/toko":          {auth.RoleKasir, auth.RolePenjualan},
	"GET /api/v1/toko/logo":     {auth.RoleKasir, auth.RolePenjualan},

	// Komputer penjualan + layar pelanggan
	"GET /api/v1/customer":                {auth.RolePenjualan},
	"POST /api/v1/customer":               {auth.RolePenjualan},
	"GET /api/v1/penjualan/cari":          {auth.RolePenjualan},
	"GET /api/v1/penjualan/barcode/:kode": {auth.RolePenjualan},
	"POST /api/v1/penjualan/kirim":        {auth.RolePenjualan},
	"GET /api/v1/tampilan/:terminal":      {auth.RolePenjualan},
	"PUT /api/v1/tampilan/:terminal":      {auth.RolePenjualan},
	"GET /api/v1/iklan":                   {auth.RolePenjualan},
	"GET /api/v1/iklan/:id":               {auth.RolePenjualan},
	"GET /api/v1/karyawan/poin/saya":      {auth.RolePenjualan},
	// Bayar bon & retur barang customer hanya dari layar penjualan (admin tetap boleh, menu admin hanya melihat).
	"GET /api/v1/hutang-customer":            {auth.RolePenjualan},
	"GET /api/v1/hutang-customer/:id":        {auth.RolePenjualan},
	"POST /api/v1/hutang-customer/:id/bayar": {auth.RolePenjualan},
	"GET /api/v1/retur-customer":             {auth.RolePenjualan},
	"POST /api/v1/retur-customer":            {auth.RolePenjualan},

	// Kasir
	"GET /api/v1/kasir/antrian":    {auth.RoleKasir},
	"POST /api/v1/kasir/:id/bayar": {auth.RoleKasir},
	"POST /api/v1/kasir/:id/batal": {auth.RoleKasir},
	"GET /api/v1/kasir/cetak-bon":  {auth.RoleKasir},
	"GET /api/v1/penjualan/:id":    {auth.RoleKasir},
	"GET /api/v1/pengeluaran":      {auth.RoleKasir},
	"POST /api/v1/pengeluaran":     {auth.RoleKasir},
}

// Izin menolak (403) peran yang tidak berhak atas route ini. Admin boleh semua.
func Izin() gin.HandlerFunc {
	return func(c *gin.Context) {
		role := c.GetString("role")
		if role == auth.RoleAdmin {
			c.Next()
			return
		}
		for _, r := range izinNonAdmin[c.Request.Method+" "+c.FullPath()] {
			if r == role {
				c.Next()
				return
			}
		}
		c.AbortWithStatusJSON(http.StatusForbidden, gin.H{"error": "Akun " + role + " tidak punya akses ke fitur ini"})
	}
}

// IzinKeys dipakai test untuk memastikan setiap entri izin menunjuk route yang ada.
func IzinKeys() []string {
	out := make([]string, 0, len(izinNonAdmin))
	for k := range izinNonAdmin {
		out = append(out, k)
	}
	return out
}
