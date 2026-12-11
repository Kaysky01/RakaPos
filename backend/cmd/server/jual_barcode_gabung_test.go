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

// Barang dengan beberapa barcode identik (beda 4 kode belakang) yang dipilih di penjualan: satu baris transaksi,
// stok diambil FIFO hanya dari barcode yang dipilih.
func TestJualBarcodeGabung(t *testing.T) {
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
	exec(`INSERT INTO stores (id, kode, nama, tipe) VALUES (?, ?, 'Toko Barcode Gabung Uji', 'pusat')`, toko, "BG"+tag)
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
			`DELETE x FROM produk_mobil x JOIN produk p ON p.id = x.produk_id WHERE p.store_id = ?`,
			`DELETE FROM produk WHERE store_id = ?`,
			`DELETE FROM nama_produk WHERE store_id = ?`,
			`DELETE FROM merk WHERE store_id = ?`,
			`DELETE FROM mobil WHERE store_id = ?`,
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
	mobilID := u()
	exec(`INSERT INTO mobil (id, store_id, nama, nama_layar, nama_barcode) VALUES (?, ?, 'Daihatsu Sigra', 'SIGRA', 'SGR')`, mobilID, toko)
	exec(`INSERT INTO produk_mobil (id, produk_id, mobil_id, tahun_dari, tahun_sampai, tipe, urutan) VALUES (?, ?, ?, 1976, 1988, 'd', 0)`,
		u(), produk, mobilID)
	b2, b3 := u(), u()
	exec(`INSERT INTO stok_masuk (id, store_id, produk_merk_id, harga_modal, jumlah, sisa, tanggal_masuk, barcode)
		VALUES (?, ?, ?, 3000, 5, 5, '2026-01-01', 'KRMRA1B1'), (?, ?, ?, 3000, 5, 5, '2026-01-02', 'KRMRA1B2'),
		       (?, ?, ?, 3000, 5, 5, '2026-01-03', 'KRMRA1B3')`, batch, toko, pm, b2, toko, pm, b3, toko, pm)

	hash, _ := auth.HashPassword("rahasia123")
	id, uname := u(), "uji_bg_"+tag
	exec(`INSERT INTO users (id, store_id, nama, username, password, role) VALUES (?, ?, 'Penjual BG', ?, ?, 'penjualan')`, id, toko, uname, hash)
	exec(`INSERT INTO akses_toko (user_id, store_id, peran) VALUES (?, ?, 'khusus')`, id, toko)
	exec(`INSERT INTO akses_panel (user_id, store_id, panel) VALUES (?, ?, 'penjualan')`, id, toko)
	code, out := call("POST", "/api/v1/auth/login", "", map[string]string{"username": uname, "password": "rahasia123", "aplikasi": "penjualan"})
	if code != 200 {
		t.Fatalf("login: %d %v", code, out)
	}
	penjual := out["data"].(map[string]any)["token"].(string)

	// Daftar barang penjualan: tiap barcode membawa modal & tanggal masuknya (popup modal per barcode).
	_, out = call("GET", "/api/v1/penjualan/cari?q=Kampas", penjual, nil)
	var batchCari []any
	for _, x := range out["data"].([]any) {
		if m := x.(map[string]any); m["produk_merk_id"] == pm {
			batchCari = m["batch"].([]any)
		}
	}
	if len(batchCari) != 3 {
		t.Fatalf("batch di daftar penjualan: %v", batchCari)
	}
	for _, x := range out["data"].([]any) {
		if m := x.(map[string]any); m["produk_merk_id"] == pm &&
			(m["mobil"] != "SIGRA 76-88 d" || m["mobil_lengkap"] != "Daihatsu Sigra 1976-1988 d") {
			t.Errorf("mobil singkat / lengkap: %v / %v", m["mobil"], m["mobil_lengkap"])
		}
	}
	if b := batchCari[1].(map[string]any); b["barcode"] != "KRMRA1B2" || b["modal_angka"] != float64(3000) || b["tanggal"] != "2026-01-02" {
		t.Errorf("modal & tanggal per barcode: %v", b)
	}

	// Pilih barcode B2 & B3 (B1 tidak): jual 7 → B2 habis 5, B3 berkurang 2, B1 utuh; satu baris transaksi.
	code, out = call("POST", "/api/v1/penjualan/kirim", penjual, map[string]any{
		"metode": "cash", "terminal": "2", "idem_key": "bg-" + tag,
		"items": []map[string]any{{"produk_merk_id": pm, "qty": 7, "harga_satuan": 5000,
			"barcode_batch_list": []string{"KRMRA1B3", "KRMRA1B2"}}}})
	if code != 200 {
		t.Fatalf("kirim nota: %d %v", code, out)
	}
	nota := out["data"].(map[string]any)["id"].(string)
	var baris int
	db.QueryRow(`SELECT COUNT(*) FROM penjualan_item WHERE penjualan_id = ?`, nota).Scan(&baris)
	if baris != 1 {
		t.Errorf("baris transaksi: %d, mau 1", baris)
	}
	for id, mau := range map[string]int{batch: 5, b2: 0, b3: 3} {
		var n int
		db.QueryRow(`SELECT sisa FROM stok_masuk WHERE id = ?`, id).Scan(&n)
		if n != mau {
			t.Errorf("sisa batch: %d, mau %d", n, mau)
		}
	}
	// Melebihi stok barcode yang dipilih (B3 sisa 3) ditolak.
	if code, _ := call("POST", "/api/v1/penjualan/kirim", penjual, map[string]any{
		"metode": "cash", "terminal": "2", "idem_key": "bg2-" + tag,
		"items": []map[string]any{{"produk_merk_id": pm, "qty": 4, "harga_satuan": 5000,
			"barcode_batch_list": []string{"KRMRA1B3"}}}}); code != 409 {
		t.Errorf("melebihi stok barcode dipilih: %d, mau 409", code)
	}
	// Pcs per barcode (popup jumlah): B3 2 pcs + B1 1 pcs → masing-masing berkurang sesuai pilihan, bukan FIFO.
	if code, out := call("POST", "/api/v1/penjualan/kirim", penjual, map[string]any{
		"metode": "cash", "terminal": "2", "idem_key": "bg3-" + tag,
		"items": []map[string]any{{"produk_merk_id": pm, "qty": 3, "harga_satuan": 5000,
			"barcode_qty": []map[string]any{{"barcode": "KRMRA1B3", "qty": 2}, {"barcode": "KRMRA1B1", "qty": 1}}}}}); code != 200 {
		t.Fatalf("jual per barcode: %d %v", code, out)
	}
	for id, mau := range map[string]int{batch: 4, b3: 1} {
		var n int
		db.QueryRow(`SELECT sisa FROM stok_masuk WHERE id = ?`, id).Scan(&n)
		if n != mau {
			t.Errorf("sisa batch setelah jual per barcode: %d, mau %d", n, mau)
		}
	}
	if code, _ := call("POST", "/api/v1/penjualan/kirim", penjual, map[string]any{
		"metode": "cash", "terminal": "2", "idem_key": "bg4-" + tag,
		"items": []map[string]any{{"produk_merk_id": pm, "qty": 3, "harga_satuan": 5000,
			"barcode_qty": []map[string]any{{"barcode": "KRMRA1B1", "qty": 1}}}}}); code != 400 {
		t.Errorf("jumlah per barcode != Pcs: %d, mau 400", code)
	}
}
