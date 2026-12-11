package main

import (
	"bytes"
	"encoding/json"
	"net/http/httptest"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"

	"github.com/rakapos/backend/internal/auth"
	"github.com/rakapos/backend/internal/config"
)

// Setting Harga Modal (PDF hal. 23): modal acuan dari stok yang ada / N bulan ke belakang, sama di Setting Harga
// dan layar penjualan; Rubah Harga Modal Massal menaikkan modal acuan tanpa mengubah modal asli batch, lalu gugur
// begitu ada stok baru masuk.
func TestHargaModal(t *testing.T) {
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
	exec(`INSERT INTO stores (id, kode, nama, tipe) VALUES (?, ?, 'Toko Modal Uji', 'pusat')`, toko, "HM"+tag)
	t.Cleanup(func() {
		for _, q := range []string{
			`DELETE FROM stok_masuk WHERE store_id = ?`,
			`DELETE pm FROM produk_merk pm JOIN produk p ON p.id = pm.produk_id WHERE p.store_id = ?`,
			`DELETE FROM produk WHERE store_id = ?`,
			`DELETE FROM nama_produk WHERE store_id = ?`,
			`DELETE FROM merk WHERE store_id = ?`,
			`DELETE FROM akses_panel WHERE store_id = ?`,
			`DELETE FROM akses_toko WHERE store_id = ?`,
			`DELETE FROM users WHERE store_id = ?`,
			`DELETE FROM stores WHERE id = ?`,
		} {
			db.Exec(q, toko)
		}
	})
	np, merkA, merkB, produk, pmA, pmB := u(), u(), u(), u(), u(), u()
	exec(`INSERT INTO nama_produk (id, store_id, nama, kode_barcode) VALUES (?, ?, 'Busi Modal', 'BM')`, np, toko)
	exec(`INSERT INTO merk (id, store_id, nama, kode_barcode) VALUES (?, ?, 'MerkA', 'MA')`, merkA, toko)
	exec(`INSERT INTO merk (id, store_id, nama, kode_barcode) VALUES (?, ?, 'MerkB', 'MB')`, merkB, toko)
	exec(`INSERT INTO produk (id, store_id, nama_produk_id) VALUES (?, ?, ?)`, produk, toko, np)
	exec(`INSERT INTO produk_merk (id, produk_id, merk_id, harga_pasaran) VALUES (?, ?, ?, 20000)`, pmA, produk, merkA)
	exec(`INSERT INTO produk_merk (id, produk_id, merk_id, harga_pasaran) VALUES (?, ?, ?, 20000)`, pmB, produk, merkB)
	// MerkA: batch lama (10 bulan lalu) modal 9000 masih ada sisa, batch baru (1 bulan lalu) modal 7000 sisa,
	// batch 2 bulan lalu modal 8000 sudah habis.
	batch := func(pm string, modal, sisa int, bulanLalu int, menitLalu int) {
		exec(`INSERT INTO stok_masuk (id, store_id, produk_merk_id, harga_modal, jumlah, sisa, tanggal_masuk, barcode, created_at)
			VALUES (?, ?, ?, ?, 5, ?, DATE_SUB(CURDATE(), INTERVAL ? MONTH), ?, DATE_SUB(NOW(), INTERVAL ? MINUTE))`,
			u(), toko, pm, modal, sisa, bulanLalu, "BM"+u()[:5], menitLalu)
	}
	batch(pmA, 9000, 2, 10, 30)
	batch(pmA, 8000, 0, 2, 20)
	batch(pmA, 7000, 3, 1, 10)
	batch(pmB, 5000, 1, 1, 10)

	hash, _ := auth.HashPassword("rahasia123")
	login := func(panel, role, app string) string {
		t.Helper()
		id, uname := u(), "uji_hm_"+panel+"_"+tag
		exec(`INSERT INTO users (id, store_id, nama, username, password, role) VALUES (?, ?, ?, ?, ?, ?)`, id, toko, "Uji "+panel, uname, hash, role)
		exec(`INSERT INTO akses_toko (user_id, store_id, peran) VALUES (?, ?, 'khusus')`, id, toko)
		exec(`INSERT INTO akses_panel (user_id, store_id, panel) VALUES (?, ?, ?)`, id, toko, panel)
		code, out := call("POST", "/api/v1/auth/login", "", map[string]string{"username": uname, "password": "rahasia123", "aplikasi": app})
		if code != 200 {
			t.Fatalf("login %s: %d %v", panel, code, out)
		}
		return out["data"].(map[string]any)["token"].(string)
	}
	admin := login("katalog", "admin", "admin")
	penjual := login("penjualan", "penjualan", "penjualan")

	// modal acuan per merk dari Setting Harga, dan modal_kode dari layar penjualan harus sama.
	modal := func() map[string]float64 {
		t.Helper()
		code, out := call("GET", "/api/v1/harga-pasaran?q=Busi+Modal", admin, nil)
		if code != 200 {
			t.Fatalf("harga pasaran: %d %v", code, out)
		}
		hasil, kodeSetting := map[string]float64{}, map[string]any{}
		for _, x := range out["data"].([]any) {
			m := x.(map[string]any)
			hasil[m["produk_merk_id"].(string)] = m["harga_modal"].(float64)
			kodeSetting[m["produk_merk_id"].(string)] = m["modal_kode"]
		}
		code, out = call("GET", "/api/v1/penjualan/cari?q=Busi+Modal", penjual, nil)
		if code != 200 {
			t.Fatalf("cari penjualan: %d %v", code, out)
		}
		for _, x := range out["data"].([]any) {
			m := x.(map[string]any)
			if id := m["produk_merk_id"].(string); m["modal_kode"] != kodeSetting[id] {
				t.Errorf("modal penjualan %v ≠ Setting Harga %v", m["modal_kode"], kodeSetting[id])
			}
		}
		return hasil
	}

	if m := modal(); m[pmA] != 9000 || m[pmB] != 5000 {
		t.Fatalf("mode stok: %v, mau A=9000 B=5000", m)
	}
	if code, out := call("PUT", "/api/v1/setting/harga-modal", admin, map[string]any{"mode": "bulan", "bulan": 5}); code != 200 {
		t.Fatalf("simpan setting: %d %v", code, out)
	}
	if m := modal(); m[pmA] != 8000 {
		t.Fatalf("mode 5 bulan: %v, mau A=8000 (batch habis tetap dihitung, batch 10 bulan lalu tidak)", m)
	}
	if code, _ := call("PUT", "/api/v1/setting/harga-modal", admin, map[string]any{"mode": "bulan", "bulan": 0}); code != 400 {
		t.Errorf("bulan 0: %d, mau 400", code)
	}
	if code, _ := call("PUT", "/api/v1/setting/harga-modal", penjual, map[string]any{"mode": "stok", "bulan": 5}); code != 403 {
		t.Errorf("akun penjualan ubah setting modal: %d, mau 403", code)
	}

	// Naikkan 10% hanya MerkA, lalu 10% lagi (bertumpuk → 21%).
	code, out := call("POST", "/api/v1/harga-modal/massal", admin, map[string]any{"merk_id": merkA, "persen": 10})
	if code != 200 || out["data"].(map[string]any)["diubah"].(float64) != 1 {
		t.Fatalf("massal: %d %v", code, out)
	}
	if m := modal(); m[pmA] != 8800 || m[pmB] != 5000 {
		t.Fatalf("naik 10%%: %v, mau A=8800 B=5000", m)
	}
	call("POST", "/api/v1/harga-modal/massal", admin, map[string]any{"merk_id": merkA, "persen": 10})
	if m := modal(); m[pmA] != 9680 {
		t.Fatalf("naik 10%% dua kali: %v, mau A=9680", m)
	}
	var asli int
	db.QueryRow(`SELECT MAX(harga_modal) FROM stok_masuk WHERE produk_merk_id = ?`, pmA).Scan(&asli)
	if asli != 9000 {
		t.Errorf("modal asli batch berubah: %d", asli)
	}

	// Stok baru masuk setelah kenaikan → kenaikan gugur.
	exec(`INSERT INTO stok_masuk (id, store_id, produk_merk_id, harga_modal, jumlah, sisa, tanggal_masuk, barcode, created_at)
		VALUES (?, ?, ?, 7500, 5, 5, CURDATE(), ?, DATE_ADD(NOW(), INTERVAL 1 SECOND))`, u(), toko, pmA, "BM"+u()[:5])
	if m := modal(); m[pmA] != 8000 {
		t.Fatalf("setelah stok baru: %v, mau A=8000", m)
	}

	// Semua (tanpa filter) + 0% = kembalikan.
	call("POST", "/api/v1/harga-modal/massal", admin, map[string]any{"persen": 50})
	if m := modal(); m[pmB] != 7500 {
		t.Fatalf("naik 50%% semua: %v, mau B=7500", m)
	}
	call("POST", "/api/v1/harga-modal/massal", admin, map[string]any{"persen": 0})
	if m := modal(); m[pmB] != 5000 {
		t.Fatalf("reset: %v, mau B=5000", m)
	}
}
