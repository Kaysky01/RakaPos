package main

import (
	"bytes"
	"encoding/json"
	"net/http/httptest"
	"net/url"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"

	"github.com/rakapos/backend/internal/auth"
	"github.com/rakapos/backend/internal/config"
)

// Form Nama Merk/Produk/Sales: kode barcode otomatis langsung tampil saat nama diketik (GET kode-saran),
// sama dengan kode yang dibuat server kalau isian dikosongkan, dan tidak bentrok dengan kode yang sudah dipakai.
func TestKodeSaran(t *testing.T) {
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
	tag := uuid.NewString()[:6]
	toko, userID := uuid.NewString(), uuid.NewString()
	exec(`INSERT INTO stores (id, kode, nama, tipe) VALUES (?, ?, 'Toko Kode Saran', 'pusat')`, toko, "KS"+tag)
	t.Cleanup(func() {
		for _, q := range []string{
			`DELETE FROM merk WHERE store_id = ?`,
			`DELETE FROM nama_produk WHERE store_id = ?`,
			`DELETE FROM nama_pasaran WHERE store_id = ?`,
			`DELETE FROM riwayat_ubah WHERE store_id = ?`,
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
	user := "uji_ks_" + tag
	exec(`INSERT INTO users (id, store_id, nama, username, password, role) VALUES (?, ?, 'Admin', ?, ?, 'admin')`, userID, toko, user, hash)
	if err := auth.IsiAksesPeran(t.Context(), db, userID, toko, auth.RoleAdmin); err != nil {
		t.Fatal(err)
	}
	code, out := call("POST", "/api/v1/auth/login", "", map[string]string{"username": user, "password": "rahasia123", "aplikasi": "admin"})
	if code != 200 {
		t.Fatalf("login: %d %v", code, out)
	}
	token := out["data"].(map[string]any)["token"].(string)

	saranJenis := func(jenis, nama string) string {
		t.Helper()
		code, out := call("GET", "/api/v1/master/"+jenis+"/kode-saran?nama="+url.QueryEscape(nama), token, nil)
		if code != 200 {
			t.Fatalf("kode-saran: %d %v", code, out)
		}
		return out["data"].(map[string]any)["kode"].(string)
	}
	saran := func(nama string) string { t.Helper(); return saranJenis("merk", nama) }

	k1 := saran("Kampas Uji " + tag)
	if k1 == "" {
		t.Fatal("kode saran kosong")
	}
	if k := saran(""); k != "" {
		t.Errorf("nama kosong harus kode kosong, dapat %q", k)
	}
	// Simpan dengan kode kosong: server membuat kode yang sama dengan saran.
	code, out = call("POST", "/api/v1/master/merk", token, map[string]string{"nama": "Kampas Uji " + tag, "kode_barcode": ""})
	if code != 200 {
		t.Fatalf("simpan merk: %d %v", code, out)
	}
	if k := out["data"].(map[string]any)["kode_barcode"].(string); k != k1 {
		t.Errorf("kode tersimpan %q, saran %q", k, k1)
	}
	// Kode itu sudah terpakai: saran berikutnya untuk nama yang sama harus lain.
	if k2 := saran("Kampas Uji " + tag); k2 == k1 || k2 == "" {
		t.Errorf("saran kedua %q bentrok dengan %q", k2, k1)
	}

	// Kode awal merk asli/ori diatur di Setting Kode (default G) dan hanya berlaku untuk merk.
	if k := saran("RCA ori " + tag); k[0] != 'G' {
		t.Errorf("merk ori default → %q, mau diawali G", k)
	}
	if code, _ := call("PUT", "/api/v1/setting/barcode", token, map[string]any{"huruf_asli": "AA"}); code != 400 {
		t.Errorf("huruf asli kembar diterima: %d", code)
	}
	if code, out := call("PUT", "/api/v1/setting/barcode", token, map[string]any{"huruf_asli": "a"}); code != 200 {
		t.Fatalf("simpan huruf asli: %d %v", code, out)
	}
	if k := saran("RCA ori " + tag); k[0] != 'A' {
		t.Errorf("merk ori dengan huruf A → %q, mau diawali A", k)
	}
	if k := saran("Aisin " + tag); k[0] == 'A' {
		t.Errorf("merk bukan ori → %q, tidak boleh diawali A", k)
	}
	if k := saranJenis("produk", "Gardan Ori "+tag); k[0] != 'G' {
		t.Errorf("nama produk tidak ikut aturan ori: %q, mau diawali G (dari Gardan)", k)
	}
	// Lebih dari satu huruf (A & G, dipilih acak): kode merk ori diawali salah satunya, kode manual G/A diterima.
	if code, out := call("PUT", "/api/v1/setting/barcode", token, map[string]any{"huruf_asli": "AG"}); code != 200 {
		t.Fatalf("simpan huruf AG: %d %v", code, out)
	}
	if k := saran("Denso ori " + tag); k[0] != 'A' && k[0] != 'G' {
		t.Errorf("merk ori dengan AG → %q, mau diawali A atau G", k)
	}
	if code, out := call("POST", "/api/v1/master/merk", token, map[string]string{"nama": "Denso ori " + tag, "kode_barcode": "G9"}); code != 200 {
		t.Errorf("kode manual G9 untuk merk ori ditolak: %d %v", code, out)
	}
	if code, _ := call("POST", "/api/v1/master/merk", token, map[string]string{"nama": "Denso " + tag, "kode_barcode": "G8"}); code != 400 {
		t.Errorf("merk bukan ori dengan kode G8 diterima: %d", code)
	}
	// Panjang kode tidak ikut berubah saat hanya huruf yang dikirim.
	_, out = call("GET", "/api/v1/setting/barcode", token, nil)
	if a := out["data"].(map[string]any)["aturan"].(map[string]any); a["huruf_asli"] != "AG" || a["produk"].(float64) != 3 {
		t.Errorf("aturan tersimpan %v", a)
	}

	// Setting Nama > Pasaran: nama harga pasaran tambahan untuk dropdown "Lainnya" (tanpa kode barcode).
	if code, out := call("POST", "/api/v1/master/pasaran", token, map[string]string{"nama": "Langganan"}); code != 200 {
		t.Fatalf("tambah nama pasaran: %d %v", code, out)
	}
	if code, _ := call("POST", "/api/v1/master/pasaran", token, map[string]string{"nama": "Langganan"}); code == 200 {
		t.Error("nama pasaran dobel diterima")
	}
	_, out = call("GET", "/api/v1/master/pasaran", token, nil)
	if l := out["data"].([]any); len(l) != 1 || l[0].(map[string]any)["nama"] != "Langganan" {
		t.Errorf("daftar nama pasaran = %v", l)
	}
}
