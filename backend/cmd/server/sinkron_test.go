package main

import (
	"bytes"
	"context"
	"database/sql"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/go-sql-driver/mysql"
	"github.com/google/uuid"

	"github.com/rakapos/backend/internal/auth"
	"github.com/rakapos/backend/internal/config"
	"github.com/rakapos/backend/internal/sinkron"
)

// Server lokal: tulis ditolak kecuali login & transaksi harian (Penjualan, Kasir, Bayar Bon, Pengeluaran).
func TestServerLokalHanyaBaca(t *testing.T) {
	gin.SetMode(gin.TestMode)
	t.Setenv("MODE", "lokal")
	r := setupRouter(nil)
	for _, c := range []struct {
		method, path string
		tolak        bool
	}{
		{"POST", "/api/v1/customer", false},
		{"POST", "/api/v1/penjualan/kirim", false},
		{"POST", "/api/v1/order", true},
		{"PUT", "/api/v1/toko", true},
		{"DELETE", "/api/v1/produk/x", true},
		{"GET", "/health", false},
		{"GET", "/api/v1/lokal/status", false},
	} {
		w := httptest.NewRecorder()
		r.ServeHTTP(w, httptest.NewRequest(c.method, c.path, nil))
		if (w.Code == http.StatusForbidden) != c.tolak {
			t.Errorf("%s %s di server lokal: %d", c.method, c.path, w.Code)
		}
	}
}

// Sinkron server online -> database lokal (tiruan) lewat HTTP asli. Butuh MySQL lokal; data uji dihapus di akhir.
func TestSinkronServerLokal(t *testing.T) {
	config.LoadEnv()
	db, err := config.NewDatabase()
	if err != nil {
		t.Skip("MySQL tidak tersedia:", err)
	}
	t.Cleanup(func() { db.Close() })
	gin.SetMode(gin.TestMode)
	sinkron.JedaKomit = 0

	exec := func(d *sql.DB, q string, args ...any) {
		t.Helper()
		if _, err := d.Exec(q, args...); err != nil {
			t.Fatal(err)
		}
	}
	u := func() string { return uuid.NewString() }
	tag := u()[:6]

	// Database lokal tiruan: struktur sama dengan database utama.
	cfg, err := mysql.ParseDSN(os.Getenv("DATABASE_URL"))
	if err != nil {
		t.Fatal(err)
	}
	// Server online memakai koneksi seperti hasil installer (parseTime, tanpa interpolateParams): tanggal terbaca
	// sebagai time.Time dan harus dikirim dalam format MySQL, bukan RFC3339.
	cfgServer := *cfg
	cfgServer.ParseTime, cfgServer.InterpolateParams = true, false
	dbServer, err := sql.Open("mysql", cfgServer.FormatDSN())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { dbServer.Close() })
	ts := httptest.NewServer(setupRouter(dbServer))
	t.Cleanup(ts.Close)

	utama, lokalNama := cfg.DBName, "raka_pos_lokaluji"
	exec(db, "DROP DATABASE IF EXISTS "+lokalNama)
	exec(db, "CREATE DATABASE "+lokalNama+" CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci")
	t.Cleanup(func() { db.Exec("DROP DATABASE IF EXISTS " + lokalNama) })
	rows, err := db.Query(`SELECT TABLE_NAME FROM information_schema.TABLES WHERE TABLE_SCHEMA = ?`, utama)
	if err != nil {
		t.Fatal(err)
	}
	var tabel []string
	for rows.Next() {
		var n string
		rows.Scan(&n)
		tabel = append(tabel, n)
	}
	rows.Close()
	for _, n := range tabel {
		exec(db, "CREATE TABLE "+lokalNama+".`"+n+"` LIKE `"+utama+"`.`"+n+"`")
	}
	cfg.DBName = lokalNama
	lokal, err := sql.Open("mysql", cfg.FormatDSN())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { lokal.Close() })

	// Regional uji: pusat (katalog) + cabang (server lokal ini) + cabang lain.
	kelompok, pusat, cabang, lain := u(), u(), u(), u()
	exec(db, `INSERT INTO kelompok_toko (id, nama) VALUES (?, ?)`, kelompok, "Regional Sinkron "+tag)
	exec(db, `INSERT INTO stores (id, kode, nama, kelompok_id, tipe) VALUES (?, ?, 'Pusat Sinkron', ?, 'pusat'),
		(?, ?, 'Cabang Sinkron', ?, 'cabang'), (?, ?, 'Cabang Lain', ?, 'cabang')`,
		pusat, "PS"+tag, kelompok, cabang, "CS"+tag, kelompok, lain, "CL"+tag, kelompok)
	t.Cleanup(func() {
		for _, q := range []string{
			`DELETE FROM stok_masuk WHERE store_id IN (?, ?, ?)`,
			`DELETE FROM customer WHERE store_id IN (?, ?, ?)`,
			`DELETE FROM users WHERE store_id IN (?, ?, ?)`,
			`DELETE FROM server_lokal WHERE store_id IN (?, ?, ?)`,
			`DELETE FROM riwayat_ubah WHERE store_id IN (?, ?, ?)`,
		} {
			db.Exec(q, pusat, cabang, lain)
		}
		db.Exec(`DELETE pm FROM produk_merk pm JOIN produk p ON p.id = pm.produk_id WHERE p.store_id = ?`, pusat)
		for _, tb := range []string{"produk", "nama_produk", "merk"} {
			db.Exec(`DELETE FROM `+tb+` WHERE store_id = ?`, pusat)
		}
		db.Exec(`DELETE FROM stores WHERE id IN (?, ?, ?)`, cabang, lain, pusat)
		db.Exec(`DELETE FROM kelompok_toko WHERE id = ?`, kelompok)
	})
	np, merk, produk, pm := u(), u(), u(), u()
	exec(db, `INSERT INTO nama_produk (id, store_id, nama, kode_barcode) VALUES (?, ?, 'Kampas Sinkron', 'KS')`, np, pusat)
	exec(db, `INSERT INTO merk (id, store_id, nama, kode_barcode) VALUES (?, ?, 'MerkSinkron', 'MS')`, merk, pusat)
	exec(db, `INSERT INTO produk (id, store_id, nama_produk_id) VALUES (?, ?, ?)`, produk, pusat, np)
	exec(db, `INSERT INTO produk_merk (id, produk_id, merk_id, harga_pasaran) VALUES (?, ?, ?, 50000)`, pm, produk, merk)
	stokCabang, stokLain := u(), u()
	exec(db, `INSERT INTO stok_masuk (id, store_id, produk_merk_id, harga_modal, jumlah, sisa, tanggal_masuk, barcode)
		VALUES (?, ?, ?, 1000, 5, 5, '2026-01-01', 'SC1'), (?, ?, ?, 1000, 9, 9, '2026-01-01', 'SL1')`,
		stokCabang, cabang, pm, stokLain, lain, pm)
	custLain := u()
	exec(db, `INSERT INTO customer (id, store_id, nama, no_member) VALUES (?, ?, 'Customer Lain', ?)`, custLain, lain, "CL"+tag)

	// Admin cabang membuat kunci server lokal; kasir cabang punya akses.
	hash, _ := auth.HashPassword("rahasia123")
	admin, kasir := u(), u()
	exec(db, `INSERT INTO users (id, store_id, nama, username, password, role) VALUES (?, ?, 'Admin Sinkron', ?, ?, 'admin'),
		(?, ?, 'Kasir Sinkron', ?, ?, 'kasir')`, admin, cabang, "uji_sk_admin_"+tag, hash, kasir, cabang, "uji_sk_kasir_"+tag, hash)
	for id, peran := range map[string]string{admin: "admin", kasir: "kasir"} {
		if err := auth.IsiAksesPeran(t.Context(), db, id, cabang, peran); err != nil {
			t.Fatal(err)
		}
	}
	post := func(path, token string, body any) (int, map[string]any) {
		b, _ := json.Marshal(body)
		req, _ := http.NewRequest("POST", ts.URL+path, bytes.NewReader(b))
		req.Header.Set("Content-Type", "application/json")
		if token != "" {
			req.Header.Set("Authorization", "Bearer "+token)
		}
		res, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		defer res.Body.Close()
		var out map[string]any
		json.NewDecoder(res.Body).Decode(&out)
		return res.StatusCode, out
	}
	code, out := post("/api/v1/auth/login", "", map[string]string{"username": "uji_sk_admin_" + tag, "password": "rahasia123", "aplikasi": "admin"})
	if code != 200 {
		t.Fatalf("login admin: %d %v", code, out)
	}
	tAdmin := out["data"].(map[string]any)["token"].(string)
	code, out = post("/api/v1/server-lokal", tAdmin, map[string]string{"nama": "Komputer Kasir Uji"})
	if code != 200 {
		t.Fatalf("buat kunci: %d %v", code, out)
	}
	kunci := out["data"].(map[string]any)["kunci"].(string)
	kunciID := out["data"].(map[string]any)["id"].(string)
	if code, out := post("/api/v1/server-lokal", tAdmin, map[string]string{"nama": "Komputer Kedua"}); code != 409 {
		t.Errorf("kunci server lokal kedua untuk toko yang sama: %d %v", code, out)
	}

	ctx := context.Background()
	if _, err := sinkron.SinkronSekali(ctx, lokal, ts.URL, "RKS-salah", true); err == nil {
		t.Error("kunci salah diterima")
	}
	n, err := sinkron.SinkronSekali(ctx, lokal, ts.URL, kunci, true)
	if err != nil {
		t.Fatalf("sinkron pertama: %v", err)
	}
	if n == 0 {
		t.Fatal("sinkron pertama tidak menyalin apa pun")
	}
	hitung := func(q string, args ...any) int {
		t.Helper()
		var x int
		if err := lokal.QueryRow(q, args...).Scan(&x); err != nil {
			t.Fatal(err)
		}
		return x
	}
	// Hanya data toko ini: stok cabang ini ada, stok & customer cabang lain tidak.
	if hitung(`SELECT COUNT(*) FROM stok_masuk WHERE id = ?`, stokCabang) != 1 {
		t.Error("stok cabang tidak tersalin")
	}
	if hitung(`SELECT COUNT(*) FROM stok_masuk WHERE id = ?`, stokLain) != 0 ||
		hitung(`SELECT COUNT(*) FROM customer WHERE id = ?`, custLain) != 0 {
		t.Error("data cabang lain ikut tersalin")
	}
	if hitung(`SELECT COUNT(*) FROM produk_merk WHERE id = ? AND harga_pasaran = 50000`, pm) != 1 {
		t.Error("katalog pusat tidak tersalin")
	}
	if hitung(`SELECT COUNT(*) FROM users WHERE id = ?`, kasir) != 1 ||
		hitung(`SELECT COUNT(*) FROM akses_panel WHERE user_id = ? AND store_id = ?`, kasir, cabang) != 1 {
		t.Error("akun kasir & aksesnya tidak tersalin (login offline gagal)")
	}

	// Perubahan di server online sampai di lokal: harga berubah, stok dihapus, akses dicabut, customer baru.
	exec(db, `UPDATE produk_merk SET harga_pasaran = 65000 WHERE id = ?`, pm)
	exec(db, `DELETE FROM stok_masuk WHERE id = ?`, stokCabang)
	exec(db, `DELETE FROM akses_toko WHERE user_id = ? AND store_id = ?`, kasir, cabang)
	custBaru := u()
	exec(db, `INSERT INTO customer (id, store_id, nama, no_member) VALUES (?, ?, 'Customer Baru', ?)`, custBaru, cabang, "CB"+tag)
	if _, err := sinkron.SinkronSekali(ctx, lokal, ts.URL, kunci, true); err != nil {
		t.Fatalf("sinkron kedua: %v", err)
	}
	if hitung(`SELECT COUNT(*) FROM produk_merk WHERE id = ? AND harga_pasaran = 65000`, pm) != 1 {
		t.Error("perubahan harga tidak sampai")
	}
	if hitung(`SELECT COUNT(*) FROM stok_masuk WHERE id = ?`, stokCabang) != 0 {
		t.Error("stok yang dihapus di server masih ada di lokal")
	}
	if hitung(`SELECT COUNT(*) FROM akses_panel WHERE user_id = ?`, kasir) != 0 {
		t.Error("akses yang dicabut masih ada di lokal")
	}
	if hitung(`SELECT COUNT(*) FROM customer WHERE id = ?`, custBaru) != 1 {
		t.Error("customer baru tidak sampai")
	}

	// Kunci dicabut: server lokal tidak bisa menarik lagi.
	req, _ := http.NewRequest("DELETE", ts.URL+"/api/v1/server-lokal/"+kunciID, nil)
	req.Header.Set("Authorization", "Bearer "+tAdmin)
	if res, err := http.DefaultClient.Do(req); err != nil || res.StatusCode != 200 {
		t.Fatalf("cabut kunci: %v %v", err, res)
	}
	if _, err := sinkron.SinkronSekali(ctx, lokal, ts.URL, kunci, false); err == nil {
		t.Error("kunci yang dicabut masih bisa sinkron")
	}
}
