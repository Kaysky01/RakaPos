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

// Antar Toko & order untuk cabang terhadap router asli (butuh MySQL lokal; dilewati kalau tidak ada).
// Semua data uji (cabang, katalog, stok, akun) dihapus di akhir.
func TestAntarToko(t *testing.T) {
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

	// Regional uji sendiri: pusat + cabang, supaya tidak menyentuh data toko asli.
	kelompok, pusat, cabang := u(), u(), u()
	exec(`INSERT INTO kelompok_toko (id, nama) VALUES (?, ?)`, kelompok, "Regional Uji "+tag)
	exec(`INSERT INTO stores (id, kode, nama, kelompok_id, tipe) VALUES (?, ?, 'Pusat Uji', ?, 'pusat')`, pusat, "PU"+tag, kelompok)
	exec(`INSERT INTO stores (id, kode, nama, kelompok_id, tipe) VALUES (?, ?, 'Cabang Uji', ?, 'cabang')`, cabang, "CU"+tag, kelompok)
	t.Cleanup(func() {
		for _, q := range []string{
			`DELETE i FROM kirim_toko_item i JOIN kirim_toko k ON k.id = i.kirim_id WHERE k.dari_store_id = ?`,
			`DELETE FROM kirim_toko WHERE dari_store_id = ?`,
			`DELETE b FROM nota_sales_bayar b JOIN nota_sales n ON n.id = b.nota_sales_id WHERE n.store_id = ?`,
			`DELETE FROM stok_masuk WHERE store_id IN (?, '` + cabang + `')`,
			`DELETE FROM nota_sales WHERE store_id = ?`,
			`DELETE FROM order_sales WHERE store_id = ?`,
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

	// Katalog pusat: 1 barang, stok 2 batch (3 @1000 lebih tua, 4 @1500).
	sales, np, merk, produk, pm := u(), u(), u(), u(), u()
	exec(`INSERT INTO sales (id, store_id, nama, kode_barcode) VALUES (?, ?, 'Sales Uji', 'SU')`, sales, pusat)
	exec(`INSERT INTO nama_produk (id, store_id, nama, kode_barcode) VALUES (?, ?, 'Kampas Uji', 'KU')`, np, pusat)
	exec(`INSERT INTO merk (id, store_id, nama, kode_barcode) VALUES (?, ?, 'MerkUji', 'MU')`, merk, pusat)
	exec(`INSERT INTO produk (id, store_id, nama_produk_id) VALUES (?, ?, ?)`, produk, pusat, np)
	exec(`INSERT INTO produk_merk (id, produk_id, merk_id) VALUES (?, ?, ?)`, pm, produk, merk)
	exec(`INSERT INTO stok_masuk (id, store_id, produk_merk_id, sales_id, harga_modal, jumlah, sisa, tanggal_masuk, barcode)
		VALUES (?, ?, ?, ?, 1000, 3, 3, '2026-01-01', 'BCLAMA'), (?, ?, ?, ?, 1500, 4, 4, '2026-02-01', 'BCBARU')`,
		u(), pusat, pm, sales, u(), pusat, pm, sales)

	// Akun: admin pusat (panel antar toko + order), admin cabang.
	hash, _ := auth.HashPassword("rahasia123")
	login := func(store, nama string) string {
		id := u()
		user := "uji_at_" + nama + "_" + tag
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

	stok := func(store string) (sisa int, nilai int64) {
		t.Helper()
		if err := db.QueryRow(`SELECT COALESCE(SUM(sisa), 0), COALESCE(SUM(sisa * harga_modal), 0) FROM stok_masuk
			WHERE store_id = ? AND produk_merk_id = ?`, store, pm).Scan(&sisa, &nilai); err != nil {
			t.Fatal(err)
		}
		return
	}
	data := func(out map[string]any) map[string]any { return out["data"].(map[string]any) }

	// Cabang tidak boleh mengirim (hanya pusat -> cabang).
	if code, _ := call("POST", "/api/v1/antar-toko", tCabang, map[string]any{
		"ke_store_id": pusat, "items": []map[string]any{{"produk_merk_id": pm, "qty": 1}}}); code != 403 {
		t.Errorf("cabang mengirim ke pusat: %d", code)
	}
	// Stok kurang ditolak tanpa mengubah stok.
	if code, _ := call("POST", "/api/v1/antar-toko", tPusat, map[string]any{
		"ke_store_id": cabang, "items": []map[string]any{{"produk_merk_id": pm, "qty": 8}}}); code != 400 {
		t.Errorf("kirim melebihi stok: %d", code)
	}
	if s, _ := stok(pusat); s != 7 {
		t.Fatalf("stok pusat berubah setelah kirim gagal: %d", s)
	}

	// Kirim 5: FIFO ambil 3 dari batch lama + 2 dari batch baru.
	code, out := call("POST", "/api/v1/antar-toko", tPusat, map[string]any{
		"ke_store_id": cabang, "catatan": "uji", "items": []map[string]any{{"produk_merk_id": pm, "qty": 5}}})
	if code != 200 {
		t.Fatalf("kirim: %d %v", code, out)
	}
	kirimID := data(out)["id"].(string)
	if s, nilai := stok(pusat); s != 2 || nilai != 3000 {
		t.Errorf("stok pusat setelah kirim: %d / %d, mau 2 / 3000", s, nilai)
	}
	code, out = call("GET", "/api/v1/antar-toko/"+kirimID, tCabang, nil)
	if code != 200 {
		t.Fatalf("detail di cabang: %d %v", code, out)
	}
	items := data(out)["items"].([]any)
	if len(items) != 2 {
		t.Fatalf("baris kirim per batch: %d, mau 2", len(items))
	}
	// Terima: batch lama (3) hanya datang 2, batch baru penuh.
	var terima []map[string]any
	for _, x := range items {
		it := x.(map[string]any)
		q := int(it["qty"].(float64))
		if it["barcode"] == "BCLAMA" {
			q = 2
		}
		terima = append(terima, map[string]any{"id": it["id"], "qty_terima": q})
	}
	if code, out := call("POST", "/api/v1/antar-toko/"+kirimID+"/terima", tPusat, map[string]any{"items": terima}); code != 404 {
		t.Errorf("pusat menerima kiriman sendiri: %d %v", code, out)
	}
	if code, out := call("POST", "/api/v1/antar-toko/"+kirimID+"/terima", tCabang, map[string]any{"items": terima}); code != 200 {
		t.Fatalf("terima: %d %v", code, out)
	}
	// Cabang: 2 @1000 + 2 @1500 = 5000, barcode ikut batch asal.
	if s, nilai := stok(cabang); s != 4 || nilai != 5000 {
		t.Errorf("stok cabang setelah terima: %d / %d, mau 4 / 5000", s, nilai)
	}
	var bc int
	db.QueryRow(`SELECT COUNT(*) FROM stok_masuk WHERE store_id = ? AND barcode IN ('BCLAMA', 'BCBARU')`, cabang).Scan(&bc)
	if bc != 2 {
		t.Errorf("barcode batch asal tidak ikut ke cabang: %d", bc)
	}
	if code, _ := call("POST", "/api/v1/antar-toko/"+kirimID+"/batal", tPusat, nil); code != 409 {
		t.Errorf("batal setelah diterima: %d", code)
	}
	if code, _ := call("POST", "/api/v1/antar-toko/"+kirimID+"/terima", tCabang, nil); code != 409 {
		t.Errorf("terima dua kali: %d", code)
	}

	// Kirim lalu batal: stok pusat kembali persis.
	code, out = call("POST", "/api/v1/antar-toko", tPusat, map[string]any{
		"ke_store_id": cabang, "items": []map[string]any{{"produk_merk_id": pm, "qty": 2}}})
	if code != 200 {
		t.Fatalf("kirim kedua: %d %v", code, out)
	}
	if code, out := call("POST", "/api/v1/antar-toko/"+data(out)["id"].(string)+"/batal", tPusat, nil); code != 200 {
		t.Fatalf("batal: %d %v", code, out)
	}
	if s, nilai := stok(pusat); s != 2 || nilai != 3000 {
		t.Errorf("stok pusat setelah batal: %d / %d, mau 2 / 3000", s, nilai)
	}
	code, out = call("GET", "/api/v1/antar-toko?arah=masuk", tCabang, nil)
	if code != 200 || len(out["data"].([]any)) != 2 {
		t.Errorf("daftar masuk cabang: %d %v", code, out)
	}

	// Order untuk cabang: stok masuk ke cabang, nota sales (hutang) di pusat.
	code, out = call("POST", "/api/v1/order", tPusat, map[string]any{
		"sales_id": sales, "pembayaran": "tempo", "tempo_hari": 30, "untuk_store_id": cabang,
		"items": []map[string]any{{"produk_merk_id": pm, "qty": 6, "harga_satuan": 2000}}})
	if code != 200 {
		t.Fatalf("order untuk cabang: %d %v", code, out)
	}
	orderID := data(out)["id"].(string)
	if code, _ := call("POST", "/api/v1/order", tCabang, map[string]any{
		"sales_id": sales, "pembayaran": "tempo", "tempo_hari": 30, "untuk_store_id": pusat,
		"items": []map[string]any{{"produk_merk_id": pm, "qty": 1, "harga_satuan": 1}}}); code != 403 {
		t.Errorf("cabang mengorder untuk toko lain: %d", code)
	}
	var itemID string
	db.QueryRow(`SELECT id FROM order_item WHERE order_id = ?`, orderID).Scan(&itemID)
	if code, out := call("POST", "/api/v1/order/"+orderID+"/terima", tPusat, map[string]any{
		"no_nota": "NS-UJI", "pembayaran": "tempo", "tempo_hari": 30,
		"items": []map[string]any{{"order_item_id": itemID, "qty": 6, "harga_satuan": 2000}}}); code != 200 {
		t.Fatalf("terima order untuk cabang: %d %v", code, out)
	}
	if s, _ := stok(cabang); s != 10 {
		t.Errorf("stok cabang setelah order datang: %d, mau 10", s)
	}
	if s, _ := stok(pusat); s != 2 {
		t.Errorf("stok pusat ikut bertambah: %d, mau 2", s)
	}
	var notaStore string
	if err := db.QueryRow(`SELECT store_id FROM nota_sales WHERE order_id = ?`, orderID).Scan(&notaStore); err != nil ||
		notaStore != pusat {
		t.Errorf("hutang sales tidak di pusat: %v %v", notaStore, err)
	}
	// Penjualan ke cabang (PDF hal. 9): sisa 2 unit pusat @1500 dikirim dengan laba Rp 200 dan laba 10%.
	_, sebelum := stok(cabang)
	code, out = call("POST", "/api/v1/antar-toko", tPusat, map[string]any{
		"ke_store_id": cabang, "items": []map[string]any{{"produk_merk_id": pm, "qty": 1, "laba": 200}}})
	if code != 200 {
		t.Fatalf("kirim laba Rp: %d %v", code, out)
	}
	kirimA := data(out)["id"].(string)
	if code, _ := call("POST", "/api/v1/antar-toko", tPusat, map[string]any{
		"ke_store_id": cabang, "items": []map[string]any{{"produk_merk_id": pm, "qty": 1, "laba": -5}}}); code != 400 {
		t.Errorf("laba negatif: %d", code)
	}
	code, out = call("POST", "/api/v1/antar-toko", tPusat, map[string]any{
		"ke_store_id": cabang, "koli": 3, "staf_gudang": "Cindy", "kurir": "Herman",
		"items": []map[string]any{{"produk_merk_id": pm, "qty": 1, "laba_persen": 10}}})
	if code != 200 {
		t.Fatalf("kirim laba persen: %d %v", code, out)
	}
	kirimB := data(out)["id"].(string)
	// Koli/kurir dilengkapi belakangan dari pusat; cabang tidak boleh mengubah.
	if code, _ := call("PUT", "/api/v1/antar-toko/"+kirimA+"/info", tCabang, map[string]any{"koli": 1}); code != 404 {
		t.Errorf("cabang ubah info kirim: %d", code)
	}
	code, out = call("PUT", "/api/v1/antar-toko/"+kirimA+"/info", tPusat, map[string]any{"koli": 1, "kurir": "Budi"})
	if code != 200 {
		t.Fatalf("ubah info kirim: %d %v", code, out)
	}
	if k := data(out)["kirim"].(map[string]any); k["koli"] != float64(1) || k["kurir"] != "Budi" || k["nilai_jual"] != float64(1700) {
		t.Errorf("info kirim A: %v", k)
	}
	for _, id := range []string{kirimA, kirimB} {
		if code, out := call("POST", "/api/v1/antar-toko/"+id+"/terima", tCabang, nil); code != 200 {
			t.Fatalf("terima %s: %d %v", id, code, out)
		}
	}
	// Modal batch cabang = harga jual: 1700 + 1650.
	if _, nilai := stok(cabang); nilai-sebelum != 3350 {
		t.Errorf("modal cabang dari harga jual: +%d, mau +3350", nilai-sebelum)
	}
	code, out = call("GET", "/api/v1/laporan", tPusat, nil)
	if code != 200 {
		t.Fatalf("laporan pusat: %d %v", code, out)
	}
	cabangList := data(out)["penjualan_cabang"].([]any)
	if len(cabangList) != 3 { // kiriman pertama, A, B (yang dibatalkan tidak ikut)
		t.Fatalf("penjualan_cabang = %d baris, mau 3: %v", len(cabangList), cabangList)
	}
	b := cabangList[2].(map[string]any)
	if b["koli"] != float64(3) || b["staf_gudang"] != "Cindy" || b["kurir"] != "Herman" || b["staf_cabang"] != "cabang" ||
		b["modal"] != float64(1500) || b["laba"] != float64(150) || b["total"] != float64(1650) || b["persen"] != float64(10) {
		t.Errorf("baris laporan kirim B: %v", b)
	}
	// Kiriman pertama: dihitung dari jumlah diterima (4 dari 5), tanpa laba.
	if a := cabangList[0].(map[string]any); a["jumlah_barang"] != float64(4) || a["modal"] != float64(5000) || a["laba"] != float64(0) {
		t.Errorf("baris laporan kiriman pertama: %v", a)
	}
	// Cabang tidak melihat penjualan ke cabang di laporannya sendiri, tapi melihatnya sebagai penerimaan dari pusat.
	if _, out := call("GET", "/api/v1/laporan", tCabang, nil); len(data(out)["penjualan_cabang"].([]any)) != 0 {
		t.Errorf("laporan cabang ikut berisi penjualan ke cabang")
	} else if terima := data(out)["penerimaan_toko"].([]any); len(terima) != 3 || terima[2].(map[string]any)["ke"] != "Pusat Uji" ||
		terima[2].(map[string]any)["total"] != float64(1650) {
		t.Errorf("penerimaan cabang: %v", terima)
	}
	if _, out := call("GET", "/api/v1/laporan", tPusat, nil); len(data(out)["penerimaan_toko"].([]any)) != 0 {
		t.Errorf("penerimaan pusat harus kosong: %v", data(out)["penerimaan_toko"])
	}
}
