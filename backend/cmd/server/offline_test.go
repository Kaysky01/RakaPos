package main

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"

	"github.com/rakapos/backend/internal/auth"
	"github.com/rakapos/backend/internal/config"
	"github.com/rakapos/backend/internal/middleware"
	"github.com/rakapos/backend/internal/sinkron"
)

// Route yang boleh ditulis di server lokal harus benar-benar ada.
func TestRuteOfflineAda(t *testing.T) {
	gin.SetMode(gin.TestMode)
	r := setupRouter(nil)
	ada := map[string]bool{}
	for _, rt := range r.Routes() {
		ada[rt.Method+" "+rt.Path] = true
	}
	for k := range middleware.RuteOffline() {
		if !ada[k] {
			t.Errorf("rute offline tidak ada: %s", k)
		}
	}
}

// Server lokal saat offline: transaksi harian jalan & masuk antrian; yang lain ditolak. Butuh MySQL lokal.
func TestTransaksiOffline(t *testing.T) {
	config.LoadEnv()
	db, err := config.NewDatabase()
	if err != nil {
		t.Skip("MySQL tidak tersedia:", err)
	}
	t.Cleanup(func() { db.Close() })
	var sisaAntrian int
	db.QueryRow(`SELECT COUNT(*) FROM antrian_offline`).Scan(&sisaAntrian)
	if sisaAntrian > 0 {
		t.Skip("database ini punya antrian offline sungguhan; tes dilewati supaya tidak mengganggu")
	}
	gin.SetMode(gin.TestMode)
	t.Setenv("MODE", "lokal")
	r := setupRouter(db)
	call := func(method, path, token string, body any) (int, map[string]any) {
		var buf bytes.Buffer
		if body != nil {
			_ = json.NewEncoder(&buf).Encode(body)
		}
		req := httptest.NewRequest(method, path, &buf)
		req.Header.Set("Content-Type", "application/json")
		req.Header.Set("X-Perangkat", "KASIR-UJI · Penjualan")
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
	exec(`INSERT INTO stores (id, kode, nama, tipe) VALUES (?, ?, 'Toko Offline Uji', 'pusat')`, toko, "OF"+tag)
	t.Cleanup(func() {
		for _, q := range []string{
			`DELETE FROM antrian_offline WHERE store_id = ?`,
			`DELETE s FROM penjualan_item_stok s JOIN penjualan_item i ON i.id = s.item_id JOIN penjualan p ON p.id = i.penjualan_id WHERE p.store_id = ?`,
			`DELETE i FROM penjualan_item i JOIN penjualan p ON p.id = i.penjualan_id WHERE p.store_id = ?`,
			`DELETE FROM penjualan WHERE store_id = ?`,
			`DELETE FROM pengeluaran WHERE store_id = ?`,
			`DELETE FROM stok_masuk WHERE store_id = ?`,
			`DELETE pm FROM produk_merk pm JOIN produk p ON p.id = pm.produk_id WHERE p.store_id = ?`,
			`DELETE FROM produk WHERE store_id = ?`,
			`DELETE FROM nama_produk WHERE store_id = ?`,
			`DELETE FROM merk WHERE store_id = ?`,
			`DELETE FROM users WHERE store_id = ?`,
			`DELETE FROM stores WHERE id = ?`,
		} {
			db.Exec(q, toko)
		}
	})
	np, merk, produk, pm := u(), u(), u(), u()
	exec(`INSERT INTO nama_produk (id, store_id, nama, kode_barcode) VALUES (?, ?, 'Busi Offline', 'BO')`, np, toko)
	exec(`INSERT INTO merk (id, store_id, nama, kode_barcode) VALUES (?, ?, 'MerkOff', 'MO')`, merk, toko)
	exec(`INSERT INTO produk (id, store_id, nama_produk_id) VALUES (?, ?, ?)`, produk, toko, np)
	exec(`INSERT INTO produk_merk (id, produk_id, merk_id, harga_pasaran) VALUES (?, ?, ?, 5000)`, pm, produk, merk)
	exec(`INSERT INTO stok_masuk (id, store_id, produk_merk_id, harga_modal, jumlah, sisa, tanggal_masuk, barcode)
		VALUES (?, ?, ?, 3000, 5, 5, '2026-01-01', 'BO1')`, u(), toko, pm)

	hash, _ := auth.HashPassword("rahasia123")
	user := u()
	exec(`INSERT INTO users (id, store_id, nama, username, password, role) VALUES (?, ?, 'Karyawan Offline', ?, ?, 'penjualan')`,
		user, toko, "uji_off_"+tag, hash)
	exec(`INSERT INTO akses_toko (user_id, store_id, peran) VALUES (?, ?, 'khusus')`, user, toko)
	exec(`INSERT INTO akses_panel (user_id, store_id, panel) VALUES (?, ?, 'penjualan'), (?, ?, 'kasir')`, user, toko, user, toko)
	code, out := call("POST", "/api/v1/auth/login", "", map[string]string{"username": "uji_off_" + tag, "password": "rahasia123", "aplikasi": "penjualan"})
	if code != 200 {
		t.Fatalf("login di server lokal: %d %v", code, out)
	}
	tok := out["data"].(map[string]any)["token"].(string)

	// Kirim nota saat offline: nomor berawalan L, tercatat di antrian lengkap dengan user & komputer.
	code, out = call("POST", "/api/v1/penjualan/kirim", tok, map[string]any{
		"metode": "cash", "terminal": "1", "idem_key": "off-" + tag,
		"items": []map[string]any{{"produk_merk_id": pm, "qty": 1, "harga_satuan": 5000}}})
	if code != 200 {
		t.Fatalf("kirim nota offline: %d %v", code, out)
	}
	if no := out["data"].(map[string]any)["no_nota"].(string); !strings.HasPrefix(no, "L") {
		t.Errorf("nomor nota offline tanpa awalan L: %s", no)
	}
	// Pengeluaran kasir saat offline juga masuk antrian.
	if code, out := call("POST", "/api/v1/pengeluaran", tok, map[string]any{"keterangan": "Beli es", "jumlah": 10000, "metode": "cash"}); code != 200 {
		t.Fatalf("pengeluaran offline: %d %v", code, out)
	}
	// Selain transaksi harian ditolak saat offline.
	if code, out := call("POST", "/api/v1/order", tok, map[string]any{}); code != 403 || !strings.Contains(out["error"].(string), "offline") {
		t.Errorf("order saat offline: %d %v", code, out)
	}

	rows, err := db.Query(`SELECT rute, user_nama, perangkat, respons FROM antrian_offline WHERE store_id = ? ORDER BY id`, toko)
	if err != nil {
		t.Fatal(err)
	}
	var rute []string
	for rows.Next() {
		var r, nama, perangkat, respons string
		rows.Scan(&r, &nama, &perangkat, &respons)
		rute = append(rute, r)
		if nama != "Karyawan Offline" || perangkat != "KASIR-UJI · Penjualan" || !strings.Contains(respons, `"data"`) {
			t.Errorf("isi antrian kurang: %s %q %q %s", r, nama, perangkat, respons)
		}
	}
	rows.Close()
	if strings.Join(rute, ",") != "POST /api/v1/penjualan/kirim,POST /api/v1/pengeluaran" {
		t.Errorf("antrian offline: %v", rute)
	}

	// Server online belum terjangkau: sinkron gagal tanpa menyentuh apa pun, antrian offline tetap utuh.
	// (Urutan kirim antrian dulu baru tarik data diuji di TestSinkronBalik.)
	if _, err := sinkron.SinkronSekali(context.Background(), db, "http://127.0.0.1:1", "RKS-x", false); err == nil {
		t.Error("sinkron berhasil padahal server online tidak terjangkau")
	}
	var belum int
	db.QueryRow(`SELECT COUNT(*) FROM antrian_offline WHERE store_id = ? AND terkirim_at IS NULL`, toko).Scan(&belum)
	if belum != 2 {
		t.Errorf("antrian offline berubah saat server online tidak terjangkau: %d belum terkirim, mau 2", belum)
	}
}
