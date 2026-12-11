package main

import (
	"bytes"
	"encoding/json"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"

	"github.com/rakapos/backend/internal/auth"
	"github.com/rakapos/backend/internal/config"
)

// Pengaturan Umum (PDF hal. 61): Recycle bin, History login akun, Hapus Data Penjualan (bersihkan data uji coba).
func TestRecycleLoginBersihkan(t *testing.T) {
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
	exec(`INSERT INTO stores (id, kode, nama, tipe) VALUES (?, ?, 'Toko Recycle Uji', 'pusat')`, toko, "RB"+tag)
	t.Cleanup(func() {
		for _, q := range []string{
			`DELETE FROM login_log WHERE store_id = ? OR username LIKE 'uji_rb_%'`,
			`DELETE FROM recycle_bin WHERE store_id = ?`,
			`DELETE i FROM retur_permintaan_item i JOIN retur_permintaan p ON p.id = i.permintaan_id WHERE p.store_id = ?`,
			`DELETE FROM retur_permintaan WHERE store_id = ?`,
			`DELETE FROM retur_customer WHERE store_id = ?`,
			`DELETE FROM bayar_bon WHERE store_id = ?`,
			`DELETE FROM stok_minus WHERE store_id = ?`,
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
			`DELETE FROM users WHERE store_id = ?`,
			`DELETE FROM stores WHERE id = ?`,
		} {
			db.Exec(q, toko)
		}
	})
	np, merk, produk, pm, batch := u(), u(), u(), u(), u()
	exec(`INSERT INTO nama_produk (id, store_id, nama, kode_barcode) VALUES (?, ?, 'Filter Recycle', 'FR')`, np, toko)
	exec(`INSERT INTO merk (id, store_id, nama, kode_barcode) VALUES (?, ?, 'MerkRB', 'RB')`, merk, toko)
	exec(`INSERT INTO produk (id, store_id, nama_produk_id) VALUES (?, ?, ?)`, produk, toko, np)
	exec(`INSERT INTO produk_merk (id, produk_id, merk_id, harga_pasaran) VALUES (?, ?, ?, 5000)`, pm, produk, merk)
	exec(`INSERT INTO stok_masuk (id, store_id, produk_merk_id, harga_modal, jumlah, sisa, tanggal_masuk, barcode)
		VALUES (?, ?, ?, 3000, 10, 10, '2026-01-01', 'FR1')`, batch, toko, pm)

	hash, _ := auth.HashPassword("rahasia123")
	login := func(panel, role, app string, panels ...string) string {
		t.Helper()
		id, uname := u(), "uji_rb_"+panel+"_"+tag
		exec(`INSERT INTO users (id, store_id, nama, username, password, role) VALUES (?, ?, ?, ?, ?, ?)`, id, toko, "Uji "+panel, uname, hash, role)
		exec(`INSERT INTO akses_toko (user_id, store_id, peran) VALUES (?, ?, 'khusus')`, id, toko)
		for _, p := range append([]string{panel}, panels...) {
			exec(`INSERT INTO akses_panel (user_id, store_id, panel) VALUES (?, ?, ?)`, id, toko, p)
		}
		code, out := call("POST", "/api/v1/auth/login", "", map[string]string{"username": uname, "password": "rahasia123", "aplikasi": app})
		if code != 200 {
			t.Fatalf("login %s: %d %v", panel, code, out)
		}
		return out["data"].(map[string]any)["token"].(string)
	}
	admin := login("pengaturan", "admin", "admin", "katalog", "laporan")
	penjual := login("penjualan", "penjualan", "penjualan")
	kasir := login("kasir", "kasir", "kasir")
	sisa := func() int {
		var n int
		db.QueryRow(`SELECT COALESCE(SUM(sisa), 0) FROM stok_masuk WHERE produk_merk_id = ?`, pm).Scan(&n)
		return n
	}

	// ---- History login: berhasil & gagal tercatat.
	call("POST", "/api/v1/auth/login", "", map[string]string{"username": "uji_rb_penjualan_" + tag, "password": "salah123", "aplikasi": "penjualan"})
	code, out := call("GET", "/api/v1/history-login", admin, nil)
	if code != 200 {
		t.Fatalf("history login: %d %v", code, out)
	}
	var berhasil, gagal int
	for _, x := range out["data"].([]any) {
		if x.(map[string]any)["berhasil"] == true {
			berhasil++
		} else {
			gagal++
		}
	}
	if berhasil < 3 || gagal < 1 {
		t.Errorf("history login: %d berhasil, %d gagal", berhasil, gagal)
	}
	if code, _ := call("GET", "/api/v1/history-login", penjual, nil); code != 403 {
		t.Errorf("akun penjualan lihat history login: %d, mau 403", code)
	}

	// ---- Penjualan: nota A (3 unit, lalu retur 1), nota B (2 unit, dibatalkan), nota C (1 unit, dihapus).
	kirim := func(qty int, kunci string) string {
		t.Helper()
		code, out := call("POST", "/api/v1/penjualan/kirim", penjual, map[string]any{"metode": "cash", "terminal": "1",
			"idem_key": kunci + tag, "items": []map[string]any{{"produk_merk_id": pm, "qty": qty, "harga_satuan": 5000}}})
		if code != 200 {
			t.Fatalf("kirim: %d %v", code, out)
		}
		return out["data"].(map[string]any)["id"].(string)
	}
	notaA := kirim(3, "a")
	call("POST", "/api/v1/kasir/"+notaA+"/bayar", kasir, map[string]any{"metode": "cash", "bayar": 15000})
	var itemA string
	db.QueryRow(`SELECT id FROM penjualan_item WHERE penjualan_id = ?`, notaA).Scan(&itemA)
	if code, out := call("POST", "/api/v1/retur-customer", admin, map[string]any{"metode": "cash",
		"items": []map[string]any{{"penjualan_item_id": itemA, "qty": 1}}}); code != 200 {
		t.Logf("retur langsung (admin tanpa panel pembukuan): %d %v", code, out)
		exec(`INSERT INTO akses_panel (user_id, store_id, panel) SELECT id, ?, 'pembukuan' FROM users WHERE username = ?`, toko, "uji_rb_pengaturan_"+tag)
		if code, out := call("POST", "/api/v1/retur-customer", admin, map[string]any{"metode": "cash",
			"items": []map[string]any{{"penjualan_item_id": itemA, "qty": 1}}}); code != 200 {
			t.Fatalf("retur: %d %v", code, out)
		}
	}
	notaB := kirim(2, "b")
	if code, out := call("POST", "/api/v1/kasir/"+notaB+"/batal", kasir, map[string]any{"alasan": "uji"}); code != 200 {
		t.Fatalf("batal: %d %v", code, out)
	}
	notaC := kirim(1, "c")
	call("POST", "/api/v1/kasir/"+notaC+"/bayar", kasir, map[string]any{"metode": "cash", "bayar": 5000})
	if sisa() != 10-3+1-1 {
		t.Fatalf("stok sebelum hapus: %d, mau 7", sisa())
	}

	// ---- Recycle bin: nota & customer (hapus lunak).
	exec(`INSERT INTO penjualan_item (id, penjualan_id, nama_produk, mobil, merk, qty, harga_satuan, total, modal_total)
		VALUES (?, ?, 'Tambahan', '', 'X', 1, 1000, 1000, 500)`, u(), notaC)
	exec(`UPDATE penjualan SET deleted_at = NOW(), deleted_by = NULL WHERE id = ?`, notaC)
	cust := u()
	exec(`INSERT INTO customer (id, store_id, nama, no_member, deleted_at) VALUES (?, ?, 'Customer Terhapus', ?, NOW())`, cust, toko, "RB"+tag)
	isi := func() map[string]map[string]any {
		t.Helper()
		code, out := call("GET", "/api/v1/recycle-bin", admin, nil)
		if code != 200 {
			t.Fatalf("recycle bin: %d %v", code, out)
		}
		m := map[string]map[string]any{}
		for _, x := range out["data"].([]any) {
			m[x.(map[string]any)["id"].(string)] = x.(map[string]any)
		}
		return m
	}
	if m := isi(); m["nota:"+notaC] == nil || m["customer:"+cust] == nil {
		t.Fatalf("isi recycle bin: %v", m)
	}
	if code, out := call("POST", "/api/v1/recycle-bin/nota:"+notaC+"/pulihkan", admin, nil); code != 200 {
		t.Fatalf("pulihkan nota: %d %v", code, out)
	}
	var terhapus bool
	db.QueryRow(`SELECT deleted_at IS NOT NULL FROM penjualan WHERE id = ?`, notaC).Scan(&terhapus)
	if terhapus {
		t.Error("nota belum pulih")
	}
	if code, _ := call("POST", "/api/v1/recycle-bin/customer:"+cust+"/pulihkan", admin, nil); code != 200 {
		t.Errorf("pulihkan customer: %d", code)
	}

	// ---- Recycle bin: hapus merk produk (beserta stoknya) lalu pulihkan → stok & rujukan nota kembali.
	if code, out := call("DELETE", "/api/v1/produk-merk/"+pm, admin, nil); code != 200 {
		t.Fatalf("hapus merk: %d %v", code, out)
	}
	if sisa() != 0 {
		t.Fatalf("stok setelah merk dihapus: %d", sisa())
	}
	var arsip string
	for id, x := range isi() {
		if strings.HasPrefix(id, "arsip:") && x["jenis"] == "Merk produk" {
			arsip = id
		}
	}
	if arsip == "" {
		t.Fatal("merk produk tidak masuk recycle bin")
	}
	if code, out := call("POST", "/api/v1/recycle-bin/"+arsip+"/pulihkan", admin, nil); code != 200 {
		t.Fatalf("pulihkan merk: %d %v", code, out)
	}
	var rujukan int
	db.QueryRow(`SELECT COUNT(*) FROM penjualan_item WHERE produk_merk_id = ?`, pm).Scan(&rujukan)
	if sisa() != 7 || rujukan != 3 {
		t.Fatalf("setelah pulih: stok %d (mau 7), item nota tersambung %d (mau 3)", sisa(), rujukan)
	}
	if code, _ := call("POST", "/api/v1/recycle-bin/"+arsip+"/pulihkan", admin, nil); code != 404 {
		t.Errorf("pulihkan dua kali: %d, mau 404", code)
	}

	// ---- Hapus Data Penjualan: password salah ditolak; stok kembali 10, nota & retur hilang.
	hari := time.Now().Format("2006-01-02")
	code, out = call("GET", "/api/v1/penjualan-bersihkan?dari="+hari+"&sampai="+hari, admin, nil)
	if code != 200 || out["data"].(map[string]any)["jumlah_nota"].(float64) != 3 {
		t.Fatalf("preview: %d %v", code, out)
	}
	if code, _ := call("POST", "/api/v1/penjualan-bersihkan", admin, map[string]any{"dari": hari, "sampai": hari, "password": "salah"}); code != 403 {
		t.Errorf("password salah: %d, mau 403", code)
	}
	code, out = call("POST", "/api/v1/penjualan-bersihkan", admin, map[string]any{"dari": hari, "sampai": hari, "password": "rahasia123"})
	if code != 200 {
		t.Fatalf("bersihkan: %d %v", code, out)
	}
	var nota, retur int
	db.QueryRow(`SELECT COUNT(*) FROM penjualan WHERE store_id = ?`, toko).Scan(&nota)
	db.QueryRow(`SELECT COUNT(*) FROM retur_customer WHERE store_id = ?`, toko).Scan(&retur)
	if sisa() != 10 || nota != 0 || retur != 0 {
		t.Fatalf("setelah bersihkan: stok %d (mau 10), nota %d, retur %d", sisa(), nota, retur)
	}
	if code, _ := call("POST", "/api/v1/penjualan-bersihkan", penjual, map[string]any{"dari": hari, "sampai": hari, "password": "rahasia123"}); code != 403 {
		t.Errorf("akun penjualan bersihkan: %d, mau 403", code)
	}
}
