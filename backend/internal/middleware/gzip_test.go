package middleware

import (
	"bytes"
	"compress/gzip"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/gin-gonic/gin"
)

func TestGzip(t *testing.T) {
	gin.SetMode(gin.TestMode)
	r := gin.New()
	r.Use(Gzip())
	besar := strings.Repeat("kampas rem ", 500)
	r.GET("/besar", func(c *gin.Context) { c.JSON(201, gin.H{"data": besar}) })
	r.GET("/kecil", func(c *gin.Context) { c.JSON(200, gin.H{"ok": true}) })
	r.GET("/gambar", func(c *gin.Context) { c.Data(200, "image/webp", bytes.Repeat([]byte{1}, 5000)) })
	r.GET("/kosong", func(c *gin.Context) { c.Status(204) })

	get := func(p string, gz bool) *httptest.ResponseRecorder {
		req := httptest.NewRequest("GET", p, nil)
		if gz {
			req.Header.Set("Accept-Encoding", "gzip")
		}
		w := httptest.NewRecorder()
		r.ServeHTTP(w, req)
		return w
	}

	w := get("/besar", true)
	if w.Code != 201 || w.Header().Get("Content-Encoding") != "gzip" {
		t.Fatalf("besar: code %d enc %q", w.Code, w.Header().Get("Content-Encoding"))
	}
	zr, err := gzip.NewReader(w.Body)
	if err != nil {
		t.Fatal(err)
	}
	isi, _ := io.ReadAll(zr)
	if !strings.Contains(string(isi), besar) {
		t.Fatal("isi gzip salah")
	}
	if w := get("/besar", false); w.Header().Get("Content-Encoding") != "" || !strings.Contains(w.Body.String(), besar) {
		t.Fatal("tanpa Accept-Encoding harus polos")
	}
	if w := get("/kecil", true); w.Code != 200 || w.Header().Get("Content-Encoding") != "" || w.Body.String() != `{"ok":true}` {
		t.Fatalf("kecil: %d %q %q", w.Code, w.Header().Get("Content-Encoding"), w.Body.String())
	}
	if w := get("/gambar", true); w.Header().Get("Content-Encoding") != "" || w.Body.Len() != 5000 {
		t.Fatal("gambar tidak boleh dikompres")
	}
	if w := get("/kosong", true); w.Code != http.StatusNoContent {
		t.Fatalf("kosong: %d", w.Code)
	}
}
