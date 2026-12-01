package middleware

import (
	"compress/gzip"
	"net/http"
	"strings"
	"sync"

	"github.com/gin-gonic/gin"
)

// Gzip mengompres respons JSON/teks kalau klien mendukung (aplikasi Flutter/dart:io selalu mengirim
// Accept-Encoding: gzip dan membukanya otomatis). Daftar katalog/harga bisa beberapa MB; terkompres
// jadi ±10x lebih kecil sehingga jauh lebih cepat lewat internet ke VPS. Gambar (sudah WebP/PNG) tidak dikompres lagi.
func Gzip() gin.HandlerFunc {
	pool := sync.Pool{New: func() any {
		w, _ := gzip.NewWriterLevel(nil, gzip.BestSpeed)
		return w
	}}
	return func(c *gin.Context) {
		if !strings.Contains(c.GetHeader("Accept-Encoding"), "gzip") || c.Request.Method == http.MethodHead {
			c.Next()
			return
		}
		gw := &gzipWriter{ResponseWriter: c.Writer, pool: &pool}
		c.Writer = gw
		defer gw.tutup()
		c.Next()
	}
}

// Respons kecil tidak dikompres: overhead gzip lebih besar daripada hematnya.
const gzipMinimal = 1024

type gzipWriter struct {
	gin.ResponseWriter
	pool    *sync.Pool
	gz      *gzip.Writer
	buf     []byte
	putus   bool // sudah diputuskan: kompres (gz != nil) atau tidak
	pending int  // status code yang ditunda sampai keputusan dibuat
}

func (w *gzipWriter) WriteHeader(code int) {
	if w.putus {
		w.ResponseWriter.WriteHeader(code)
		return
	}
	w.pending = code
}

func (w *gzipWriter) WriteHeaderNow() {
	if w.putus {
		w.ResponseWriter.WriteHeaderNow()
	}
}

func (w *gzipWriter) bolehKompres() bool {
	h := w.Header()
	if h.Get("Content-Encoding") != "" {
		return false
	}
	ct := h.Get("Content-Type")
	return strings.Contains(ct, "json") || strings.HasPrefix(ct, "text/") || strings.Contains(ct, "javascript")
}

func (w *gzipWriter) putuskan(kompres bool) {
	w.putus = true
	h := w.Header()
	h.Add("Vary", "Accept-Encoding")
	if kompres {
		h.Set("Content-Encoding", "gzip")
		h.Del("Content-Length")
		gz := w.pool.Get().(*gzip.Writer)
		gz.Reset(w.ResponseWriter)
		w.gz = gz
	}
	if w.pending != 0 {
		w.ResponseWriter.WriteHeader(w.pending)
	}
}

func (w *gzipWriter) Write(b []byte) (int, error) {
	if !w.putus {
		if !w.bolehKompres() {
			w.putuskan(false)
			return w.ResponseWriter.Write(b)
		}
		w.buf = append(w.buf, b...)
		if len(w.buf) < gzipMinimal {
			return len(b), nil
		}
		w.putuskan(true)
		if _, err := w.gz.Write(w.buf); err != nil {
			return 0, err
		}
		w.buf = nil
		return len(b), nil
	}
	if w.gz != nil {
		return w.gz.Write(b)
	}
	return w.ResponseWriter.Write(b)
}

func (w *gzipWriter) WriteString(s string) (int, error) { return w.Write([]byte(s)) }

// Size/Written dipakai gin untuk tahu apakah header sudah dikirim.
func (w *gzipWriter) Written() bool { return w.putus || len(w.buf) > 0 || w.ResponseWriter.Written() }

func (w *gzipWriter) Flush() {
	if !w.putus && len(w.buf) > 0 {
		w.putuskan(w.bolehKompres())
		if w.gz != nil {
			_, _ = w.gz.Write(w.buf)
		} else {
			_, _ = w.ResponseWriter.Write(w.buf)
		}
		w.buf = nil
	}
	if w.gz != nil {
		_ = w.gz.Flush()
	}
	w.ResponseWriter.Flush()
}

func (w *gzipWriter) tutup() {
	if !w.putus {
		// Respons kecil / kosong: kirim apa adanya.
		w.putus = true
		if w.pending != 0 {
			w.ResponseWriter.WriteHeader(w.pending)
		}
		if len(w.buf) > 0 {
			_, _ = w.ResponseWriter.Write(w.buf)
		}
		return
	}
	if w.gz != nil {
		_ = w.gz.Close()
		w.gz.Reset(nil)
		w.pool.Put(w.gz)
		w.gz = nil
	}
}
