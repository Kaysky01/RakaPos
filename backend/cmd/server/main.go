package main

import (
	"context"
	"crypto/rand"
	"database/sql"
	"encoding/hex"
	"os"
	"path/filepath"
	"strings"
	"time"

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
	"github.com/rakapos/backend/internal/riwayat"
	"github.com/rakapos/backend/internal/sinkron"
	"github.com/rakapos/backend/internal/toko"
)

func main() {
	log.Logger = zerolog.New(os.Stdout).With().Timestamp().Logger()
	envFile := config.LoadEnv()
	if envFile != "" {
		log.Info().Str("file", envFile).Msg("Konfigurasi dimuat")
	}

	// Saat komputer toko baru menyala, MySQL bisa belum siap: tunggu sampai 3 menit sebelum menyerah.
	db, err := config.NewDatabase()
	for coba := 1; err != nil && coba < 36; coba++ {
		log.Warn().Err(err).Msg("Database belum siap, coba lagi dalam 5 detik")
		time.Sleep(5 * time.Second)
		db, err = config.NewDatabase()
	}
	if err != nil {
		log.Fatal().Err(err).Msg("Gagal terhubung ke database")
	}
	defer db.Close()

	if os.Getenv("ENV") == "production" {
		gin.SetMode(gin.ReleaseMode)
	}
	// Berlaku di semua mode: secret kosong/lemah membuat token bisa dipalsukan siapa pun.
	if s := os.Getenv("JWT_SECRET"); len(s) < 32 || strings.HasPrefix(s, "change-me") {
		if err := buatJWTSecret(envFile); err != nil {
			log.Fatal().Err(err).Msg("JWT_SECRET lemah dan gagal dibuatkan otomatis; isi minimal 32 karakter acak di .env")
		}
		log.Info().Msg("JWT_SECRET acak dibuat dan disimpan ke .env")
	}

	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	if config.ModeLokal() {
		// Server lokal: salin data toko dari server online secara berkala; tidak menjalankan jadwal yang mengubah data.
		server, kunci, jeda := config.Sinkron()
		if server == "" || kunci == "" {
			log.Fatal().Msg("MODE=lokal butuh SINKRON_URL dan SINKRON_KUNCI di .env (kunci dibuat di Menu Admin > Server Lokal)")
		}
		if strings.HasPrefix(strings.ToLower(server), "http://") {
			log.Warn().Str("server", server).Msg("SINKRON_URL memakai http (tanpa enkripsi): kunci & data bisa disadap, pakai https")
		}
		log.Info().Str("server", server).Dur("jeda", jeda).Msg("Mode server lokal: sinkron dari server online")
		go sinkron.Jalankan(ctx, db, server, kunci, jeda)
	} else {
		go auth.PeringatanPasswordBawaan(ctx, db)
		go katalog.JadwalStokIdeal(ctx, db)
	}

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
	// IP asli client hanya diambil dari X-Forwarded-For kalau request datang dari reverse proxy di mesin yang sama
	// (Caddy di VPS). Client lain tidak bisa memalsukan IP untuk lolos rate limit.
	if err := router.SetTrustedProxies([]string{"127.0.0.1", "::1"}); err != nil {
		log.Fatal().Err(err).Msg("trusted proxies")
	}
	router.Use(middleware.HeaderKeamanan(), middleware.CORS(), middleware.BatasBody(16<<20, map[string]int64{"POST /api/v1/iklan": 42 << 20}), middleware.Gzip())
	if config.ModeLokal() {
		router.Use(middleware.ModeLokal(db))
	}
	router.GET("/health", func(c *gin.Context) { c.JSON(200, gin.H{"status": "ok"}) })

	// Rate limit per IP: API umum longgar (beberapa komputer toko di VPS bisa berbagi satu IP publik),
	// login ketat untuk menahan tebak password dari banyak username.
	v1 := router.Group("/api/v1", middleware.RateLimit(30, 300))
	authHandler := auth.NewHandler(db)
	v1.POST("/auth/login", middleware.RateLimit(20.0/60, 20), authHandler.Login)
	// Server lokal: status sinkron (tanpa login) dan tarik data dengan kunci server lokal.
	v1.GET("/lokal/status", sinkron.StatusHandler)
	sinkronServer := sinkron.NewServer(db)
	sinkronServer.RegisterTarik(v1)

	// Semua route di bawah ini wajib login; middleware.Izin menutup route yang panelnya tidak dimiliki akun
	// di toko yang sedang aktif (pemilik boleh semua).
	// riwayat.Middleware mencatat siapa mengubah data apa (nilai lama -> baru) untuk route edit/hapus.
	api := v1.Group("", middleware.AuthMiddleware(db), middleware.Izin(), riwayat.Middleware(db))
	authHandler.RegisterAkun(api)
	authHandler.RegisterAkses(api)
	katalog.NewHandler(db).Register(api)
	penjualan.NewHandler(db).Register(api)
	orderHandler := order.NewHandler(db)
	orderHandler.Register(api)
	orderHandler.RegisterAntarToko(api)
	tokoHandler := toko.NewHandler(db)
	tokoHandler.Register(api)
	tokoHandler.RegisterKelola(api)
	laporan.NewHandler(db).Register(api)
	riwayat.NewHandler(db).Register(api)
	sinkronServer.RegisterKunci(api)
	sinkronServer.RegisterMasalah(api)
	// Putar ulang transaksi offline lewat router ini sendiri (aturan bisnis yang sama dengan transaksi biasa).
	sinkronServer.Mesin = router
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
