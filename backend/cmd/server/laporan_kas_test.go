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

// Laporan KAS (PDF LAPORAN): saldo awal / pemasukan / pengeluaran / saldo akhir per kategori + penarikan saldo,
// dan detail nota sales bisa dibuka dari Laporan.
func TestLaporanKas(t *testing.T) {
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
	exec(`INSERT INTO stores (id, kode, nama, tipe) VALUES (?, ?, 'Toko Kas', 'pusat')`, toko, "KS"+tag)
	t.Cleanup(func() {
		for _, q := range []string{
			`DELETE FROM penarikan_saldo WHERE store_id = ?`,
			`DELETE FROM pengeluaran WHERE store_id = ?`,
			`DELETE b FROM nota_sales_bayar b JOIN nota_sales n ON n.id = b.nota_sales_id WHERE n.store_id = ?`,
			`DELETE FROM nota_sales WHERE store_id = ?`,
			`DELETE FROM sales WHERE store_id = ?`,
			`DELETE FROM penjualan WHERE store_id = ?`,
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
	uid, uname := u(), "uji_ks_"+u()[:8]
	exec(`INSERT INTO users (id, store_id, nama, username, password, role) VALUES (?, ?, 'Uji Kas', ?, ?, 'admin')`,
		uid, toko, uname, hash)
	exec(`INSERT INTO akses_toko (user_id, store_id, peran) VALUES (?, ?, 'khusus')`, uid, toko)
	exec(`INSERT INTO akses_panel (user_id, store_id, panel) VALUES (?, ?, 'laporan')`, uid, toko)
	code, out := call("POST", "/api/v1/auth/login", "", map[string]string{"username": uname, "password": "rahasia123", "aplikasi": "admin"})
	if code != 200 {
		t.Fatalf("login: %d %v", code, out)
	}
	token := out["data"].(map[string]any)["token"].(string)

	lalu := time.Now().AddDate(0, 0, -5)
	// Sebelum periode: jual cash 50.000, pengeluaran cash 10.000 → saldo awal cash 40.000.
	exec(`INSERT INTO penjualan (id, store_id, no_nota, kasir_id, metode, subtotal, jasa, total, bayar, status, created_at)
		VALUES (?, ?, ?, ?, 'cash', 50000, 0, 50000, 50000, 'lunas', ?)`, u(), toko, "KS1"+tag, uid, lalu)
	exec(`INSERT INTO pengeluaran (id, store_id, keterangan, jumlah, metode, user_id, created_at) VALUES (?, ?, 'Lama', 10000, 'cash', ?, ?)`,
		u(), toko, uid, lalu)
	// Hari ini: jual transfer 70.000 + bon 30.000 (uang muka cash 5.000), pengeluaran TF 4.000, penarikan cash 20.000,
	// bayar nota sales cash 6.000.
	exec(`INSERT INTO penjualan (id, store_id, no_nota, kasir_id, metode, subtotal, jasa, total, bayar, status)
		VALUES (?, ?, ?, ?, 'transfer', 70000, 0, 70000, 70000, 'lunas'), (?, ?, ?, ?, 'bon', 30000, 0, 30000, 5000, 'bon')`,
		u(), toko, "KS2"+tag, uid, u(), toko, "KS3"+tag, uid)
	exec(`INSERT INTO pengeluaran (id, store_id, keterangan, jumlah, metode, user_id) VALUES (?, ?, 'Baru', 4000, 'transfer', ?)`,
		u(), toko, uid)
	exec(`INSERT INTO penarikan_saldo (id, store_id, jumlah, metode, atas_nama, user_id) VALUES (?, ?, 20000, 'cash', 'Pemilik', ?)`,
		u(), toko, uid)
	sales, nota := u(), u()
	exec(`INSERT INTO sales (id, store_id, nama, kode_barcode) VALUES (?, ?, 'Sales Kas', 'SK')`, sales, toko)
	exec(`INSERT INTO nota_sales (id, store_id, sales_id, no_nota, tanggal_masuk, total, sisa) VALUES (?, ?, ?, ?, CURDATE(), 6000, 0)`,
		nota, toko, sales, "NS"+tag)
	exec(`INSERT INTO nota_sales_bayar (id, nota_sales_id, jumlah, metode, user_id) VALUES (?, ?, 6000, 'cash', ?)`, u(), nota, uid)

	hari := time.Now().Format("2006-01-02")
	code, out = call("GET", "/api/v1/laporan?dari="+hari+"&sampai="+hari, token, nil)
	if code != 200 {
		t.Fatalf("laporan: %d %v", code, out)
	}
	kas := out["data"].(map[string]any)["kas"].(map[string]any)
	kanal := func(v any) [3]int64 {
		m := v.(map[string]any)
		return [3]int64{int64(m["cash"].(float64)), int64(m["transfer"].(float64)), int64(m["total"].(float64))}
	}
	cek := func(nama string, got, mau [3]int64) {
		t.Helper()
		if got != mau {
			t.Errorf("%s = %v, mau %v", nama, got, mau)
		}
	}
	cek("saldo awal", kanal(kas["saldo_awal"]), [3]int64{40000, 0, 40000})
	cek("pemasukan", kanal(kas["pemasukan"]), [3]int64{5000, 70000, 75000})
	cek("pengeluaran", kanal(kas["pengeluaran"]), [3]int64{26000, 4000, 30000})
	cek("saldo akhir", kanal(kas["saldo_akhir"]), [3]int64{19000, 66000, 85000})
	baris := func(k string) map[string][3]int64 {
		m := map[string][3]int64{}
		for _, x := range kas[k].([]any) {
			b := x.(map[string]any)
			m[b["kategori"].(string)] = kanal(b)
		}
		return m
	}
	masuk, keluar := baris("masuk"), baris("keluar")
	if len(masuk) != 1 || masuk["Pendapatan Toko"] != [3]int64{5000, 70000, 75000} {
		t.Errorf("rincian masuk: %v", masuk)
	}
	if len(keluar) != 3 || keluar["Pengeluaran Harian"] != [3]int64{0, 4000, 4000} ||
		keluar["Penarikan Saldo"] != [3]int64{20000, 0, 20000} || keluar["Pembayaran Nota Sales"] != [3]int64{6000, 0, 6000} {
		t.Errorf("rincian keluar: %v", keluar)
	}
	if p := kas["penarikan"].([]any); len(p) != 1 || p[0].(map[string]any)["atas_nama"] != "Pemilik" {
		t.Errorf("daftar penarikan: %v", p)
	}

	// Saldo akhir sampai hari ini = saldo kas di Laporan Keuangan Keseluruhan (sumber sama).
	_, out = call("GET", "/api/v1/laporan/keseluruhan", token, nil)
	cek("saldo keseluruhan", kanal(out["data"].(map[string]any)["saldo_kas"]), [3]int64{19000, 66000, 85000})

	// Pembayaran nota sales membawa id nota dan detailnya bisa dibuka dari panel Laporan.
	_, out = call("GET", "/api/v1/laporan?dari="+hari+"&sampai="+hari, token, nil)
	bs := out["data"].(map[string]any)["bayar_sales"].([]any)
	if len(bs) != 1 || bs[0].(map[string]any)["nota_id"] != nota {
		t.Fatalf("bayar_sales: %v", bs)
	}
	if code, out := call("GET", "/api/v1/nota-sales/"+nota, token, nil); code != 200 {
		t.Errorf("detail nota sales dari laporan: %d %v", code, out)
	}
}
