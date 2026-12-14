package main

import (
	"bytes"
	"encoding/json"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"

	"github.com/rakapos/backend/internal/auth"
	"github.com/rakapos/backend/internal/config"
)

// Import Excel: harga pasaran lainnya, harga per mobil, stok ideal minimal, dan koma desimal di nama mobil.
func TestImportKatalogKolomBaru(t *testing.T) {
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
		_ = json.NewEncoder(&buf).Encode(body)
		req := httptest.NewRequest(method, path, &buf)
		req.Header.Set("Content-Type", "application/json")
		req.Header.Set("Authorization", "Bearer "+token)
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
	toko, user := uuid.NewString(), uuid.NewString()
	tag := toko[:6]
	exec(`INSERT INTO stores (id, kode, nama, tipe) VALUES (?, ?, 'Toko Import Uji', 'pusat')`, toko, "IM"+tag)
	t.Cleanup(func() {
		for _, q := range []string{
			`DELETE FROM riwayat_ubah WHERE store_id = ?`, `DELETE FROM stok_masuk WHERE store_id = ?`,
			`DELETE pm FROM produk_merk pm JOIN produk p ON p.id = pm.produk_id WHERE p.store_id = ?`,
			`DELETE pm FROM produk_mobil pm JOIN produk p ON p.id = pm.produk_id WHERE p.store_id = ?`,
			`DELETE FROM produk WHERE store_id = ?`, `DELETE FROM nama_produk WHERE store_id = ?`,
			`DELETE FROM mobil WHERE store_id = ?`, `DELETE FROM merk WHERE store_id = ?`,
			`DELETE FROM nama_pasaran WHERE store_id = ?`, `DELETE FROM users WHERE store_id = ?`,
			`DELETE FROM stores WHERE id = ?`,
		} {
			if _, err := db.Exec(q, toko); err != nil {
				t.Errorf("bersih-bersih %s: %v", q, err)
			}
		}
	})
	hash, _ := auth.HashPassword("rahasia123")
	exec(`INSERT INTO users (id, store_id, nama, username, password, role, pemilik) VALUES (?, ?, 'Uji', ?, ?, 'admin', 1)`,
		user, toko, "uji_im_"+tag, hash)
	code, out := call("POST", "/api/v1/auth/login", "", map[string]string{
		"username": "uji_im_" + tag, "password": "rahasia123", "aplikasi": "admin", "store_id": toko})
	if code != 200 {
		t.Fatalf("login: %d %v", code, out)
	}
	token := out["data"].(map[string]any)["token"].(string)

	type m = map[string]any
	impor := func(baris m) (int, map[string]any) {
		return call("POST", "/api/v1/katalog/import", token, m{"rows": []m{baris}})
	}
	dasar := func() m {
		return m{"nama_produk": "Lampu Depan", "mobil": "PTH 2,5 P.UP RH, Sigra 10-15", "merk": "DNY", "baris_excel": 5}
	}
	b := dasar()
	b["jumlah"], b["harga_modal"], b["harga_pasaran"] = 1, 300000, 400000
	b["stok_ideal_minimal"] = 4
	b["harga_lain"] = []m{{"nama": "Bengkel", "harga": 380000}, {"nama": "Grosir", "harga": 350000}}
	b["harga_mobil"] = []m{{"nama": "PTH 2,5 P.UP RH", "harga": 410000}}
	if code, out := impor(b); code != 200 {
		t.Fatalf("import: %d %v", code, out)
	}
	angka := func(q string) (n int) {
		t.Helper()
		if err := db.QueryRow(q, toko).Scan(&n); err != nil {
			t.Fatal(q, err)
		}
		return
	}
	cek := func(nama, q string, mau int) {
		t.Helper()
		if n := angka(q); n != mau {
			t.Errorf("%s = %d, mau %d", nama, n, mau)
		}
	}
	const pm = ` FROM produk_merk pm JOIN produk p ON p.id = pm.produk_id `
	const lain = pm + `JOIN produk_merk_harga_lain x ON x.produk_merk_id = pm.id WHERE p.store_id = ? `
	const mobil = pm + `JOIN produk_merk_harga_mobil x ON x.produk_merk_id = pm.id JOIN mobil mo ON mo.id = x.mobil_id WHERE p.store_id = ? `
	cek("jumlah mobil", `SELECT COUNT(*) FROM mobil WHERE store_id = ?`, 2)
	cek("modal", `SELECT harga_modal FROM stok_masuk WHERE store_id = ?`, 300000)
	cek("stok ideal ikut minimal", `SELECT stok_ideal`+pm+`WHERE p.store_id = ?`, 4)
	cek("nama pasaran dibuat", `SELECT COUNT(*) FROM nama_pasaran WHERE store_id = ?`, 2)
	cek("bengkel", `SELECT x.harga`+lain+`AND x.nama = 'Bengkel'`, 380000)
	cek("per mobil", `SELECT x.harga`+mobil+`AND mo.nama = 'PTH 2,5 P.UP RH'`, 410000)

	// Import ulang: yang disebut berubah, yang lain tetap.
	b = dasar()
	b["harga_lain"] = []m{{"nama": "bengkel", "harga": 390000}}
	b["harga_mobil"] = []m{{"nama": "sigra 10-15", "harga": 420000}}
	if code, out := impor(b); code != 200 {
		t.Fatalf("import ulang: %d %v", code, out)
	}
	cek("produk tidak dobel", `SELECT COUNT(*) FROM produk WHERE store_id = ?`, 1)
	cek("bengkel baru", `SELECT x.harga`+lain+`AND x.nama = 'Bengkel'`, 390000)
	cek("grosir tetap", `SELECT x.harga`+lain+`AND x.nama = 'Grosir'`, 350000)
	cek("harga mobil", `SELECT COUNT(*)`+mobil, 2)

	// Tahun di dalam rentang yang sudah ada masuk ke produk yang sama; tipe tersimpan; nama stiker lengkap.
	for _, x := range []string{"Avanza 2022, Panther 2.5 2015-2020", "Panther 2.5 2017", "Avanza 2016-2020 G"} {
		if code, out := impor(m{"nama_produk": "Lampu Kanan", "mobil": x, "merk": "DNY", "jumlah": 1, "harga_modal": 300000}); code != 200 {
			t.Fatalf("import %s: %d %v", x, code, out)
		} else if x == "Panther 2.5 2017" {
			l := out["data"].(map[string]any)["label"].([]any)[0].(map[string]any)
			if l["mobil"] != "AVANZA 22, PANTHER 2.5 15" {
				t.Errorf("stiker: %v", l["mobil"])
			}
		}
	}
	cek("produk lampu kanan", `SELECT COUNT(*) FROM produk p JOIN nama_produk n ON n.id = p.nama_produk_id WHERE n.nama = 'Lampu Kanan' AND p.store_id = ?`, 2)
	cek("tipe G", `SELECT COUNT(*) FROM produk_mobil x JOIN produk p ON p.id = x.produk_id WHERE x.tipe = 'G' AND x.tahun_sampai = 2020 AND p.store_id = ?`, 1)
	cek("mobil tanpa tahun di namanya", `SELECT COUNT(*) FROM mobil WHERE store_id = ?`, 4)

	// Template dengan kolom Kata Kunci, Tahun, Type terpisah (contoh dari pemilik).
	if code, out := impor(m{"nama_produk": "Kampas Rem", "kata_kunci": "Brake Pad, (Sepatu Rem), Kampas Ban",
		"mobil": "Panther New, Avanza, Innova", "tahun_mobil": "0, 2015, 16-20", "tipe_mobil": "2.5, 0, G", "merk": "RCA",
		"harga_pasaran": 25000, "harga_lain": []m{{"nama": "Bengkel", "harga": 20000}, {"nama": "Oper Toko", "harga": 15000}},
		"harga_mobil": []m{{"nama": "Panther", "harga": 35000}, {"nama": "Innova", "harga": 30000}}}); code != 200 {
		t.Fatalf("import kata kunci: %d %v", code, out)
	}
	cek("harga Panther New", `SELECT x.harga`+mobil+`AND mo.nama = 'Panther New'`, 35000)
	// Kata biasa bisa digabung; yang dalam kurung hanya ketemu kalau dicari sendiri.
	for q, ada := range map[string]bool{
		"brake pad": true, "brake pad avanza": true, "avanza BRAKE rca": true, "kampas rem innova": true, "kampas ban": true,
		"sepatu rem": true, "Sepatu": true, "sepatu rem avanza": false, "brake sepatu": false,
		"kampas pad": true, "brake ban": true, "sepatu pad": false, "kampas sepatu": false,
		"innova 2018": true, "kampas innova 18 g": true, "innova 2021": false, "innova 17-19": true, "avanza 2015 brake": true,
		"avanza 2018 brake": false, "panther new 2.5": true, "brake xenia": false,
	} {
		for _, path := range []string{"/api/v1/katalog?q=", "/api/v1/penjualan/cari?q="} {
			code, out := call("GET", path+url.QueryEscape(q), token, nil)
			b, _ := json.Marshal(out["data"])
			if got := strings.Contains(string(b), "Kampas Rem"); code != 200 || got != ada {
				t.Errorf("%s%s: ketemu=%v, mau %v", path, q, got, ada)
			}
		}
	}

	// Mobil yang tidak ada di kolom Mobil & ideal di bawah minimal ditolak, dengan nomor baris Excel.
	b = dasar()
	b["harga_mobil"] = []m{{"nama": "Avanza", "harga": 1000}}
	if code, out := impor(b); code != 400 {
		t.Errorf("mobil asing: %d %v", code, out)
	}
	b = dasar()
	b["stok_ideal"], b["stok_ideal_minimal"] = 2, 5
	if code, out := impor(b); code != 400 {
		t.Errorf("ideal < minimal: %d %v", code, out)
	}
}
