package middleware

import (
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
)

func TestPembatasTokenBucket(t *testing.T) {
	l := &pembatas{rate: 1, burst: 3, ember: map[string]*ember{}}
	now := time.Now()
	for i := 0; i < 3; i++ {
		if ok, _ := l.izinkan("a", now); !ok {
			t.Fatalf("request %d dalam lonjakan harus lolos", i+1)
		}
	}
	if ok, tunggu := l.izinkan("a", now); ok || tunggu <= 0 {
		t.Fatal("request ke-4 sekaligus harus ditolak dengan waktu tunggu")
	}
	if ok, _ := l.izinkan("b", now); !ok {
		t.Fatal("IP lain tidak boleh ikut terbatas")
	}
	if ok, _ := l.izinkan("a", now.Add(1100*time.Millisecond)); !ok {
		t.Fatal("setelah 1 detik token terisi lagi")
	}
}

func TestRateLimitMiddleware429(t *testing.T) {
	gin.SetMode(gin.TestMode)
	r := gin.New()
	r.GET("/x", RateLimit(0.001, 2), func(c *gin.Context) { c.Status(http.StatusOK) })
	kode := make([]int, 3)
	for i := range kode {
		w := httptest.NewRecorder()
		req := httptest.NewRequest(http.MethodGet, "/x", nil)
		req.RemoteAddr = "10.0.0.5:1234"
		r.ServeHTTP(w, req)
		kode[i] = w.Code
	}
	if kode[0] != 200 || kode[1] != 200 || kode[2] != http.StatusTooManyRequests {
		t.Fatalf("kode = %v, mau [200 200 429]", kode)
	}
}

func TestBatasBody(t *testing.T) {
	gin.SetMode(gin.TestMode)
	r := gin.New()
	r.Use(BatasBody(10, map[string]int64{"POST /besar": 100}))
	ok := func(c *gin.Context) { c.Status(http.StatusOK) }
	r.POST("/x", ok)
	r.POST("/besar", ok)
	kirim := func(path string, n int64) int {
		w := httptest.NewRecorder()
		req := httptest.NewRequest(http.MethodPost, path, http.NoBody)
		req.ContentLength = n
		r.ServeHTTP(w, req)
		return w.Code
	}
	if k := kirim("/x", 100); k != http.StatusRequestEntityTooLarge {
		t.Fatalf("kode = %d, mau 413", k)
	}
	// Route khusus (upload video iklan) memakai batasnya sendiri.
	if k := kirim("/besar", 100); k != http.StatusOK {
		t.Fatalf("route khusus 100 byte: kode = %d, mau 200", k)
	}
	if k := kirim("/besar", 101); k != http.StatusRequestEntityTooLarge {
		t.Fatalf("route khusus 101 byte: kode = %d, mau 413", k)
	}
}
