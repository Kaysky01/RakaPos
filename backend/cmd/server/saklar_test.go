package main

import (
	"bytes"
	"encoding/base64"
	"encoding/json"
	"image"
	"image/png"
	"net/http/httptest"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"

	"github.com/rakapos/backend/internal/auth"
	"github.com/rakapos/backend/internal/config"
)

// Saklar tampilan Pengaturan Umum (PDF hal. 61): total nilai katalog/transaksi, kolom stok ideal Order Produk,
// stok sistem saat opname. Default semua tampil kecuali stok opname (disembunyikan).
func TestSaklarTampilan(t *testing.T) {
	config.LoadEnv()
	db, err := config.NewDatabase()
	if err != nil {
		t.Skip("MySQL tidak tersedia:", err)
	}
	t.Cleanup(func() { db.Close() })
	if err := db.Ping(); err != nil {
		t.Skip("MySQL tidak tersedia:", err)
	}
	gin.SetMode(gin.TestMode)
	r := setupRouter(db)
	call := func(method, path, token string, body any) (int, map[string]any) {
		var buf bytes.Buffer
		if body != nil {
			_ = json.NewEncoder(&buf).Encode(body)
		}
		req := httptest.NewRequest(method, path, &buf)
		req.Header.Set("Content-Type", "application/json")
		if token != "" {
			req.Header.Set("Authorization", "Bearer "+token)
		}
		w := httptest.NewRecorder()
		r.ServeHTTP(w, req)
		var out map[string]any
		_ = json.Unmarshal(w.Body.Bytes(), &out)
		return w.Code, out
	}
	exec := func(q string, args ...any) {
		t.Helper()
		if _, err := db.Exec(q, args...); err != nil {
			t.Fatal(err)
		}
	}
	u := func() string { return uuid.NewString() }
	tag := u()[:6]
	toko := u()
	exec(`INSERT INTO stores (id, kode, nama, tipe) VALUES (?, ?, 'Toko Saklar Uji', 'pusat')`, toko, "SK"+tag)
	t.Cleanup(func() {
		for _, q := range []string{
			`DELETE FROM riwayat_ubah WHERE baris_id = ?`,
			`DELETE FROM iklan WHERE store_id = ?`,
			`DELETE FROM akses_panel WHERE store_id = ?`,
			`DELETE FROM akses_toko WHERE store_id = ?`,
			`DELETE FROM login_log WHERE store_id = ?`,
			`DELETE FROM users WHERE store_id = ?`,
			`DELETE FROM stores WHERE id = ?`,
		} {
			db.Exec(q, toko)
		}
	})
	hash, _ := auth.HashPassword("rahasia123")
	login := func(panel, role, app string) string {
		t.Helper()
		id, uname := u(), "uji_sk_"+panel+"_"+tag
		exec(`INSERT INTO users (id, store_id, nama, username, password, role) VALUES (?, ?, ?, ?, ?, ?)`, id, toko, "Uji "+panel, uname, hash, role)
		exec(`INSERT INTO akses_toko (user_id, store_id, peran) VALUES (?, ?, 'khusus')`, id, toko)
		exec(`INSERT INTO akses_panel (user_id, store_id, panel) VALUES (?, ?, ?)`, id, toko, panel)
		code, out := call("POST", "/api/v1/auth/login", "", map[string]string{"username": uname, "password": "rahasia123", "aplikasi": app})
		if code != 200 {
			t.Fatalf("login %s: %d %v", panel, code, out)
		}
		return out["data"].(map[string]any)["token"].(string)
	}
	admin := login("pengaturan", "admin", "admin")
	penjual := login("penjualan", "penjualan", "penjualan")

	kunci := []string{"tampil_nilai_katalog", "tampil_nilai_transaksi", "tampil_stok_ideal_order", "opname_sembunyi_stok"}
	cek := func(token string, mau ...bool) {
		t.Helper()
		code, out := call("GET", "/api/v1/toko", token, nil)
		if code != 200 {
			t.Fatalf("GET toko: %d %v", code, out)
		}
		d := out["data"].(map[string]any)
		for i, k := range kunci {
			if d[k] != mau[i] {
				t.Fatalf("%s = %v, mau %v", k, d[k], mau[i])
			}
		}
	}
	cek(penjual, true, true, true, true)

	code, out := call("PUT", "/api/v1/toko/penjualan", admin, map[string]any{
		"tampil_nilai_katalog": false, "tampil_stok_ideal_order": false, "opname_sembunyi_stok": false})
	if code != 200 {
		t.Fatalf("PUT: %d %v", code, out)
	}
	// Penjualan ikut membaca setelan yang sama; kolom yang tidak dikirim tidak berubah.
	cek(penjual, false, true, false, false)
	if code, _ := call("PUT", "/api/v1/toko/penjualan", penjual, map[string]any{"tampil_nilai_transaksi": false}); code != 403 {
		t.Fatalf("penjual ubah saklar: mau 403, dapat %d", code)
	}
	var n int
	db.QueryRow(`SELECT COUNT(*) FROM riwayat_ubah WHERE baris_id = ? AND kolom = 'tampil_nilai_katalog'`, toko).Scan(&n)
	if n != 1 {
		t.Fatalf("riwayat tampil_nilai_katalog = %d, mau 1", n)
	}

	// Pengaturan Tampilan Penjualan (hal. 73): lama tampil per gambar & modal ditutup bintang.
	if code, _ := call("PUT", "/api/v1/toko/penjualan", admin, map[string]any{"iklan_detik": 1}); code != 400 {
		t.Fatalf("iklan_detik 1: mau 400, dapat %d", code)
	}
	if code, out := call("PUT", "/api/v1/toko/penjualan", admin, map[string]any{"iklan_detik": 12, "modal_bintang": true}); code != 200 {
		t.Fatalf("iklan_detik/modal_bintang: %d %v", code, out)
	}
	_, out = call("GET", "/api/v1/toko", penjual, nil)
	if d := out["data"].(map[string]any); d["iklan_detik"] != float64(12) || d["modal_bintang"] != true {
		t.Fatalf("toko: iklan_detik %v modal_bintang %v", d["iklan_detik"], d["modal_bintang"])
	}

	// Gambar per posisi; video hanya di tengah dan harus MP4 sungguhan.
	var buf bytes.Buffer
	_ = png.Encode(&buf, image.NewRGBA(image.Rect(0, 0, 40, 20)))
	gbr := base64.StdEncoding.EncodeToString(buf.Bytes())
	mp4 := base64.StdEncoding.EncodeToString(append([]byte{0, 0, 0, 24, 'f', 't', 'y', 'p', 'i', 's', 'o', 'm'}, make([]byte, 64)...))
	for _, k := range []struct {
		posisi, tipe, data string
		mau                int
	}{
		{"atas", "image/png", gbr, 200},
		{"bawah", "image/png", gbr, 200},
		{"penjualan", "image/png", gbr, 200},
		{"tengah", "video/mp4", mp4, 200},
		{"atas", "video/mp4", mp4, 400},
		{"tengah", "video/mp4", gbr, 400},
		{"samping", "image/png", gbr, 400},
	} {
		if code, out := call("POST", "/api/v1/iklan", admin, map[string]any{"posisi": k.posisi, "tipe": k.tipe, "base64": k.data}); code != k.mau {
			t.Fatalf("iklan %s %s: mau %d, dapat %d %v", k.posisi, k.tipe, k.mau, code, out)
		}
	}
	// Aplikasi lama tanpa posisi = tengah.
	if code, out := call("POST", "/api/v1/iklan", admin, map[string]any{"tipe": "image/png", "base64": gbr}); code != 200 {
		t.Fatalf("iklan tanpa posisi: %d %v", code, out)
	}
	_, out = call("GET", "/api/v1/iklan?posisi=tengah", penjual, nil)
	tengah := out["data"].([]any)
	if len(tengah) != 2 {
		t.Fatalf("iklan tengah = %d, mau 2", len(tengah))
	}
	var video map[string]any
	for _, x := range tengah {
		if m := x.(map[string]any); m["video"] == true {
			video = m
		}
	}
	if video == nil || video["tipe"] != "video/mp4" {
		t.Fatalf("video tengah tidak ada: %v", tengah)
	}
	// Video disimpan apa adanya (tidak dikompres).
	_, out = call("GET", "/api/v1/iklan/"+video["id"].(string), penjual, nil)
	if out["data"].(map[string]any)["base64"] != mp4 {
		t.Fatal("isi video berubah")
	}
	_, out = call("GET", "/api/v1/iklan", penjual, nil)
	if len(out["data"].([]any)) != 5 {
		t.Fatalf("semua iklan = %d, mau 5", len(out["data"].([]any)))
	}
	// Pembulatan Tampilan Harga Modal (Setting Kode, hal. 54): rentang bertumpuk ditolak, kosong = dimatikan.
	if code, _ := call("PUT", "/api/v1/setting/pembulatan-modal", admin, map[string]any{"pembulatan": []map[string]int{
		{"dari": 0, "sampai": 20000, "bulat": 500}, {"dari": 15000, "sampai": 30000, "bulat": 1000}}}); code != 400 {
		t.Fatalf("rentang bertumpuk: mau 400, dapat %d", code)
	}
	if code, _ := call("PUT", "/api/v1/setting/pembulatan-modal", penjual, map[string]any{"pembulatan": []any{}}); code != 403 {
		t.Fatalf("penjual ubah pembulatan: mau 403, dapat %d", code)
	}
	code, out = call("PUT", "/api/v1/setting/pembulatan-modal", admin, map[string]any{"pembulatan": []map[string]int{
		{"dari": 21000, "sampai": 100000, "bulat": 1000}, {"dari": 0, "sampai": 20000, "bulat": 500}}})
	if code != 200 {
		t.Fatalf("simpan pembulatan: %d %v", code, out)
	}
	if b := out["data"].(map[string]any)["pembulatan_modal"].([]any); len(b) != 2 || b[0].(map[string]any)["bulat"] != float64(500) {
		t.Fatalf("pembulatan tersimpan (urut dari kecil): %v", b)
	}
	if code, out := call("PUT", "/api/v1/setting/pembulatan-modal", admin, map[string]any{"pembulatan": []any{}}); code != 200 ||
		len(out["data"].(map[string]any)["pembulatan_modal"].([]any)) != 0 {
		t.Fatalf("matikan pembulatan: %d %v", code, out)
	}
}
