package middleware

import (
	"net/http"
	"strconv"
	"sync"
	"time"

	"github.com/gin-gonic/gin"
)

// RateLimit membatasi jumlah request per alamat IP dengan token bucket: rata-rata `perDetik` request/detik,
// boleh melonjak sampai `lonjakan` request sekaligus. Kelebihan dijawab 429 + header Retry-After.
// Tiap pemanggilan membuat pembatas sendiri (mis. login lebih ketat dari API umum).
func RateLimit(perDetik float64, lonjakan int) gin.HandlerFunc {
	l := &pembatas{rate: perDetik, burst: float64(lonjakan), ember: map[string]*ember{}}
	return func(c *gin.Context) {
		ok, tunggu := l.izinkan(c.ClientIP(), time.Now())
		if !ok {
			c.Header("Retry-After", strconv.Itoa(int(tunggu.Seconds())+1))
			c.AbortWithStatusJSON(http.StatusTooManyRequests, gin.H{"error": "Terlalu banyak permintaan, coba lagi sebentar"})
			return
		}
		c.Next()
	}
}

type ember struct {
	token    float64
	terakhir time.Time
}

type pembatas struct {
	mu        sync.Mutex
	rate      float64
	burst     float64
	ember     map[string]*ember
	bersihkan time.Time
}

func (l *pembatas) izinkan(kunci string, now time.Time) (bool, time.Duration) {
	l.mu.Lock()
	defer l.mu.Unlock()
	// Buang IP yang sudah lama tidak aktif supaya map tidak membesar terus.
	if now.Sub(l.bersihkan) > 5*time.Minute {
		for k, e := range l.ember {
			if now.Sub(e.terakhir) > 10*time.Minute {
				delete(l.ember, k)
			}
		}
		l.bersihkan = now
	}
	e := l.ember[kunci]
	if e == nil {
		e = &ember{token: l.burst, terakhir: now}
		l.ember[kunci] = e
	}
	e.token = min(l.burst, e.token+now.Sub(e.terakhir).Seconds()*l.rate)
	e.terakhir = now
	if e.token < 1 {
		return false, time.Duration((1 - e.token) / l.rate * float64(time.Second))
	}
	e.token--
	return true, 0
}

// HeaderKeamanan: respons API tidak boleh di-cache, ditebak tipenya, atau dibingkai halaman lain.
func HeaderKeamanan() gin.HandlerFunc {
	return func(c *gin.Context) {
		h := c.Writer.Header()
		h.Set("X-Content-Type-Options", "nosniff")
		h.Set("X-Frame-Options", "DENY")
		h.Set("Referrer-Policy", "no-referrer")
		h.Set("Cache-Control", "no-store")
		c.Next()
	}
}

// BatasBody menolak body request lebih besar dari n byte (upload gambar base64 terbesar ±14 MB).
// khusus: batas lain untuk route tertentu, kunci "METHOD /path" (mis. upload video iklan).
func BatasBody(n int64, khusus map[string]int64) gin.HandlerFunc {
	return func(c *gin.Context) {
		n := n
		if k, ok := khusus[c.Request.Method+" "+c.Request.URL.Path]; ok {
			n = k
		}
		if c.Request.ContentLength > n {
			c.AbortWithStatusJSON(http.StatusRequestEntityTooLarge, gin.H{"error": "Data yang dikirim terlalu besar"})
			return
		}
		c.Request.Body = http.MaxBytesReader(c.Writer, c.Request.Body, n)
		c.Next()
	}
}
