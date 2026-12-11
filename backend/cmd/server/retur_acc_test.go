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

// Retur dari layar penjualan harus di-ACC kasir (PDF hal. 3): permintaan tidak mengubah stok/uang sampai
// kasir menekan Enter; Cancel menolak tanpa perubahan apa pun.
func TestReturAccKasir(t *testing.T) {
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
	exec(`INSERT INTO stores (id, kode, nama, tipe) VALUES (?, ?, 'Toko Retur Uji', 'pusat')`, toko, "RA"+tag)
	t.Cleanup(func() {
		for _, q := range []string{
			`DELETE i FROM retur_permintaan_item i JOIN retur_permintaan p ON p.id = i.permintaan_id WHERE p.store_id = ?`,
			`DELETE FROM retur_permintaan WHERE store_id = ?`,
			`DELETE FROM retur_customer WHERE store_id = ?`,
			`DELETE s FROM penjualan_item_stok s JOIN penjualan_item i ON i.id = s.item_id JOIN penjualan p ON p.id = i.penjualan_id WHERE p.store_id = ?`,
			`DELETE i FROM penjualan_item i JOIN penjualan p ON p.id = i.penjualan_id WHERE p.store_id = ?`,
			`DELETE FROM penjualan WHERE store_id = ?`,
			`DELETE FROM stok_masuk WHERE store_id = ?`,
			`DELETE pm FROM produk_merk pm JOIN produk p ON p.id = pm.produk_id WHERE p.store_id = ?`,
			`DELETE FROM produk WHERE store_id = ?`,
			`DELETE FROM nama_produk WHERE store_id = ?`,
			`DELETE FROM merk WHERE store_id = ?`,
			`DELETE FROM akses_panel WHERE store_id = ?`,
			`DELETE FROM akses_toko WHERE store_id = ?`,
			`DELETE FROM users WHERE store_id = ?`,
			`DELETE FROM stores WHERE id = ?`,
		} {
			db.Exec(q, toko)
		}
	})
	np, merk, produk, pm, batch := u(), u(), u(), u(), u()
	exec(`INSERT INTO nama_produk (id, store_id, nama, kode_barcode) VALUES (?, ?, 'Kampas Retur', 'KR')`, np, toko)
	exec(`INSERT INTO merk (id, store_id, nama, kode_barcode) VALUES (?, ?, 'MerkRetur', 'MR')`, merk, toko)
	exec(`INSERT INTO produk (id, store_id, nama_produk_id) VALUES (?, ?, ?)`, produk, toko, np)
	exec(`INSERT INTO produk_merk (id, produk_id, merk_id, harga_pasaran) VALUES (?, ?, ?, 5000)`, pm, produk, merk)
	exec(`INSERT INTO stok_masuk (id, store_id, produk_merk_id, harga_modal, jumlah, sisa, tanggal_masuk, barcode)
		VALUES (?, ?, ?, 3000, 5, 5, '2026-01-01', 'KR1')`, batch, toko, pm)

	hash, _ := auth.HashPassword("rahasia123")
	login := func(nama, role, panel, app string) string {
		t.Helper()
		id, uname := u(), "uji_ra_"+panel+"_"+tag
		exec(`INSERT INTO users (id, store_id, nama, username, password, role) VALUES (?, ?, ?, ?, ?, ?)`, id, toko, nama, uname, hash, role)
		exec(`INSERT INTO akses_toko (user_id, store_id, peran) VALUES (?, ?, 'khusus')`, id, toko)
		exec(`INSERT INTO akses_panel (user_id, store_id, panel) VALUES (?, ?, ?)`, id, toko, panel)
		code, out := call("POST", "/api/v1/auth/login", "", map[string]string{"username": uname, "password": "rahasia123", "aplikasi": app})
		if code != 200 {
			t.Fatalf("login %s: %d %v", nama, code, out)
		}
		return out["data"].(map[string]any)["token"].(string)
	}
	penjual := login("Penjual Retur", "penjualan", "penjualan", "penjualan")
	kasir := login("Kasir Retur", "kasir", "kasir", "kasir")

	// Jual 3, kasir membayar.
	code, out := call("POST", "/api/v1/penjualan/kirim", penjual, map[string]any{
		"metode": "cash", "terminal": "2", "idem_key": "ra-" + tag,
		"items": []map[string]any{{"produk_merk_id": pm, "qty": 3, "harga_satuan": 5000}}})
	if code != 200 {
		t.Fatalf("kirim nota: %d %v", code, out)
	}
	nota := out["data"].(map[string]any)["id"].(string)
	if code, out := call("POST", "/api/v1/kasir/"+nota+"/bayar", kasir, map[string]any{"metode": "cash", "bayar": 15000}); code != 200 {
		t.Fatalf("bayar: %d %v", code, out)
	}
	var item string
	if err := db.QueryRow(`SELECT id FROM penjualan_item WHERE penjualan_id = ?`, nota).Scan(&item); err != nil {
		t.Fatal(err)
	}
	sisa := func() int {
		var n int
		db.QueryRow(`SELECT sisa FROM stok_masuk WHERE id = ?`, batch).Scan(&n)
		return n
	}
	jumlahRetur := func() int {
		var n int
		db.QueryRow(`SELECT COUNT(*) FROM retur_customer WHERE store_id = ?`, toko).Scan(&n)
		return n
	}
	if sisa() != 2 {
		t.Fatalf("stok setelah jual 3: %d, mau 2", sisa())
	}

	// Akun penjualan tidak bisa retur langsung tanpa ACC.
	if code, _ := call("POST", "/api/v1/retur-customer", penjual, map[string]any{"metode": "cash",
		"items": []map[string]any{{"penjualan_item_id": item, "qty": 1}}}); code != 403 {
		t.Errorf("retur langsung dari akun penjualan: %d, mau 403", code)
	}

	// Minta retur 2: belum mengubah stok.
	code, out = call("POST", "/api/v1/retur-customer/minta", penjual, map[string]any{"metode": "cash", "terminal": "2",
		"items": []map[string]any{{"penjualan_item_id": item, "qty": 2}}})
	if code != 200 {
		t.Fatalf("minta retur: %d %v", code, out)
	}
	minta := out["data"].(map[string]any)
	if minta["total"].(float64) != 10000 {
		t.Errorf("total permintaan: %v, mau 10000", minta["total"])
	}
	if sisa() != 2 || jumlahRetur() != 0 {
		t.Errorf("permintaan retur sudah mengubah stok/retur: sisa %d, retur %d", sisa(), jumlahRetur())
	}
	// Sisa yang bisa diretur hanya 1 (2 menunggu ACC).
	if code, out := call("POST", "/api/v1/retur-customer/minta", penjual, map[string]any{"metode": "cash",
		"items": []map[string]any{{"penjualan_item_id": item, "qty": 2}}}); code != 400 {
		t.Errorf("minta retur melebihi sisa: %d %v, mau 400", code, out)
	}

	// Tampil di layar kasir pada komputer 2.
	code, out = call("GET", "/api/v1/kasir/retur", kasir, nil)
	if code != 200 {
		t.Fatalf("daftar retur kasir: %d %v", code, out)
	}
	daftar := out["data"].([]any)
	if len(daftar) != 1 || daftar[0].(map[string]any)["terminal"] != "2" || daftar[0].(map[string]any)["jenis"] != "retur" {
		t.Fatalf("daftar retur kasir: %v", daftar)
	}

	// Penjual tidak bisa meng-ACC sendiri.
	id := minta["id"].(string)
	if code, _ := call("POST", "/api/v1/kasir/retur/"+id+"/setujui", penjual, map[string]any{}); code != 403 {
		t.Errorf("ACC oleh akun penjualan: %d, mau 403", code)
	}
	// Kasir ACC: stok kembali, retur tercatat atas nama penjual dengan kasir yang meng-ACC.
	if code, out := call("POST", "/api/v1/kasir/retur/"+id+"/setujui", kasir, map[string]any{}); code != 200 {
		t.Fatalf("ACC retur: %d %v", code, out)
	}
	if sisa() != 4 || jumlahRetur() != 1 {
		t.Errorf("setelah ACC: sisa %d (mau 4), retur %d (mau 1)", sisa(), jumlahRetur())
	}
	var userNama, kasirNama string
	db.QueryRow(`SELECT u.nama, k.nama FROM retur_customer r JOIN users u ON u.id = r.user_id JOIN users k ON k.id = r.kasir_id
		WHERE r.store_id = ?`, toko).Scan(&userNama, &kasirNama)
	if userNama != "Penjual Retur" || kasirNama != "Kasir Retur" {
		t.Errorf("pencatat retur: %q / %q", userNama, kasirNama)
	}
	if code, out := call("GET", "/api/v1/retur-customer/minta/"+id, penjual, nil); code != 200 || out["data"].(map[string]any)["status"] != "disetujui" {
		t.Errorf("status permintaan: %d %v", code, out)
	}
	// ACC dua kali ditolak (Enter ganda tidak meretur dua kali).
	if code, _ := call("POST", "/api/v1/kasir/retur/"+id+"/setujui", kasir, map[string]any{}); code != 409 {
		t.Errorf("ACC ulang: %d, mau 409", code)
	}

	// Permintaan yang ditolak tidak mengubah apa pun.
	code, out = call("POST", "/api/v1/retur-customer/minta", penjual, map[string]any{"metode": "transfer", "terminal": "2",
		"items": []map[string]any{{"penjualan_item_id": item, "qty": 1}}})
	if code != 200 {
		t.Fatalf("minta retur kedua: %d %v", code, out)
	}
	id2 := out["data"].(map[string]any)["id"].(string)
	if code, out := call("POST", "/api/v1/kasir/retur/"+id2+"/tolak", kasir, map[string]any{"alasan": "Barang rusak dipakai"}); code != 200 {
		t.Fatalf("tolak retur: %d %v", code, out)
	}
	if sisa() != 4 || jumlahRetur() != 1 {
		t.Errorf("setelah tolak: sisa %d (mau 4), retur %d (mau 1)", sisa(), jumlahRetur())
	}
	if _, out := call("GET", "/api/v1/retur-customer/minta/"+id2, penjual, nil); out["data"].(map[string]any)["alasan"] != "Barang rusak dipakai" {
		t.Errorf("alasan tolak: %v", out)
	}

	// Batas bon customer: hutang maks Rp 12.000 dan 1 nota bon.
	cust := u()
	exec(`INSERT INTO customer (id, store_id, nama, no_member) VALUES (?, ?, 'Bengkel Batas', ?)`, cust, toko, "BB"+tag)
	t.Cleanup(func() { db.Exec(`DELETE FROM customer WHERE id = ?`, cust) })
	exec(`UPDATE stores SET batas_bon = 12000, batas_nota_bon = 1 WHERE id = ?`, toko)
	bon := func(qty int, kunci string) (int, map[string]any) {
		return call("POST", "/api/v1/penjualan/kirim", penjual, map[string]any{
			"metode": "bon", "bon_hari": 7, "customer_id": cust, "terminal": "1", "idem_key": kunci + tag,
			"items": []map[string]any{{"produk_merk_id": pm, "qty": qty, "harga_satuan": 5000}}})
	}
	if code, out := bon(3, "bb1"); code != 400 {
		t.Errorf("bon Rp 15.000 melebihi batas Rp 12.000: %d %v, mau 400", code, out)
	}
	code, out = bon(2, "bb2")
	if code != 200 {
		t.Fatalf("bon Rp 10.000 di bawah batas: %d %v", code, out)
	}
	notaBon := out["data"].(map[string]any)["id"].(string)
	if code, out := call("POST", "/api/v1/kasir/"+notaBon+"/bayar", kasir, map[string]any{"metode": "bon", "bayar": 0}); code != 200 {
		t.Fatalf("kasir sahkan bon: %d %v", code, out)
	}
	// Nota bon kedua ditolak: batas 1 nota (dan hutang 10.000 + 5.000 > 12.000).
	if code, out := bon(1, "bb3"); code != 400 {
		t.Errorf("nota bon kedua melebihi batas nota: %d %v, mau 400", code, out)
	}
	exec(`UPDATE stores SET batas_bon = 0, batas_nota_bon = 0 WHERE id = ?`, toko)
	if code, out := bon(1, "bb4"); code != 200 {
		t.Errorf("tanpa batas, bon harus boleh: %d %v", code, out)
	}
}
