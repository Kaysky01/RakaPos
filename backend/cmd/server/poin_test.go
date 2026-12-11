package main

import (
	"bytes"
	"encoding/json"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"

	"github.com/rakapos/backend/internal/auth"
	"github.com/rakapos/backend/internal/config"
)

// Setting sistem point (PDF hal. 62–63): rumus berdasarkan laba dengan tabel harga pasaran, berlaku mulai tanggal,
// point barang saja di layar penjualan, matikan sistem point.
func TestSistemPoin(t *testing.T) {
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
	exec(`INSERT INTO stores (id, kode, nama, tipe) VALUES (?, ?, 'Toko Poin Uji', 'pusat')`, toko, "PO"+tag)
	t.Cleanup(func() {
		for _, q := range []string{
			`DELETE FROM poin_aturan WHERE store_id = ?`,
			`DELETE FROM poin_perhitungan WHERE store_id = ?`,
			`DELETE s FROM penjualan_item_stok s JOIN penjualan_item i ON i.id = s.item_id JOIN penjualan p ON p.id = i.penjualan_id WHERE p.store_id = ?`,
			`DELETE i FROM penjualan_item i JOIN penjualan p ON p.id = i.penjualan_id WHERE p.store_id = ?`,
			`DELETE FROM penjualan WHERE store_id = ?`,
			`DELETE FROM akses_panel WHERE store_id = ?`,
			`DELETE FROM akses_toko WHERE store_id = ?`,
			`DELETE FROM users WHERE store_id = ?`,
			`DELETE FROM stores WHERE id = ?`,
		} {
			db.Exec(q, toko)
		}
	})
	hash, _ := auth.HashPassword("rahasia123")
	login := func(panel, role, app string) (string, string) {
		t.Helper()
		id, uname := u(), "uji_po_"+panel+"_"+tag
		exec(`INSERT INTO users (id, store_id, nama, username, password, role) VALUES (?, ?, ?, ?, ?, ?)`, id, toko, "Uji "+panel, uname, hash, role)
		exec(`INSERT INTO akses_toko (user_id, store_id, peran) VALUES (?, ?, 'khusus')`, id, toko)
		exec(`INSERT INTO akses_panel (user_id, store_id, panel) VALUES (?, ?, ?)`, id, toko, panel)
		code, out := call("POST", "/api/v1/auth/login", "", map[string]string{"username": uname, "password": "rahasia123", "aplikasi": app})
		if code != 200 {
			t.Fatalf("login %s: %d %v", panel, code, out)
		}
		return out["data"].(map[string]any)["token"].(string), id
	}
	admin, _ := login("karyawan", "admin", "admin")
	penjual, penjualID := login("penjualan", "penjualan", "penjualan")

	// Nota penjual bulan ini: barang harga pasaran 100.000 dijual 125.000 (modal 40.000) + jasa 30.000.
	nota := u()
	exec(`INSERT INTO penjualan (id, store_id, no_nota, kasir_id, metode, subtotal, jasa, total, bayar, status, created_at)
		VALUES (?, ?, ?, ?, 'cash', 125000, 30000, 155000, 155000, 'lunas', NOW())`, nota, toko, "PO"+tag, penjualID)
	exec(`INSERT INTO penjualan_item (id, penjualan_id, nama_produk, mobil, merk, qty, harga_satuan, total, modal_total, harga_pasaran)
		VALUES (?, ?, 'Barang', '', 'M', 1, 125000, 125000, 40000, 100000)`, u(), nota)

	saya := func() map[string]any {
		t.Helper()
		code, out := call("GET", "/api/v1/karyawan/poin/saya", penjual, nil)
		if code != 200 {
			t.Fatalf("poin saya: %d %v", code, out)
		}
		return out["data"].(map[string]any)
	}
	// Rumus lama (1 point tiap Rp 100.000 penjualan): barang 125.000 → 1 point.
	if d := saya(); d["poin"].(float64) != 1 || d["poin_toko"].(float64) != 1 {
		t.Fatalf("rumus lama: %v", d)
	}

	setelan := map[string]any{
		"dasar": "laba", "nominal": 3000, "barang": true, "jasa": true,
		"bawah": []map[string]any{{"sampai": 25, "kali": 0}, {"sampai": 60, "kali": 60}, {"sampai": 80, "kali": 75}},
		"atas":  []map[string]any{{"sampai": 10, "kali": 20}, {"sampai": 40, "kali": 10}, {"sampai": nil, "kali": 0}},
	}
	hariIni := time.Now().Format("2006-01-02")
	if code, out := call("PUT", "/api/v1/poin/setting", admin, map[string]any{"aktif": true, "tampil_karyawan": true,
		"tampil_toko": false, "setelan": setelan, "mulai": hariIni}); code != 200 {
		t.Fatalf("simpan setting: %d %v", code, out)
	}
	if code, _ := call("PUT", "/api/v1/poin/setting", penjual, map[string]any{"aktif": false}); code != 403 {
		t.Errorf("akun penjualan ubah setting point: %d, mau 403", code)
	}
	// Barang: (60.000 + 3.500) / 3.000 = 21,17 → 21 di layar penjualan (tanpa jasa).
	d := saya()
	if d["poin"].(float64) != 21 || d["tampil_toko"] != false {
		t.Fatalf("rumus laba: %v", d)
	}
	// Daftar karyawan: barang + jasa (30.000 / 3.000 = 10) → 31.
	code, out := call("GET", "/api/v1/karyawan/poin", admin, nil)
	if code != 200 {
		t.Fatalf("poin karyawan: %d %v", code, out)
	}
	for _, k := range out["data"].(map[string]any)["karyawan"].([]any) {
		k := k.(map[string]any)
		if k["id"] == penjualID && k["poin"].(float64) != 31 {
			t.Errorf("poin karyawan: %v, mau 31", k["poin"])
		}
	}

	// Rumus mulai besok tidak mengubah point hari ini.
	besok := time.Now().AddDate(0, 0, 1).Format("2006-01-02")
	setelan["nominal"] = 1000
	call("PUT", "/api/v1/poin/setting", admin, map[string]any{"aktif": true, "tampil_karyawan": true, "tampil_toko": true,
		"setelan": setelan, "mulai": besok})
	if d := saya(); d["poin"].(float64) != 21 {
		t.Errorf("rumus besok mengubah point hari ini: %v", d["poin"])
	}

	// Validasi + simpan perhitungan bernama.
	salah := map[string]any{"dasar": "laba", "nominal": 3000, "barang": false, "jasa": false}
	if code, _ := call("PUT", "/api/v1/poin/setting", admin, map[string]any{"aktif": true, "setelan": salah, "mulai": hariIni}); code != 400 {
		t.Errorf("setelan tanpa barang/jasa: %d, mau 400", code)
	}
	code, out = call("POST", "/api/v1/poin/perhitungan", admin, map[string]any{"nama": "Perhitungan A", "setelan": setelan})
	if code != 200 || len(out["data"].(map[string]any)["perhitungan"].([]any)) != 1 {
		t.Fatalf("simpan perhitungan: %d %v", code, out)
	}
	id := out["data"].(map[string]any)["perhitungan"].([]any)[0].(map[string]any)["id"].(string)
	if code, _ := call("DELETE", "/api/v1/poin/perhitungan/"+id, admin, nil); code != 200 {
		t.Errorf("hapus perhitungan: %d", code)
	}

	// Matikan.
	call("PUT", "/api/v1/poin/setting", admin, map[string]any{"aktif": false, "tampil_karyawan": true, "tampil_toko": true})
	if d := saya(); d["poin"].(float64) != 0 || d["tampil_karyawan"] != false {
		t.Errorf("point dimatikan: %v", d)
	}
}
