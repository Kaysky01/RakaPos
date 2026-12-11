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

// Harga pasaran tambahan (PDF hal. 31-32 "Tambah Pasaran": Bengkel / Grosir / Oper toko).
func TestHargaLain(t *testing.T) {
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
	exec(`INSERT INTO stores (id, kode, nama, tipe) VALUES (?, ?, 'Toko HL', 'pusat')`, toko, "HL"+tag)
	t.Cleanup(func() {
		for _, q := range []string{
			`DELETE FROM riwayat_ubah WHERE store_id = ?`,
			`DELETE FROM stok_masuk WHERE store_id = ?`,
			`DELETE pm FROM produk_merk pm JOIN produk p ON p.id = pm.produk_id WHERE p.store_id = ?`,
			`DELETE FROM produk WHERE store_id = ?`,
			`DELETE FROM nama_produk WHERE store_id = ?`,
			`DELETE FROM merk WHERE store_id = ?`,
			`DELETE FROM akses_panel WHERE store_id = ?`,
			`DELETE FROM akses_toko WHERE store_id = ?`,
			`DELETE FROM login_log WHERE store_id = ?`,
			`DELETE FROM users WHERE store_id = ?`,
		} {
			db.Exec(q, toko)
		}
		db.Exec(`DELETE FROM stores WHERE id = ?`, toko)
	})
	np, merk, merk2, produk := u(), u(), u(), u()
	exec(`INSERT INTO nama_produk (id, store_id, nama, kode_barcode) VALUES (?, ?, ?, 'HN')`, np, toko, "Kampas HL "+tag)
	exec(`INSERT INTO merk (id, store_id, nama, kode_barcode) VALUES (?, ?, 'MerkHL', 'HM'), (?, ?, 'MerkHL2', 'HM2')`,
		merk, toko, merk2, toko)
	exec(`INSERT INTO produk (id, store_id, nama_produk_id) VALUES (?, ?, ?)`, produk, toko, np)

	hash, _ := auth.HashPassword("rahasia123")
	login := func(panel, app string) string {
		t.Helper()
		id, uname := u(), "uji_hl_"+u()[:8]
		exec(`INSERT INTO users (id, store_id, nama, username, password, role) VALUES (?, ?, ?, ?, ?, ?)`,
			id, toko, "Uji "+panel, uname, hash, app)
		exec(`INSERT INTO akses_toko (user_id, store_id, peran) VALUES (?, ?, 'khusus')`, id, toko)
		exec(`INSERT INTO akses_panel (user_id, store_id, panel) VALUES (?, ?, ?)`, id, toko, panel)
		code, out := call("POST", "/api/v1/auth/login", "", map[string]string{"username": uname, "password": "rahasia123", "aplikasi": app})
		if code != 200 {
			t.Fatalf("login %s: %d %v", panel, code, out)
		}
		return out["data"].(map[string]any)["token"].(string)
	}
	admin, penjual := login("katalog", "admin"), login("penjualan", "penjualan")
	daftar := func(v any) []string {
		var s []string
		for _, x := range v.([]any) {
			h := x.(map[string]any)
			s = append(s, h["nama"].(string)+"="+jsonAngka(h["harga"]))
		}
		return s
	}
	bengkel := func(pm string) (v int64) {
		db.QueryRow(`SELECT harga_bengkel FROM produk_merk WHERE id = ?`, pm).Scan(&v)
		return
	}

	// Tambah merk dengan harga tambahan; harga 0 dibuang, spasi dirapikan.
	code, out := call("POST", "/api/v1/produk/"+produk+"/merk", admin, map[string]any{"merk_id": merk, "harga_pasaran": 100000,
		"harga_lain": []map[string]any{{"nama": " Bengkel ", "harga": 90000}, {"nama": "Grosir", "harga": 85000}, {"nama": "Oper  toko", "harga": 0}}})
	if code != 200 {
		t.Fatalf("tambah merk: %d %v", code, out)
	}
	m := out["data"].(map[string]any)
	pm := m["id"].(string)
	if got := daftar(m["harga_lain"]); len(got) != 2 || got[0] != "Bengkel=90000" || got[1] != "Grosir=85000" {
		t.Errorf("harga_lain setelah tambah: %v", got)
	}
	if bengkel(pm) != 90000 {
		t.Errorf("harga_bengkel lama tidak ikut: %d", bengkel(pm))
	}

	// Validasi: nama dobel (beda huruf besar/kecil), nama kosong, negatif.
	for _, salah := range [][]map[string]any{
		{{"nama": "Grosir", "harga": 1}, {"nama": "GROSIR", "harga": 2}},
		{{"nama": "  ", "harga": 5}},
		{{"nama": "X", "harga": -1}},
	} {
		if code, _ := call("PUT", "/api/v1/produk-merk/"+pm, admin, map[string]any{"harga_lain": salah}); code != 400 {
			t.Errorf("harga_lain salah %v diterima: %d", salah, code)
		}
	}

	// Ganti daftar: Bengkel dihapus → harga_bengkel 0; urutan ikut isian.
	code, out = call("PUT", "/api/v1/produk-merk/"+pm, admin, map[string]any{
		"harga_lain": []map[string]any{{"nama": "Oper toko", "harga": 80000}, {"nama": "Grosir", "harga": 86000}}})
	if code != 200 {
		t.Fatalf("ubah harga_lain: %d %v", code, out)
	}
	if got := daftar(out["data"].(map[string]any)["harga_lain"]); len(got) != 2 || got[0] != "Oper toko=80000" || got[1] != "Grosir=86000" {
		t.Errorf("harga_lain setelah ubah: %v", got)
	}
	if bengkel(pm) != 0 {
		t.Errorf("harga_bengkel tidak dikosongkan: %d", bengkel(pm))
	}
	var riwayat int
	db.QueryRow(`SELECT COUNT(*) FROM riwayat_ubah WHERE baris_id = ? AND (kolom LIKE 'Harga Oper toko%' OR label_kolom LIKE 'Harga Oper toko%')`, pm).Scan(&riwayat)
	if riwayat == 0 {
		t.Errorf("perubahan harga tambahan tidak tercatat di riwayat")
	}
	// Ubah merk tanpa harga_lain: daftar tidak tersentuh.
	call("PUT", "/api/v1/produk-merk/"+pm, admin, map[string]any{"sku": "SKU" + tag})
	_, out = call("GET", "/api/v1/produk/"+produk, admin, nil)
	if n := len(hargaLainMerk(out, pm)); n != 2 {
		t.Errorf("harga_lain hilang saat ubah field lain: %d", n)
	}

	// Klien lama (hanya harga_bengkel): "Bengkel" ditambahkan tanpa menghapus yang lain.
	if code, out := call("PUT", "/api/v1/produk-merk/"+pm, admin, map[string]any{"harga_bengkel": 77000}); code != 200 {
		t.Fatalf("ubah harga_bengkel lama: %d %v", code, out)
	}
	_, out = call("GET", "/api/v1/produk/"+produk, admin, nil)
	if got := hargaLainMerk(out, pm); len(got) != 3 || got[2] != "Bengkel=77000" || bengkel(pm) != 77000 {
		t.Errorf("kompatibel harga_bengkel: %v / %d", got, bengkel(pm))
	}

	// Merk kedua tanpa harga tambahan → daftar kosong (bukan null).
	code, out = call("POST", "/api/v1/produk/"+produk+"/merk", admin, map[string]any{"merk_id": merk2, "harga_pasaran": 50000})
	if code != 200 || out["data"].(map[string]any)["harga_lain"] == nil {
		t.Errorf("merk tanpa harga tambahan: %d %v", code, out)
	}

	// Layar penjualan menerima daftar harga tambahan.
	exec(`INSERT INTO stok_masuk (id, store_id, produk_merk_id, harga_modal, jumlah, sisa, tanggal_masuk, barcode)
		VALUES (?, ?, ?, 60000, 3, 3, CURDATE(), ?)`, u(), toko, pm, "HLB"+tag)
	code, out = call("GET", "/api/v1/penjualan/cari?q=Kampas+HL+"+tag, penjual, nil)
	if code != 200 {
		t.Fatalf("cari penjualan: %d %v", code, out)
	}
	var ketemu bool
	for _, x := range out["data"].([]any) {
		it := x.(map[string]any)
		if it["produk_merk_id"] == pm || it["id"] == pm {
			ketemu = true
			if got := daftar(it["harga_lain"]); len(got) != 3 {
				t.Errorf("harga_lain di penjualan: %v", got)
			}
		}
	}
	if !ketemu {
		t.Errorf("barang tidak ditemukan di pencarian penjualan: %v", out["data"])
	}
	// Hapus merk → harga tambahan ikut terhapus (cascade).
	if code, out := call("DELETE", "/api/v1/produk-merk/"+pm, admin, nil); code != 200 {
		t.Logf("hapus merk: %d %v", code, out)
	} else {
		var n int
		db.QueryRow(`SELECT COUNT(*) FROM produk_merk_harga_lain WHERE produk_merk_id = ?`, pm).Scan(&n)
		if n != 0 {
			t.Errorf("harga tambahan tersisa setelah merk dihapus: %d", n)
		}
	}
}

func jsonAngka(v any) string {
	b, _ := json.Marshal(v)
	return string(b)
}

// hargaLainMerk: "nama=harga" untuk merk pm di respons GET /produk/:id (termasuk merk di dalam kelompok).
func hargaLainMerk(out map[string]any, pm string) []string {
	d := out["data"].(map[string]any)
	var semua []any
	if m, ok := d["merk"].([]any); ok {
		semua = append(semua, m...)
	}
	if ks, ok := d["kelompok"].([]any); ok {
		for _, k := range ks {
			semua = append(semua, k.(map[string]any)["merk"].([]any)...)
		}
	}
	for _, x := range semua {
		m := x.(map[string]any)
		if m["id"] == pm {
			var s []string
			for _, h := range m["harga_lain"].([]any) {
				hh := h.(map[string]any)
				s = append(s, hh["nama"].(string)+"="+jsonAngka(hh["harga"]))
			}
			return s
		}
	}
	return nil
}
