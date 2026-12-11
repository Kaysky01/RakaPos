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

// Antar Toko "Orderan dalam proses" (PDF hal. 66-67): import/scan, tambah manual, laba massal, edit, kirim.
func TestOrderanProses(t *testing.T) {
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
	exec(`INSERT INTO kelompok_toko (id, nama) VALUES (?, ?)`, kelompok, "Regional OP "+tag)
	exec(`INSERT INTO stores (id, kode, nama, kelompok_id, tipe) VALUES (?, ?, 'Pusat OP', ?, 'pusat')`, pusat, "PO"+tag, kelompok)
	exec(`INSERT INTO stores (id, kode, nama, kelompok_id, tipe) VALUES (?, ?, 'Cabang OP', ?, 'cabang')`, cabang, "CO"+tag, kelompok)
	t.Cleanup(func() {
		for _, q := range []string{
			`DELETE FROM kirim_draft WHERE store_id = ?`,
			`DELETE FROM laba_massal WHERE store_id = ?`,
			`DELETE i FROM kirim_toko_item i JOIN kirim_toko k ON k.id = i.kirim_id WHERE k.dari_store_id = ?`,
			`DELETE FROM kirim_toko WHERE dari_store_id = ?`,
			`DELETE FROM stok_masuk WHERE store_id IN (?, '` + cabang + `')`,
		} {
			db.Exec(q, pusat)
		}
		db.Exec(`DELETE FROM users WHERE store_id IN (?, ?)`, pusat, cabang)
		db.Exec(`DELETE pm FROM produk_merk pm JOIN produk p ON p.id = pm.produk_id WHERE p.store_id = ?`, pusat)
		for _, tb := range []string{"produk", "nama_produk", "merk", "sales", "aturan_barcode"} {
			db.Exec(`DELETE FROM `+tb+` WHERE store_id = ?`, pusat)
		}
		db.Exec(`DELETE FROM stores WHERE id IN (?, ?)`, cabang, pusat)
		db.Exec(`DELETE FROM kelompok_toko WHERE id = ?`, kelompok)
	})

	// Barang 1: 3 @1000 (lama) + 4 @1500. Barang 2: 5 @8000.
	sales, np, np2, merk, produk, produk2, pm, pm2 := u(), u(), u(), u(), u(), u(), u(), u()
	exec(`INSERT INTO sales (id, store_id, nama, kode_barcode) VALUES (?, ?, 'Sales OP', 'SO')`, sales, pusat)
	exec(`INSERT INTO nama_produk (id, store_id, nama, kode_barcode) VALUES (?, ?, 'Kampas OP', 'KO'), (?, ?, 'Busi OP', 'BO')`,
		np, pusat, np2, pusat)
	exec(`INSERT INTO merk (id, store_id, nama, kode_barcode) VALUES (?, ?, 'MerkOP', 'MO')`, merk, pusat)
	exec(`INSERT INTO produk (id, store_id, nama_produk_id) VALUES (?, ?, ?), (?, ?, ?)`, produk, pusat, np, produk2, pusat, np2)
	exec(`INSERT INTO produk_merk (id, produk_id, merk_id, stok_ideal) VALUES (?, ?, ?, 10), (?, ?, ?, 0)`,
		pm, produk, merk, pm2, produk2, merk)
	bc1, bc2, bc3 := "OPL"+tag, "OPB"+tag, "OPZ"+tag
	exec(`INSERT INTO stok_masuk (id, store_id, produk_merk_id, sales_id, harga_modal, jumlah, sisa, tanggal_masuk, barcode)
		VALUES (?, ?, ?, ?, 1000, 3, 3, '2026-01-01', ?), (?, ?, ?, ?, 1500, 4, 4, '2026-02-01', ?),
		       (?, ?, ?, ?, 8000, 5, 5, '2026-01-05', ?)`,
		u(), pusat, pm, sales, bc1, u(), pusat, pm, sales, bc2, u(), pusat, pm2, sales, bc3)

	hash, _ := auth.HashPassword("rahasia123")
	login := func(store, nama string) string {
		id := u()
		user := "uji_op_" + nama + "_" + tag
		exec(`INSERT INTO users (id, store_id, nama, username, password, role) VALUES (?, ?, ?, ?, ?, 'admin')`, id, store, nama, user, hash)
		if err := auth.IsiAksesPeran(t.Context(), db, id, store, auth.RoleAdmin); err != nil {
			t.Fatal(err)
		}
		code, out := call("POST", "/api/v1/auth/login", "", map[string]string{"username": user, "password": "rahasia123", "aplikasi": "admin"})
		if code != 200 {
			t.Fatalf("login %s: %d %v", nama, code, out)
		}
		return out["data"].(map[string]any)["token"].(string)
	}
	tPusat, tCabang := login(pusat, "pusat"), login(cabang, "cabang")
	data := func(out map[string]any) map[string]any { return out["data"].(map[string]any) }
	baris := func(v any) map[string]map[string]any {
		m := map[string]map[string]any{}
		for _, x := range v.([]any) {
			it := x.(map[string]any)
			m[it["produk_merk_id"].(string)] = it
		}
		return m
	}
	n := func(v any) int64 { return int64(v.(float64)) }

	if code, _ := call("GET", "/api/v1/antar-toko/draft?ke="+pusat, tCabang, nil); code != 403 {
		t.Errorf("cabang membuka orderan dalam proses: %d", code)
	}

	// Import / scan: kode sama dijumlahkan, kode tak dikenal dilaporkan, sisanya tetap masuk.
	code, out := call("POST", "/api/v1/antar-toko/draft/import", tPusat, map[string]any{"ke_store_id": cabang,
		"baris": []map[string]any{{"kode": bc1, "qty": 1}, {"kode": bc2, "qty": 1}, {"kode": "TIDAKADA" + tag, "qty": 1},
			{"kode": bc3, "qty": 2}}})
	if code != 200 {
		t.Fatalf("import: %d %v", code, out)
	}
	if n(data(out)["masuk"]) != 3 || len(data(out)["gagal"].([]any)) != 1 {
		t.Errorf("hasil import: %v", data(out))
	}
	// Tambah manual menambah jumlah (bukan mengganti): barang 1 jadi 4.
	code, out = call("POST", "/api/v1/antar-toko/draft", tPusat, map[string]any{"ke_store_id": cabang,
		"items": []map[string]any{{"produk_merk_id": pm, "qty": 2}}})
	if code != 200 {
		t.Fatalf("tambah manual: %d %v", code, out)
	}
	m := baris(out["data"])
	if n(m[pm]["qty"]) != 4 || n(m[pm]["total_modal"]) != 4500 || n(m[pm]["stok_ideal"]) != 10 || n(m[pm2]["qty"]) != 2 {
		t.Errorf("draft setelah tambah: %v", m)
	}
	if code, out := call("GET", "/api/v1/antar-toko/barang?kode="+bc2, tPusat, nil); code != 200 || data(out)["produk_merk_id"] != pm {
		t.Errorf("cari kode scan: %d %v", code, out)
	}

	// Laba massal: modal < 5.000 → +200, 5.000-10.000 → 5%.
	aturan := []map[string]any{{"dari": 0, "sampai": 5000, "laba": 200}, {"dari": 5000, "sampai": 10000, "persen": 5}}
	code, out = call("POST", "/api/v1/antar-toko/draft/laba", tPusat, map[string]any{"ke_store_id": cabang, "aturan": aturan})
	if code != 200 || n(data(out)["diubah"]) != 2 {
		t.Fatalf("laba massal: %d %v", code, out)
	}
	m = baris(data(out)["items"])
	if n(m[pm]["total_jual"]) != 5300 || n(m[pm2]["total_jual"]) != 16800 {
		t.Errorf("jual setelah laba massal: %v / %v", m[pm]["total_jual"], m[pm2]["total_jual"])
	}
	if code, _ := call("POST", "/api/v1/antar-toko/draft/laba", tPusat, map[string]any{"ke_store_id": cabang,
		"aturan": []map[string]any{{"dari": 5000, "sampai": 100, "laba": 1}}}); code != 400 {
		t.Errorf("rentang terbalik diterima: %d", code)
	}

	// Settingan tersimpan: nama sama ditimpa.
	call("PUT", "/api/v1/antar-toko/laba-massal", tPusat, map[string]any{"nama": "Settingan A", "aturan": aturan})
	code, out = call("PUT", "/api/v1/antar-toko/laba-massal", tPusat, map[string]any{"nama": "Settingan A",
		"aturan": aturan[:1]})
	if list := out["data"].([]any); code != 200 || len(list) != 1 || len(list[0].(map[string]any)["aturan"].([]any)) != 1 {
		t.Fatalf("simpan settingan: %d %v", code, out)
	}
	lmID := out["data"].([]any)[0].(map[string]any)["id"].(string)
	if code, out := call("DELETE", "/api/v1/antar-toko/laba-massal/"+lmID, tPusat, nil); code != 200 || len(out["data"].([]any)) != 0 {
		t.Errorf("hapus settingan: %d %v", code, out)
	}

	// Edit & hapus: hanya baris milik toko sendiri.
	id2 := m[pm2]["id"].(string)
	if code, _ := call("PUT", "/api/v1/antar-toko/draft/"+id2, tCabang, map[string]any{"qty": 1}); code != 404 {
		t.Errorf("cabang mengubah draft pusat: %d", code)
	}
	code, out = call("PUT", "/api/v1/antar-toko/draft/"+id2, tPusat, map[string]any{"qty": 1, "laba": 500})
	if m = baris(out["data"]); code != 200 || n(m[pm2]["qty"]) != 1 || n(m[pm2]["jual"]) != 8500 {
		t.Errorf("edit draft: %d %v", code, m[pm2])
	}

	// Kirim barang yang diceklis saja (barang 1): surat kirim per batch dengan laba, baris itu hilang dari daftar.
	code, out = call("POST", "/api/v1/antar-toko/draft/kirim", tPusat, map[string]any{"ke_store_id": cabang,
		"ids": []string{m[pm]["id"].(string)}, "koli": 2, "kurir": "Budi"})
	if code != 200 {
		t.Fatalf("kirim dari draft: %d %v", code, out)
	}
	var jual, koli int64
	db.QueryRow(`SELECT SUM(i.harga_jual * i.qty), MAX(k.koli) FROM kirim_toko_item i JOIN kirim_toko k ON k.id = i.kirim_id
		WHERE k.id = ?`, data(out)["id"]).Scan(&jual, &koli)
	if jual != 5300 || koli != 2 {
		t.Errorf("surat kirim dari draft: jual %d koli %d, mau 5300 / 2", jual, koli)
	}
	_, out = call("GET", "/api/v1/antar-toko/draft?ke="+cabang, tPusat, nil)
	if m = baris(out["data"]); len(m) != 1 || m[pm2] == nil {
		t.Errorf("sisa draft setelah kirim: %v", m)
	}
	// Stok kurang: kirim gagal, daftar tetap utuh.
	call("PUT", "/api/v1/antar-toko/draft/"+id2, tPusat, map[string]any{"qty": 99})
	if code, _ := call("POST", "/api/v1/antar-toko/draft/kirim", tPusat, map[string]any{"ke_store_id": cabang}); code != 400 {
		t.Errorf("kirim melebihi stok: %d", code)
	}
	if _, out = call("GET", "/api/v1/antar-toko/draft?ke="+cabang, tPusat, nil); len(out["data"].([]any)) != 1 {
		t.Errorf("draft hilang setelah kirim gagal")
	}
}
