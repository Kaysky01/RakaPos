package middleware

import (
	"bytes"
	"context"
	"database/sql"
	"io"
	"net/http"

	"github.com/gin-gonic/gin"
	"github.com/rs/zerolog/log"

	"github.com/rakapos/backend/internal/sinkron"
)

// bolehTulisLokal: request tulis yang boleh di server lokal saat offline. true = transaksi yang dicatat di
// antrian offline (dikirim ke server online nanti); false = boleh tapi hanya berlaku di toko ini (tidak dikirim).
var bolehTulisLokal = map[string]bool{
	"POST /api/v1/auth/login": false,
	"POST /api/v1/auth/toko":  false,
	// Layar pelanggan: isi keranjang yang sedang tampil, hanya sementara.
	"PUT /api/v1/tampilan/:terminal": false,

	// Penjualan, Kasir, Bayar Bon, Pengeluaran tetap jalan saat internet mati.
	"POST /api/v1/penjualan/kirim":           true,
	"POST /api/v1/customer":                  true,
	"POST /api/v1/kasir/:id/bayar":           true,
	"POST /api/v1/kasir/:id/batal":           true,
	"POST /api/v1/hutang-customer/:id/bayar": true,
	"POST /api/v1/pengeluaran":               true,
}

// RuteOffline dipakai test: route tulis yang boleh di server lokal (nilai true = masuk antrian offline).
func RuteOffline() map[string]bool { return bolehTulisLokal }

// ModeLokal: server lokal (cadangan offline). Hanya transaksi harian yang boleh ditulis; setiap transaksi yang
// berhasil dicatat di tabel antrian_offline (isi request & respons, siapa, komputer mana) untuk dikirim ke server
// online setelah internet tersambung lagi. Ubah katalog, harga, akun, order, dll. tetap lewat server online.
func ModeLokal(db *sql.DB) gin.HandlerFunc {
	return func(c *gin.Context) {
		switch c.Request.Method {
		case http.MethodGet, http.MethodHead, http.MethodOptions:
			c.Next()
			return
		}
		rute := c.Request.Method + " " + c.FullPath()
		catat, boleh := bolehTulisLokal[rute]
		if !boleh {
			c.AbortWithStatusJSON(http.StatusForbidden, gin.H{
				"error": "Tidak tersedia saat offline (server lokal). Saat offline hanya Penjualan, Kasir, Bayar Bon, " +
					"dan Pengeluaran; yang lain menunggu internet tersambung lagi.",
			})
			return
		}
		if !catat || db == nil {
			c.Next()
			return
		}
		// Muat ulang data toko (setelah sinkron balik) menunggu transaksi ini selesai tercatat, dan sebaliknya.
		sinkron.KunciTulis.RLock()
		defer sinkron.KunciTulis.RUnlock()
		body, _ := io.ReadAll(io.LimitReader(c.Request.Body, 16<<20))
		c.Request.Body = io.NopCloser(bytes.NewReader(body))
		rekam := &perekamRespons{ResponseWriter: c.Writer}
		c.Writer = rekam
		c.Next()
		if st := c.Writer.Status(); st < 200 || st >= 300 {
			return
		}
		if _, err := db.ExecContext(context.WithoutCancel(c), `
			INSERT INTO antrian_offline (metode, rute, url, body, respons, store_id, user_id, user_nama, perangkat)
			VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)`,
			c.Request.Method, rute, c.Request.URL.RequestURI(), string(body), rekam.isi.String(),
			c.GetString("store_id"), c.GetString("user_id"), c.GetString("nama"), c.GetHeader("X-Perangkat")); err != nil {
			// Transaksi sudah tersimpan di server lokal; antrian gagal = harus kelihatan di log.
			log.Error().Err(err).Str("rute", rute).Msg("antrian offline gagal dicatat")
		}
	}
}

// perekamRespons menyalin isi respons (untuk antrian offline) sambil tetap mengirimnya ke aplikasi.
type perekamRespons struct {
	gin.ResponseWriter
	isi bytes.Buffer
}

func (w *perekamRespons) Write(b []byte) (int, error) {
	w.isi.Write(b)
	return w.ResponseWriter.Write(b)
}

func (w *perekamRespons) WriteString(s string) (int, error) {
	w.isi.WriteString(s)
	return w.ResponseWriter.WriteString(s)
}
