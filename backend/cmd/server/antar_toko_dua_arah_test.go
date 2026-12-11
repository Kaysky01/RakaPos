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

// Antar Toko dua arah (PDF hal. 64-71): list orderan, permintaan cabang ↔ pusat, retur cabang ke pusat.
func TestAntarTokoDuaArah(t *testing.T) {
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
	exec(`INSERT INTO kelompok_toko (id, nama) VALUES (?, ?)`, kelompok, "Regional DA "+tag)
	exec(`INSERT INTO stores (id, kode, nama, kelompok_id, tipe) VALUES (?, ?, 'Pusat DA', ?, 'pusat')`, pusat, "PD"+tag, kelompok)
	exec(`INSERT INTO stores (id, kode, nama, kelompok_id, tipe) VALUES (?, ?, 'Cabang DA', ?, 'cabang')`, cabang, "CD"+tag, kelompok)
	t.Cleanup(func() {
		for _, q := range []string{
			`DELETE FROM kirim_draft WHERE store_id = ?`,
			`DELETE FROM laba_massal WHERE store_id = ?`,
			`DELETE FROM minta_toko WHERE dari_store_id IN (?, '` + cabang + `')`,
			`DELETE i FROM kirim_toko_item i JOIN kirim_toko k ON k.id = i.kirim_id WHERE k.dari_store_id IN (?, '` + cabang + `')`,
			`DELETE FROM kirim_toko WHERE dari_store_id IN (?, '` + cabang + `')`,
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
		user := "uji_da_" + nama + "_" + tag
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

	list := func(out map[string]any) []any { return out["data"].([]any) }
	terima := func(id, token string) {
		t.Helper()
		if code, out := call("POST", "/api/v1/antar-toko/"+id+"/terima", token, nil); code != 200 {
			t.Fatalf("terima %s: %d %v", id, code, out)
		}
	}

	// Pusat kirim 3 ke cabang dengan laba 200 (modal cabang 1200), cabang terima.
	code, out := call("POST", "/api/v1/antar-toko", tPusat, map[string]any{"ke_store_id": cabang,
		"items": []map[string]any{{"produk_merk_id": pm, "qty": 3, "laba": 200}}})
	if code != 200 {
		t.Fatalf("kirim awal: %d %v", code, out)
	}
	terima(data(out)["id"].(string), tCabang)

	// List orderan cabang: ideal 10 − stok 3 − di orderan 2 = perlu 5.
	call("POST", "/api/v1/antar-toko/draft", tPusat, map[string]any{"ke_store_id": cabang,
		"items": []map[string]any{{"produk_merk_id": pm, "qty": 2}}})
	_, out = call("GET", "/api/v1/antar-toko/list-orderan?ke="+cabang, tPusat, nil)
	m := baris(out["data"])
	if m[pm] == nil || n(m[pm]["perlu_kirim"]) != 5 || n(m[pm]["di_orderan"]) != 2 || n(m[pm]["stok"]) != 3 {
		t.Errorf("list orderan: %v", m[pm])
	}
	if code, _ := call("GET", "/api/v1/antar-toko/list-orderan?ke="+pusat, tCabang, nil); code != 403 {
		t.Errorf("cabang membuka list orderan: %d", code)
	}
	_, out = call("GET", "/api/v1/antar-toko/stok-regional/"+pm, tPusat, nil)
	if tk := data(out)["toko"].([]any); len(tk) != 2 || n(tk[1].(map[string]any)["stok"]) != 3 || n(tk[1].(map[string]any)["kosong"]) != 7 {
		t.Errorf("stok regional: %v", data(out))
	}

	// Cabang minta ke pusat: 1 barang katalog + 1 tulis manual. Muncul di list orderan & permintaan masuk pusat.
	if code, out := call("POST", "/api/v1/antar-toko/permintaan", tCabang, map[string]any{"items": []map[string]any{
		{"produk_merk_id": pm, "qty": 4}, {"nama_manual": "Oli Uji", "qty": 1}}}); code != 200 {
		t.Fatalf("permintaan cabang: %d %v", code, out)
	}
	_, out = call("GET", "/api/v1/antar-toko/list-orderan?ke="+cabang, tPusat, nil)
	if m = baris(out["data"]); n(m[pm]["diminta"]) != 4 {
		t.Errorf("permintaan tidak tampil di list orderan: %v", m[pm])
	}
	_, out = call("GET", "/api/v1/antar-toko/permintaan?arah=masuk", tPusat, nil)
	var manualID string
	for _, x := range list(out) {
		if x.(map[string]any)["manual"] == true {
			manualID = x.(map[string]any)["id"].(string)
		}
	}
	if len(list(out)) != 2 || manualID == "" {
		t.Fatalf("permintaan masuk pusat: %v", out)
	}
	// Kirim dari orderan dalam proses → permintaan barang itu selesai; yang manual ditandai selesai manual.
	if code, out := call("POST", "/api/v1/antar-toko/draft/kirim", tPusat, map[string]any{"ke_store_id": cabang}); code != 200 {
		t.Fatalf("kirim draft: %d %v", code, out)
	}
	if code, out := call("POST", "/api/v1/antar-toko/permintaan/"+manualID+"/batal", tPusat, map[string]any{"selesai": true}); code != 200 {
		t.Errorf("tandai selesai: %d %v", code, out)
	}
	if _, out = call("GET", "/api/v1/antar-toko/permintaan?arah=keluar", tCabang, nil); len(list(out)) != 0 {
		t.Errorf("permintaan cabang masih menunggu: %v", out)
	}

	// Pusat minta 2 ke cabang; cabang kirim → jenis permintaan, modal kembali ke modal asli pusat (1000).
	if code, out := call("POST", "/api/v1/antar-toko/permintaan", tPusat, map[string]any{"items": []map[string]any{
		{"ke_store_id": cabang, "produk_merk_id": pm, "qty": 2}}}); code != 200 {
		t.Fatalf("permintaan pusat: %d %v", code, out)
	}
	_, out = call("GET", "/api/v1/antar-toko/permintaan?arah=masuk", tCabang, nil)
	if len(list(out)) != 1 || n(list(out)[0].(map[string]any)["stok_sini"]) != 3 {
		t.Fatalf("permintaan masuk cabang: %v", out)
	}
	mintaID := list(out)[0].(map[string]any)["id"].(string)
	if code, _ := call("POST", "/api/v1/antar-toko/permintaan/kirim", tPusat, map[string]any{"ids": []string{mintaID}}); code != 404 {
		t.Errorf("pusat memenuhi permintaannya sendiri: %d", code)
	}
	code, out = call("POST", "/api/v1/antar-toko/permintaan/kirim", tCabang, map[string]any{"ids": []string{mintaID}})
	if code != 200 {
		t.Fatalf("cabang kirim permintaan: %d %v", code, out)
	}
	kirimMinta := data(out)["id"].(string)
	var jenis string
	var modal, jual int64
	db.QueryRow(`SELECT k.jenis, MAX(i.harga_modal), MAX(i.harga_jual) FROM kirim_toko k JOIN kirim_toko_item i ON i.kirim_id = k.id
		WHERE k.id = ? GROUP BY k.jenis`, kirimMinta).Scan(&jenis, &modal, &jual)
	if jenis != "permintaan" || modal != 1200 || jual != 1000 {
		t.Errorf("surat permintaan: %s modal %d jual %d, mau permintaan/1200/1000", jenis, modal, jual)
	}
	// Batal → permintaan kembali menunggu; kirim lagi lalu pusat terima.
	call("POST", "/api/v1/antar-toko/"+kirimMinta+"/batal", tCabang, nil)
	if _, out = call("GET", "/api/v1/antar-toko/permintaan?arah=masuk", tCabang, nil); len(list(out)) != 1 {
		t.Fatalf("permintaan tidak kembali menunggu setelah batal: %v", out)
	}
	_, out = call("POST", "/api/v1/antar-toko/permintaan/kirim", tCabang, map[string]any{"ids": []string{mintaID}, "qty": map[string]int{mintaID: 1}})
	terima(data(out)["id"].(string), tPusat)

	// Retur cabang ke pusat; pusat tidak bisa retur.
	if code, _ := call("POST", "/api/v1/antar-toko/retur", tPusat, map[string]any{"items": []map[string]any{{"produk_merk_id": pm, "qty": 1}}}); code != 403 {
		t.Errorf("pusat retur: %d", code)
	}
	code, out = call("POST", "/api/v1/antar-toko/retur", tCabang, map[string]any{"items": []map[string]any{{"produk_merk_id": pm, "qty": 1}}})
	if code != 200 {
		t.Fatalf("retur: %d %v", code, out)
	}
	terima(data(out)["id"].(string), tPusat)
	var cabangSisa int
	db.QueryRow(`SELECT COALESCE(SUM(sisa), 0) FROM stok_masuk WHERE store_id = ?`, cabang).Scan(&cabangSisa)
	if cabangSisa != 1 { // 3 − 1 (permintaan) − 1 (retur); kiriman dari draft belum diterima
		t.Errorf("stok cabang akhir %d, mau 1", cabangSisa)
	}
	// Laporan Antar Toko berlaku untuk semua toko: setiap surat (semua jenis) muncul di Pengiriman toko asal dan
	// Penerimaan toko tujuan.
	hitungJenis := func(list any) map[string]int {
		m := map[string]int{}
		for _, x := range list.([]any) {
			m[x.(map[string]any)["jenis"].(string)]++
		}
		return m
	}
	_, out = call("GET", "/api/v1/laporan", tPusat, nil)
	kirimPusat, terimaPusat := hitungJenis(data(out)["penjualan_cabang"]), hitungJenis(data(out)["penerimaan_toko"])
	_, out = call("GET", "/api/v1/laporan", tCabang, nil)
	kirimCabang, terimaCabang := hitungJenis(data(out)["penjualan_cabang"]), hitungJenis(data(out)["penerimaan_toko"])
	if kirimPusat["kirim"] != 2 || kirimCabang["retur"] == 0 || terimaPusat["retur"] != kirimCabang["retur"] ||
		terimaCabang["kirim"] != kirimPusat["kirim"] || kirimCabang["kirim"] != 0 {
		t.Errorf("laporan antar toko: kirim pusat %v, terima pusat %v, kirim cabang %v, terima cabang %v",
			kirimPusat, terimaPusat, kirimCabang, terimaCabang)
	}
}
