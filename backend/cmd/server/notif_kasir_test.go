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

// Notifikasi Bayar Sales / Hutang Customer di layar kasir (PDF hal. 4-5) + kasir membayar nota sales.
func TestNotifKasir(t *testing.T) {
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
	exec(`INSERT INTO stores (id, kode, nama, tipe) VALUES (?, ?, 'Toko Notif', 'pusat')`, toko, "NK"+tag)
	t.Cleanup(func() {
		for _, q := range []string{
			`DELETE b FROM nota_sales_bayar b JOIN nota_sales n ON n.id = b.nota_sales_id WHERE n.store_id = ?`,
			`DELETE FROM nota_sales WHERE store_id = ?`,
			`DELETE FROM sales WHERE store_id = ?`,
			`DELETE FROM penjualan WHERE store_id = ?`,
			`DELETE FROM customer WHERE store_id = ?`,
			`DELETE FROM riwayat_ubah WHERE store_id = ?`,
			`DELETE FROM akses_panel WHERE store_id = ?`,
			`DELETE FROM akses_toko WHERE store_id = ?`,
			`DELETE FROM login_log WHERE store_id = ?`,
			`DELETE FROM users WHERE store_id = ?`,
		} {
			db.Exec(q, toko)
		}
		db.Exec(`DELETE FROM stores WHERE id = ?`, toko)
	})

	hash, _ := auth.HashPassword("rahasia123")
	login := func(panel, app string) (string, string) {
		t.Helper()
		id, uname := u(), "uji_nk_"+u()[:8]
		exec(`INSERT INTO users (id, store_id, nama, username, password, role) VALUES (?, ?, ?, ?, ?, ?)`,
			id, toko, "Uji "+panel, uname, hash, app)
		exec(`INSERT INTO akses_toko (user_id, store_id, peran) VALUES (?, ?, 'khusus')`, id, toko)
		exec(`INSERT INTO akses_panel (user_id, store_id, panel) VALUES (?, ?, ?)`, id, toko, panel)
		code, out := call("POST", "/api/v1/auth/login", "", map[string]string{"username": uname, "password": "rahasia123", "aplikasi": app})
		if code != 200 {
			t.Fatalf("login %s: %d %v", panel, code, out)
		}
		return out["data"].(map[string]any)["token"].(string), id
	}
	kasir, kasirID := login("kasir", "kasir")
	penjual, _ := login("penjualan", "penjualan")

	// Nota sales: lewat tempo, jatuh tempo 2 hari lagi (tampil), 10 hari lagi (tidak), lunas (tidak).
	sales, nLewat, nDekat := u(), u(), u()
	exec(`INSERT INTO sales (id, store_id, nama, kode_barcode) VALUES (?, ?, 'Sales Notif', 'SN')`, sales, toko)
	exec(`INSERT INTO nota_sales (id, store_id, sales_id, no_nota, tanggal_masuk, jatuh_tempo, total, sisa) VALUES
		(?, ?, ?, 'NS-1', CURDATE() - INTERVAL 40 DAY, CURDATE() - INTERVAL 1 DAY, 100000, 60000),
		(?, ?, ?, 'NS-2', CURDATE() - INTERVAL 28 DAY, CURDATE() + INTERVAL 2 DAY, 50000, 50000),
		(?, ?, ?, 'NS-3', CURDATE(), CURDATE() + INTERVAL 10 DAY, 70000, 70000),
		(?, ?, ?, 'NS-4', CURDATE() - INTERVAL 40 DAY, CURDATE() - INTERVAL 5 DAY, 30000, 0)`,
		nLewat, toko, sales, nDekat, toko, sales, u(), toko, sales, u(), toko, sales)
	// Bon customer: 2 nota lewat tempo (digabung), 1 belum jatuh tempo.
	cust := u()
	exec(`INSERT INTO customer (id, store_id, nama, no_member) VALUES (?, ?, 'Budi Notif', ?)`, cust, toko, "8"+tag[:5])
	exec(`INSERT INTO penjualan (id, store_id, no_nota, kasir_id, customer_id, metode, jatuh_tempo, subtotal, jasa, total, bayar, status, sisa_hutang) VALUES
		(?, ?, ?, ?, ?, 'bon', CURDATE() - INTERVAL 3 DAY, 20000, 0, 20000, 0, 'bon', 20000),
		(?, ?, ?, ?, ?, 'bon', CURDATE(), 15000, 0, 15000, 0, 'bon', 15000),
		(?, ?, ?, ?, ?, 'bon', CURDATE() + INTERVAL 5 DAY, 9000, 0, 9000, 0, 'bon', 9000)`,
		u(), toko, "NKA"+tag, kasirID, cust, u(), toko, "NKB"+tag, kasirID, cust, u(), toko, "NKC"+tag, kasirID, cust)

	if code, _ := call("GET", "/api/v1/kasir/notifikasi", penjual, nil); code != 403 {
		t.Errorf("penjualan membuka notifikasi kasir: %d", code)
	}
	code, out := call("GET", "/api/v1/kasir/notifikasi", kasir, nil)
	if code != 200 {
		t.Fatalf("notifikasi: %d %v", code, out)
	}
	d := out["data"].(map[string]any)
	if s := d["sales"].([]any); len(s) != 2 || d["total_sales"].(float64) != 110000 ||
		s[0].(map[string]any)["no_nota"] != "NS-1" || s[0].(map[string]any)["sisa_hari"].(float64) != -1 {
		t.Errorf("notif sales: %v / %v", d["sales"], d["total_sales"])
	}
	if c := d["customer"].([]any); len(c) != 1 || c[0].(map[string]any)["jumlah_nota"].(float64) != 2 ||
		d["total_customer"].(float64) != 35000 {
		t.Errorf("notif customer: %v / %v", d["customer"], d["total_customer"])
	}

	// Kasir boleh membayar nota sales: lunas → hilang dari notifikasi.
	if code, out := call("POST", "/api/v1/nota-sales/"+nLewat+"/bayar", kasir, map[string]any{"jumlah": 60000, "metode": "cash"}); code != 200 {
		t.Fatalf("kasir bayar nota sales: %d %v", code, out)
	}
	_, out = call("GET", "/api/v1/kasir/notifikasi", kasir, nil)
	if s := out["data"].(map[string]any)["sales"].([]any); len(s) != 1 || s[0].(map[string]any)["id"] != nDekat {
		t.Errorf("setelah bayar: %v", s)
	}
	if code, _ := call("GET", "/api/v1/nota-sales", kasir, nil); code != 403 {
		t.Errorf("kasir membuka daftar nota sales penuh: %d", code)
	}
}
