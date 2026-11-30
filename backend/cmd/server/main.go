package main

import (
	"context"
	"crypto/rand"
	"database/sql"
	"encoding/hex"
	"os"
	"path/filepath"
	"strings"

	"github.com/gin-gonic/gin"
	"github.com/rs/zerolog"
	"github.com/rs/zerolog/log"

	"github.com/rakapos/backend/internal/auth"
	"github.com/rakapos/backend/internal/config"
	"github.com/rakapos/backend/internal/katalog"
	"github.com/rakapos/backend/internal/laporan"
	"github.com/rakapos/backend/internal/middleware"
	"github.com/rakapos/backend/internal/order"
	"github.com/rakapos/backend/internal/penjualan"
	"github.com/rakapos/backend/internal/toko"
)

func main() {
	log.Logger = zerolog.New(os.Stdout).With().Timestamp().Logger()
	envFile := config.LoadEnv()
	if envFile != "" {
		log.Info().Str("file", envFile).Msg("Konfigurasi dimuat")
	}

	db, err := config.NewDatabase()
	if err != nil {
		log.Fatal().Err(err).Msg("Gagal terhubung ke database")
	}
	defer db.Close()

	if os.Getenv("ENV") == "production" {
		gin.SetMode(gin.ReleaseMode)
		if s := os.Getenv("JWT_SECRET"); len(s) < 32 || strings.HasPrefix(s, "change-me") {
			if err := buatJWTSecret(envFile); err != nil {
				log.Fatal().Err(err).Msg("JWT_SECRET lemah dan gagal dibuatkan otomatis; isi minimal 32 karakter acak di .env")
			}
			log.Info().Msg("JWT_SECRET acak dibuat dan disimpan ke .env")
		}
	}

	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	go katalog.JadwalStokIdeal(ctx, db)

	router := setupRouter(db)

	port := os.Getenv("PORT")
	if port == "" {
		port = "8080"
	}
	log.Info().Str("port", port).Msg("RAKA POS server berjalan")
	if err := router.Run(":" + port); err != nil {
		log.Fatal().Err(err).Msg("Server berhenti")
	}
}

// setupRouter dipisah dari main supaya aturan akses bisa diuji tanpa jaringan.
func setupRouter(db *sql.DB) *gin.Engine {
	router := gin.Default()
	router.Use(middleware.CORS())
	router.GET("/health", func(c *gin.Context) { c.JSON(200, gin.H{"status": "ok"}) })

	v1 := router.Group("/api/v1")
	authHandler := auth.NewHandler(db)
	v1.POST("/auth/login", authHandler.Login)

	// Semua route di bawah ini wajib login; middleware.Izin menutup route untuk peran yang tidak berhak.
	api := v1.Group("", middleware.AuthMiddleware(db), middleware.Izin())
	authHandler.RegisterAkun(api)
	katalog.NewHandler(db).Register(api)
	penjualan.NewHandler(db).Register(api)
	order.NewHandler(db).Register(api)
	toko.NewHandler(db).Register(api)
	laporan.NewHandler(db).Register(api)
	return router
}

// buatJWTSecret: instalasi baru belum punya secret, jadi server membuatnya sendiri (acak kriptografis)
// dan menyimpannya ke .env supaya token tetap berlaku setelah server restart.
func buatJWTSecret(envFile string) error {
	if envFile == "" {
		exe, err := os.Executable()
		if err != nil {
			return err
		}
		envFile = filepath.Join(filepath.Dir(exe), ".env")
	}
	b := make([]byte, 32)
	if _, err := rand.Read(b); err != nil {
		return err
	}
	secret := hex.EncodeToString(b)

	isi, err := os.ReadFile(envFile)
	if err != nil && !os.IsNotExist(err) {
		return err
	}
	var baris []string
	for _, l := range strings.Split(strings.ReplaceAll(string(isi), "\r\n", "\n"), "\n") {
		if l != "" && !strings.HasPrefix(l, "JWT_SECRET=") {
			baris = append(baris, l)
		}
	}
	baris = append(baris, "JWT_SECRET="+secret)
	if err := os.WriteFile(envFile, []byte(strings.Join(baris, "\n")+"\n"), 0o600); err != nil {
		return err
	}
	return os.Setenv("JWT_SECRET", secret)
}
