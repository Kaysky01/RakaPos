package main

import (
	"bytes"
	"encoding/json"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"

	"github.com/rakapos/backend/internal/auth"
	"github.com/rakapos/backend/internal/config"
)

// Pengaturan Toko (PDF hal. 74) "Kelompokkan daftar pelanggan": pisah = tiap toko daftar sendiri; gabung = pusat
// & cabang satu regional berbagi pelanggan, no member dibuat unik se-regional, batas bon menghitung hutang
// pelanggan di semua toko.
func TestPelangganGabung(t *testing.T) {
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

	kelompok, pusat, cabang := u(), u(), u()
	exec(`INSERT INTO kelompok_toko (id, nama) VALUES (?, ?)`, kelompok, "Regional PG "+tag)
	exec(`INSERT INTO stores (id, kode, nama, kelompok_id, tipe) VALUES (?, ?, 'Pusat PG', ?, 'pusat')`, pusat, "PG"+tag, kelompok)
	exec(`INSERT INTO stores (id, kode, nama, kelompok_id, tipe) VALUES (?, ?, 'Cabang PG', ?, 'cabang')`, cabang, "CG"+tag, kelompok)
	t.Cleanup(func() {
		for _, toko := range []string{pusat, cabang} {
			for _, q := range []string{
				`DELETE s FROM penjualan_item_stok s JOIN penjualan_item i ON i.id = s.item_id JOIN penjualan p ON p.id = i.penjualan_id WHERE p.store_id = ?`,
				`DELETE i FROM penjualan_item i JOIN penjualan p ON p.id = i.penjualan_id WHERE p.store_id = ?`,
				`DELETE FROM penjualan WHERE store_id = ?`,
				`DELETE FROM customer WHERE store_id = ?`,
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
		}
		db.Exec(`DELETE FROM riwayat_ubah WHERE baris_id = ?`, kelompok)
		db.Exec(`DELETE FROM stores WHERE id IN (?, ?)`, cabang, pusat)
		db.Exec(`DELETE FROM kelompok_toko WHERE id = ?`, kelompok)
	})
	np, merk, produk, pm := u(), u(), u(), u()
	exec(`INSERT INTO nama_produk (id, store_id, nama, kode_barcode) VALUES (?, ?, 'Busi PG', 'BP')`, np, pusat)
	exec(`INSERT INTO merk (id, store_id, nama, kode_barcode) VALUES (?, ?, 'MerkPG', 'MP')`, merk, pusat)
	exec(`INSERT INTO produk (id, store_id, nama_produk_id) VALUES (?, ?, ?)`, produk, pusat, np)
	exec(`INSERT INTO produk_merk (id, produk_id, merk_id, harga_pasaran) VALUES (?, ?, ?, 10000)`, pm, produk, merk)
	exec(`INSERT INTO stok_masuk (id, store_id, produk_merk_id, harga_modal, jumlah, sisa, tanggal_masuk, barcode)
		VALUES (?, ?, ?, 5000, 5, 5, '2026-01-01', ?)`, u(), cabang, pm, "BP"+tag)

	// Pelanggan pusat (punya hutang 45.000 di pusat) dan pelanggan cabang dengan no member yang sama.
	custPusat, custCabang := u(), u()
	member := "9" + tag[:5]
	exec(`INSERT INTO customer (id, store_id, nama, no_member, created_at) VALUES (?, ?, 'Budi Pusat', ?, NOW() - INTERVAL 1 DAY)`, custPusat, pusat, member)
	exec(`INSERT INTO customer (id, store_id, nama, no_member) VALUES (?, ?, 'Ani Cabang', ?)`, custCabang, cabang, member)

	hash, _ := auth.HashPassword("rahasia123")
	login := func(toko, panel, role, app string, pemilik bool) (string, string) {
		t.Helper()
		id, uname := u(), "uji_pg_"+u()[:8]
		exec(`INSERT INTO users (id, store_id, nama, username, password, role, pemilik) VALUES (?, ?, ?, ?, ?, ?, ?)`,
			id, toko, "Uji "+panel, uname, hash, role, pemilik)
		exec(`INSERT INTO akses_toko (user_id, store_id, peran) VALUES (?, ?, 'khusus')`, id, toko)
		exec(`INSERT INTO akses_panel (user_id, store_id, panel) VALUES (?, ?, ?)`, id, toko, panel)
		code, out := call("POST", "/api/v1/auth/login", "", map[string]string{"username": uname, "password": "rahasia123", "aplikasi": app})
		if code != 200 {
			t.Fatalf("login %s: %d %v", panel, code, out)
		}
		return out["data"].(map[string]any)["token"].(string), id
	}
	pemilik, _ := login(pusat, "pengaturan", "admin", "admin", true)
	penjual, penjualID := login(cabang, "penjualan", "penjualan", "penjualan", false)
	adminPusat, _ := login(pusat, "pengaturan", "admin", "admin", false)
	exec(`INSERT INTO penjualan (id, store_id, no_nota, kasir_id, customer_id, metode, subtotal, jasa, total, bayar, status, sisa_hutang)
		VALUES (?, ?, ?, ?, ?, 'bon', 45000, 0, 45000, 0, 'bon', 45000)`, u(), pusat, "PGB"+tag, penjualID, custPusat)

	nama := func(token, path string) []string {
		t.Helper()
		code, out := call("GET", path, token, nil)
		if code != 200 {
			t.Fatalf("GET %s: %d %v", path, code, out)
		}
		var n []string
		for _, x := range out["data"].([]any) {
			n = append(n, x.(map[string]any)["nama"].(string))
		}
		return n
	}
	jualBon := func(cust string) (int, map[string]any) {
		return call("POST", "/api/v1/penjualan/kirim", penjual, map[string]any{
			"metode": "bon", "bon_hari": 7, "customer_id": cust, "terminal": "1", "idem_key": "pg-" + u(),
			"items": []map[string]any{{"produk_merk_id": pm, "qty": 1, "harga_satuan": 10000}}})
	}

	// Pisah (bawaan): cabang hanya melihat pelanggannya sendiri dan tidak bisa memakai pelanggan pusat.
	if got := nama(penjual, "/api/v1/customer?q=PG"); len(got) != 0 {
		t.Fatalf("q=PG mestinya kosong: %v", got)
	}
	if got := strings.Join(nama(penjual, "/api/v1/customer?q="+member), ","); got != "Ani Cabang" {
		t.Fatalf("customer cabang (pisah) = %q", got)
	}
	if code, out := jualBon(custPusat); code != 400 || !strings.Contains(out["error"].(string), "Customer tidak ditemukan") {
		t.Fatalf("bon pelanggan pusat di cabang (pisah): %d %v", code, out)
	}

	// Hanya pemilik yang bisa mengubah; admin pusat ditolak.
	if code, _ := call("PUT", "/api/v1/kelola-toko/regional/"+kelompok, adminPusat, map[string]any{"pelanggan_gabung": true}); code != 403 {
		t.Fatalf("admin non-pemilik ubah regional: mau 403, dapat %d", code)
	}
	code, out := call("PUT", "/api/v1/kelola-toko/regional/"+kelompok, pemilik, map[string]any{"pelanggan_gabung": true})
	if code != 200 {
		t.Fatalf("gabung: %d %v", code, out)
	}
	if n := out["data"].(map[string]any)["no_member_baru"].(float64); n != 1 {
		t.Fatalf("no_member_baru = %v, mau 1", n)
	}
	// Yang lebih lama (Budi, pusat) tetap; Ani (cabang) dapat nomor baru.
	var mBudi, mAni string
	db.QueryRow(`SELECT no_member FROM customer WHERE id = ?`, custPusat).Scan(&mBudi)
	db.QueryRow(`SELECT no_member FROM customer WHERE id = ?`, custCabang).Scan(&mAni)
	if mBudi != member || mAni == member || len(mAni) != 6 {
		t.Fatalf("no member setelah gabung: budi %s ani %s (awal %s)", mBudi, mAni, member)
	}
	code, out = call("GET", "/api/v1/kelola-toko", pemilik, nil)
	if code != 200 {
		t.Fatalf("kelola-toko: %d", code)
	}
	for _, x := range out["data"].([]any) {
		if m := x.(map[string]any); m["id"] == cabang && m["pelanggan_gabung"] != true {
			t.Fatalf("kelola-toko pelanggan_gabung cabang = %v", m["pelanggan_gabung"])
		}
	}

	// Gabung: cabang melihat pelanggan pusat, daftar customer ikut, dan bisa bon atas namanya.
	if got := strings.Join(nama(penjual, "/api/v1/customer?q="+member), ","); got != "Budi Pusat" {
		t.Fatalf("cari no member pusat dari cabang = %q", got)
	}
	exec(`UPDATE stores SET batas_bon = 50000 WHERE id = ?`, cabang)
	// Hutang 45.000 di pusat + bon 10.000 di cabang melewati batas bon cabang 50.000.
	if code, out := jualBon(custPusat); code != 400 || !strings.Contains(out["error"].(string), "Bon ditolak") {
		t.Fatalf("batas bon lintas toko: %d %v", code, out)
	}
	exec(`UPDATE stores SET batas_bon = 0 WHERE id = ?`, cabang)
	if code, out := jualBon(custPusat); code != 200 {
		t.Fatalf("bon pelanggan pusat di cabang (gabung): %d %v", code, out)
	}
	// Pelanggan baru dari cabang tidak memakai no member yang sudah ada se-regional.
	code, out = call("POST", "/api/v1/customer", penjual, map[string]any{"nama": "Citra Baru"})
	if code != 200 {
		t.Fatalf("tambah customer: %d %v", code, out)
	}

	// Pisah lagi: kembali seperti semula.
	if code, out := call("PUT", "/api/v1/kelola-toko/regional/"+kelompok, pemilik, map[string]any{"pelanggan_gabung": false}); code != 200 {
		t.Fatalf("pisah: %d %v", code, out)
	}
	if got := nama(penjual, "/api/v1/customer?q="+mBudi); len(got) != 0 {
		t.Fatalf("setelah pisah cabang masih melihat pelanggan pusat: %v", got)
	}
}
