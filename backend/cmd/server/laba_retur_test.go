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

// Laba Kotor = Omset (sesudah retur) − (modal terjual − modal barang retur). Retur tidak terpotong dobel; barang retur
// masuk stok lagi ke batch asal dan dicatat di tanggal retur. Retur lewat API sungguhan (POST /retur-customer).
func TestLabaKotorRetur(t *testing.T) {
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
	u := func() string { return uuid.NewString() }
	hash, _ := auth.HashPassword("rahasia123")
	hari := time.Now().Format("2006-01-02")
	kemarin := time.Now().AddDate(0, 0, -1)

	// kasus menyiapkan toko baru dengan 1 barang (modal 100.000/pcs di satu batch), menjual 3 pcs (1 x 120.000 dan
	// 2 x 150.000) pada waktuJual, lalu meretur 1 pcs seharga 120.000 hari ini. Kembalian: laporan hari ini.
	kasus := func(t *testing.T, waktuJual time.Time, jualBanyak bool) (rincian map[string]any, sisaBatch int) {
		exec := func(q string, args ...any) {
			t.Helper()
			if _, err := db.Exec(q, args...); err != nil {
				t.Fatal(err)
			}
		}
		tag := u()[:6]
		toko := u()
		exec(`INSERT INTO stores (id, kode, nama, tipe) VALUES (?, ?, 'Toko Laba', 'pusat')`, toko, "LR"+tag)
		t.Cleanup(func() {
			for _, q := range []string{
				`DELETE FROM retur_customer WHERE store_id = ?`,
				`DELETE s FROM penjualan_item_stok s JOIN penjualan_item i ON i.id = s.item_id JOIN penjualan p ON p.id = i.penjualan_id WHERE p.store_id = ?`,
				`DELETE i FROM penjualan_item i JOIN penjualan p ON p.id = i.penjualan_id WHERE p.store_id = ?`,
				`DELETE FROM penjualan WHERE store_id = ?`,
				`DELETE FROM stok_masuk WHERE store_id = ?`,
				`DELETE pm FROM produk_merk pm JOIN produk p ON p.id = pm.produk_id WHERE p.store_id = ?`,
				`DELETE FROM produk WHERE store_id = ?`,
				`DELETE FROM nama_produk WHERE store_id = ?`,
				`DELETE FROM merk WHERE store_id = ?`,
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
		uid, uname := u(), "uji_lr_"+u()[:8]
		exec(`INSERT INTO users (id, store_id, nama, username, password, role) VALUES (?, ?, 'Uji Laba', ?, ?, 'admin')`, uid, toko, uname, hash)
		if err := auth.IsiAksesPeran(t.Context(), db, uid, toko, auth.RoleAdmin); err != nil {
			t.Fatal(err)
		}
		code, out := call("POST", "/api/v1/auth/login", "", map[string]string{"username": uname, "password": "rahasia123", "aplikasi": "admin"})
		if code != 200 {
			t.Fatalf("login: %d %v", code, out)
		}
		token := out["data"].(map[string]any)["token"].(string)

		np, merk, produk, pm, batch := u(), u(), u(), u(), u()
		exec(`INSERT INTO nama_produk (id, store_id, nama, kode_barcode) VALUES (?, ?, ?, 'LN')`, np, toko, "Kampas LR "+tag)
		exec(`INSERT INTO merk (id, store_id, nama, kode_barcode) VALUES (?, ?, 'MerkLR', 'LM')`, merk, toko)
		exec(`INSERT INTO produk (id, store_id, nama_produk_id) VALUES (?, ?, ?)`, produk, toko, np)
		exec(`INSERT INTO produk_merk (id, produk_id, merk_id) VALUES (?, ?, ?)`, pm, produk, merk)
		exec(`INSERT INTO stok_masuk (id, store_id, produk_merk_id, harga_modal, jumlah, sisa, tanggal_masuk, barcode)
			VALUES (?, ?, ?, 100000, 10, 7, CURDATE(), ?)`, batch, toko, pm, "LRB"+tag)

		// Nota: 1 x 120.000 (item A) dan, kalau jualBanyak, 2 x 150.000 (item B). Modal dari batch 100.000/pcs.
		nota, itemA, itemB := u(), u(), u()
		total := int64(120000)
		if jualBanyak {
			total = 420000
		}
		exec(`INSERT INTO penjualan (id, store_id, no_nota, kasir_id, metode, subtotal, jasa, total, bayar, status, created_at)
			VALUES (?, ?, ?, ?, 'cash', ?, 0, ?, ?, 'lunas', ?)`, nota, toko, "LR"+tag, uid, total, total, total, waktuJual)
		exec(`INSERT INTO penjualan_item (id, penjualan_id, produk_merk_id, nama_produk, mobil, merk, qty, harga_satuan, total, modal_total)
			VALUES (?, ?, ?, 'Kampas', '', 'MerkLR', 1, 120000, 120000, 100000)`, itemA, nota, pm)
		exec(`INSERT INTO penjualan_item_stok (id, item_id, stok_masuk_id, qty, harga_modal) VALUES (?, ?, ?, 1, 100000)`, u(), itemA, batch)
		if jualBanyak {
			exec(`INSERT INTO penjualan_item (id, penjualan_id, produk_merk_id, nama_produk, mobil, merk, qty, harga_satuan, total, modal_total)
				VALUES (?, ?, ?, 'Kampas', '', 'MerkLR', 2, 150000, 300000, 200000)`, itemB, nota, pm)
			exec(`INSERT INTO penjualan_item_stok (id, item_id, stok_masuk_id, qty, harga_modal) VALUES (?, ?, ?, 2, 100000)`, u(), itemB, batch)
		}

		// Retur 1 pcs item A (120.000) hari ini.
		code, out = call("POST", "/api/v1/retur-customer", token, map[string]any{
			"metode": "cash", "items": []map[string]any{{"penjualan_item_id": itemA, "qty": 1}}})
		if code != 200 {
			t.Fatalf("retur: %d %v", code, out)
		}
		if err := db.QueryRow(`SELECT sisa FROM stok_masuk WHERE id = ?`, batch).Scan(&sisaBatch); err != nil {
			t.Fatal(err)
		}
		// Grafik (kemarin s.d. hari ini) harus sama dengan ringkasan rentang yang sama.
		dariKemarin := kemarin.Format("2006-01-02")
		code, out = call("GET", "/api/v1/laporan?dari="+dariKemarin+"&sampai="+hari, token, nil)
		if code != 200 {
			t.Fatalf("laporan 2 hari: %d %v", code, out)
		}
		var grafik int64
		for _, x := range out["data"].(map[string]any)["grafik"].([]any) {
			grafik += int64(x.(map[string]any)["laba_kotor"].(float64))
		}
		if ringkas := int64(out["data"].(map[string]any)["rincian"].(map[string]any)["laba_kotor"].(float64)); grafik != ringkas {
			t.Errorf("laba kotor grafik %d != ringkasan %d", grafik, ringkas)
		}
		code, out = call("GET", "/api/v1/laporan?dari="+hari+"&sampai="+hari, token, nil)
		if code != 200 {
			t.Fatalf("laporan: %d %v", code, out)
		}
		return out["data"].(map[string]any)["rincian"].(map[string]any), sisaBatch
	}
	angka := func(m map[string]any, k string) int64 {
		if v, ok := m[k].(float64); ok {
			return int64(v)
		}
		return int64(m[k].(map[string]any)["total"].(float64))
	}

	t.Run("jual dan retur hari ini: laba 100.000", func(t *testing.T) {
		r, sisa := kasus(t, time.Now(), true)
		// Omset 420.000 − 120.000 = 300.000; Modal 300.000 − 100.000 = 200.000; Laba 100.000.
		if o := angka(r, "pendapatan"); o != 300000 {
			t.Errorf("omset = %d, mau 300000", o)
		}
		if m := angka(r, "modal") - angka(r, "modal_retur"); m != 200000 {
			t.Errorf("modal barang = %d, mau 200000", m)
		}
		if l := angka(r, "laba_kotor"); l != 100000 {
			t.Errorf("laba kotor = %d, mau 100000", l)
		}
		if l := angka(r, "laba_bersih"); l != 100000 { // tanpa pengeluaran operasional
			t.Errorf("laba bersih = %d, mau 100000", l)
		}
		if sisa != 8 {
			t.Errorf("barang retur tidak masuk stok lagi: sisa batch %d, mau 8", sisa)
		}
		// Retur di hari yang sama: tidak ada baris Laba Barang Retur.
		if b, m := angka(r, "retur_beda_hari"), angka(r, "modal_retur_beda_hari"); b != 0 || m != 0 {
			t.Errorf("retur hari yang sama terhitung beda hari: %d / %d", b, m)
		}
	})

	t.Run("hanya retur dari penjualan kemarin: laba -20.000", func(t *testing.T) {
		r, sisa := kasus(t, kemarin, false)
		// Hari ini: Omset −120.000; Modal 0 − 100.000 = −100.000; Laba −20.000.
		if o := angka(r, "pendapatan"); o != -120000 {
			t.Errorf("omset = %d, mau -120000", o)
		}
		if l := angka(r, "laba_kotor"); l != -20000 {
			t.Errorf("laba kotor = %d, mau -20000", l)
		}
		// Popup: Omset 0, Modal Barang 0, Laba Barang Retur −20.000.
		beda, modalBeda := angka(r, "retur_beda_hari"), angka(r, "modal_retur_beda_hari")
		if beda != 120000 || modalBeda != 100000 {
			t.Errorf("retur beda hari = %d / modal %d, mau 120000 / 100000", beda, modalBeda)
		}
		omsetLK := angka(r, "pendapatan") + beda
		modalLK := angka(r, "modal") - (angka(r, "modal_retur") - modalBeda)
		if omsetLK != 0 || modalLK != 0 || -(beda-modalBeda) != -20000 || omsetLK-modalLK-(beda-modalBeda) != angka(r, "laba_kotor") {
			t.Errorf("baris popup: omset %d, modal %d, laba retur %d", omsetLK, modalLK, -(beda - modalBeda))
		}
		if sisa != 8 {
			t.Errorf("barang retur tidak masuk stok lagi: sisa batch %d, mau 8", sisa)
		}
	})
}
