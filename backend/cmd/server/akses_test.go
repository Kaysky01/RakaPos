package main

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"

	"github.com/rakapos/backend/internal/auth"
	"github.com/rakapos/backend/internal/config"
	"github.com/rakapos/backend/internal/middleware"
)

// Uji hak akses tiga peran terhadap router asli (butuh MySQL lokal; dilewati kalau tidak ada).
func TestAksesPeran(t *testing.T) {
	config.LoadEnv()
	db, err := config.NewDatabase()
	if err != nil {
		t.Skip("MySQL tidak tersedia:", err)
	}
	defer db.Close()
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

	// Akun uji sementara, dihapus permanen di akhir.
	const store = "00000000-0000-0000-0000-000000000001"
	hash, _ := auth.HashPassword("rahasia123")
	akun := map[string]string{}
	for _, role := range []string{"admin", "kasir", "penjualan"} {
		id := uuid.NewString()
		user := "uji_" + role + "_" + id[:6]
		if _, err := db.Exec(`INSERT INTO users (id, store_id, nama, username, password, role) VALUES (?, ?, ?, ?, ?, ?)`,
			id, store, "Uji "+role, user, hash, role); err != nil {
			t.Fatal(err)
		}
		akun[role] = user
		defer db.Exec(`DELETE FROM users WHERE id = ?`, id)
	}

	login := func(role, aplikasi string) (int, string) {
		code, out := call("POST", "/api/v1/auth/login", "", map[string]string{
			"username": akun[role], "password": "rahasia123", "aplikasi": aplikasi})
		if d, ok := out["data"].(map[string]any); ok {
			return code, d["token"].(string)
		}
		return code, ""
	}

	// Login per aplikasi
	for _, c := range []struct {
		role, app string
		boleh     bool
	}{
		{"admin", "admin", true}, {"admin", "kasir", true}, {"admin", "penjualan", true},
		{"kasir", "kasir", true}, {"kasir", "admin", false}, {"kasir", "penjualan", false},
		{"penjualan", "penjualan", true}, {"penjualan", "admin", false}, {"penjualan", "kasir", false},
	} {
		code, _ := login(c.role, c.app)
		if (code == 200) != c.boleh {
			t.Errorf("login %s ke aplikasi %s: status %d, boleh=%v", c.role, c.app, code, c.boleh)
		}
	}

	tok := map[string]string{}
	for role := range akun {
		_, tok[role] = login(role, role)
	}

	// Matriks akses: status 403 = ditolak peran; selain itu dianggap lolos ke handler.
	cek := []struct {
		method, path            string
		admin, kasir, penjualan bool
	}{
		{"GET", "/api/v1/auth/me", true, true, true},
		{"GET", "/api/v1/toko", true, true, true},
		{"GET", "/api/v1/kelompok-toko", true, false, false},
		{"PUT", "/api/v1/kelompok-toko", true, false, false},
		{"GET", "/api/v1/penjualan/cari?q=a", true, false, true},
		{"POST", "/api/v1/penjualan/kirim", true, false, true},
		{"GET", "/api/v1/tampilan/1", true, false, true},
		{"GET", "/api/v1/kasir/antrian", true, true, false},
		{"POST", "/api/v1/kasir/x/bayar", true, true, false},
		{"GET", "/api/v1/pengeluaran", true, true, false},
		{"GET", "/api/v1/katalog", true, false, false},
		{"PUT", "/api/v1/master/rak/x", true, false, false},
		{"DELETE", "/api/v1/produk/x", true, false, false},
		{"GET", "/api/v1/transaksi", true, false, false},
		{"DELETE", "/api/v1/transaksi/x", true, false, false},
		{"GET", "/api/v1/nota-sales", true, false, false},
		{"POST", "/api/v1/order", true, false, false},
		{"PUT", "/api/v1/toko", true, false, false},
		{"PUT", "/api/v1/toko/komputer", true, false, false},
		{"GET", "/api/v1/toko/logo", true, true, true},
		{"PUT", "/api/v1/toko/logo", true, false, false},
		{"GET", "/api/v1/iklan", true, false, true},
		{"GET", "/api/v1/karyawan/poin", true, false, false},
		{"GET", "/api/v1/setting/barcode", true, false, false},
		{"GET", "/api/v1/master/mobil", true, false, false},
		{"GET", "/api/v1/karyawan/poin/saya", true, false, true},
		{"POST", "/api/v1/iklan", true, false, false},
		{"GET", "/api/v1/akun", true, false, false},
		{"POST", "/api/v1/akun", true, false, false},
		{"POST", "/api/v1/penjualan", true, false, false},
		{"GET", "/api/v1/laporan", true, false, false},
		{"GET", "/api/v1/laporan/keseluruhan", true, false, false},
		{"GET", "/api/v1/pembukuan", true, false, false},
		{"GET", "/api/v1/customer/daftar", true, false, false},
		{"PUT", "/api/v1/customer/x", true, false, false},
		{"DELETE", "/api/v1/customer/x", true, false, false},
		{"GET", "/api/v1/retur-customer", true, false, true},
		{"POST", "/api/v1/retur-customer", true, false, true},
		{"GET", "/api/v1/hutang-customer", true, false, true},
		{"GET", "/api/v1/hutang-customer/x", true, false, true},
		{"POST", "/api/v1/hutang-customer/x/bayar", true, false, true},
		{"POST", "/api/v1/penarikan-saldo", true, false, false},
		{"POST", "/api/v1/pengeluaran-karyawan", true, false, false},
		{"PUT", "/api/v1/karyawan/x/gaji", true, false, false},
	}
	for _, c := range cek {
		for role, boleh := range map[string]bool{"admin": c.admin, "kasir": c.kasir, "penjualan": c.penjualan} {
			code, out := call(c.method, c.path, tok[role], map[string]any{})
			if (code != http.StatusForbidden) != boleh {
				t.Errorf("%s %s sebagai %s: status %d (%v), seharusnya boleh=%v", c.method, c.path, role, code, out["error"], boleh)
			}
		}
	}

	// Tanpa token / token palsu
	if code, _ := call("GET", "/api/v1/toko", "", nil); code != 401 {
		t.Errorf("tanpa token: %d", code)
	}
	if code, _ := call("GET", "/api/v1/toko", tok["kasir"]+"x", nil); code != 401 {
		t.Errorf("token palsu: %d", code)
	}

	// Akun dinonaktifkan: token lama langsung tidak berlaku.
	db.Exec(`UPDATE users SET is_active = 0 WHERE username = ?`, akun["penjualan"])
	if code, _ := call("GET", "/api/v1/toko", tok["penjualan"], nil); code != 401 {
		t.Errorf("akun nonaktif masih bisa akses: %d", code)
	}
	db.Exec(`UPDATE users SET is_active = 1 WHERE username = ?`, akun["penjualan"])

	// Peran diturunkan: langsung kehilangan akses admin.
	db.Exec(`UPDATE users SET role = 'kasir' WHERE username = ?`, akun["admin"])
	if code, _ := call("GET", "/api/v1/katalog", tok["admin"], nil); code != 403 {
		t.Errorf("admin yang diturunkan masih bisa buka katalog: %d", code)
	}
	db.Exec(`UPDATE users SET role = 'admin' WHERE username = ?`, akun["admin"])

	// Kelola akun: username kembar & password pendek ditolak.
	if code, _ := call("POST", "/api/v1/akun", tok["admin"], map[string]any{
		"nama": "X", "username": akun["kasir"], "role": "kasir", "password": "rahasia123"}); code != 409 {
		t.Errorf("username kembar: %d", code)
	}
	if code, _ := call("POST", "/api/v1/akun", tok["admin"], map[string]any{
		"nama": "X", "username": "uji_pendek", "role": "kasir", "password": "123"}); code != 400 {
		t.Errorf("password pendek: %d", code)
	}
	if code, _ := call("POST", "/api/v1/akun", tok["admin"], map[string]any{
		"nama": "X", "username": "uji_peran", "role": "owner", "password": "rahasia123"}); code != 400 {
		t.Errorf("peran tidak dikenal: %d", code)
	}

	// Kunci login setelah 5 kali salah.
	var code int
	for i := 0; i < 6; i++ {
		code, _ = call("POST", "/api/v1/auth/login", "", map[string]string{"username": akun["kasir"], "password": "salah"})
	}
	if code != http.StatusTooManyRequests {
		t.Errorf("login tidak terkunci setelah 6x salah: %d", code)
	}
}

// Setiap entri izin harus menunjuk route yang benar-benar ada (salah ketik = peran terkunci diam-diam).
func TestIzinMenunjukRouteAda(t *testing.T) {
	gin.SetMode(gin.TestMode)
	r := setupRouter(nil)
	ada := map[string]bool{}
	for _, rt := range r.Routes() {
		ada[rt.Method+" "+rt.Path] = true
	}
	for _, k := range middleware.IzinKeys() {
		if !ada[k] {
			t.Errorf("izin untuk route yang tidak ada: %s", k)
		}
		if !strings.HasPrefix(strings.SplitN(k, " ", 2)[1], "/api/v1/") {
			t.Errorf("format kunci izin salah: %s", k)
		}
	}
}
