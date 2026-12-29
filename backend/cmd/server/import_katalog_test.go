package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"
	"time"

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
			`DELETE FROM kode_harga WHERE store_id = ?`,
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
		return call("POST", "/api/v1/katalog/import", token, m{"rows": []m{baris}, "sudah_ada": "tambah"})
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

	// Import banyak baris lalu Lokasi Barang mengisi rak tiap stok (PUT /stok/:id), seperti di toko.
	var rows []m
	for i := range 45 {
		rows = append(rows, m{"nama_produk": "Lampu Uji", "mobil": fmt.Sprintf("Mobil Uji %d", i), "merk": "DNY", "jumlah": 1 + i%3, "harga_modal": 300000})
	}
	mulai := time.Now()
	code, out = call("POST", "/api/v1/katalog/import", token, m{"rows": rows})
	if code != 200 {
		t.Fatalf("import 45 baris: %d %v", code, out)
	}
	t.Logf("import 45 baris: %v", time.Since(mulai))
	for _, l := range out["data"].(map[string]any)["label"].([]any) {
		id := l.(map[string]any)["stok_id"].(string)
		if code, out := call("PUT", "/api/v1/stok/"+id, token, m{"rak": "D8.7"}); code != 200 {
			t.Fatalf("isi rak: %d %v", code, out)
		}
	}
	cek("rak terisi", `SELECT COUNT(*) FROM stok_masuk WHERE store_id = ? AND rak = 'D8.7'`, 45)

	// File yang sama diimport lagi: tidak boleh menambah stok tanpa pilihan pengguna.
	stok := `SELECT COUNT(*) FROM stok_masuk WHERE store_id = ?`
	awal := angka(stok)
	kirim := func(mode string, rows []m) (int, m) {
		code, out := call("POST", "/api/v1/katalog/import", token, m{"rows": rows, "sudah_ada": mode})
		d, _ := out["data"].(m)
		return code, d
	}
	if code, _ := kirim("", rows); code != 409 {
		t.Errorf("aplikasi lama, file sama: %d", code)
	}
	if code, d := kirim("tanya", rows); code != 200 || len(d["sudah_ada"].([]any)) != 45 {
		t.Errorf("tanya: %d %v", code, d)
	}
	cek("stok setelah ditanya", stok, awal)
	lebih := append(append([]m{}, rows...), m{"nama_produk": "Lampu Uji", "mobil": "Mobil Uji Baru", "merk": "DNY", "jumlah": 2, "harga_modal": 1000},
		m{"nama_produk": "Lampu Uji", "mobil": "Mobil Uji 0", "merk": "DNY", "jumlah": 1, "harga_modal": 1000})
	if code, d := kirim("lewati", lebih); code != 200 || d["dilewati"] != 45.0 || len(d["label"].([]any)) != 2 {
		t.Errorf("lewati: %d %v", code, d)
	} else if l := d["label"].([]any)[0].(m); l["mobil"] != "MOBIL UJI BARU" || l["baris"] != 45.0 {
		t.Errorf("label: %v", l)
	}
	cek("hanya yang belum masuk", stok, awal+2)
	if code, _ := kirim("tambah", rows[:3]); code != 200 {
		t.Errorf("tambah: %d", code)
	}
	cek("barang datang lagi", stok, awal+5)

	// Nama yang hanya beda spasi dobel & huruf besar/kecil = nama yang sama, termasuk data lama yang belum rapi.
	exec(`INSERT INTO nama_produk (id, store_id, nama, kode_barcode) VALUES (UUID(), ?, 'Hanger  Ekstra', 'H9')`, toko)
	for i, x := range [][2]string{{"HANGER EKSTRA", "NKR 71"}, {" Hanger   Ekstra ", "NKR  71"}, {"Hanger\u00a0Ekstra", "nkr 71"}, {"Rem  Tangan", "NKR 71"}, {"Rem Tangan", "NKR 71"}} {
		if code, d := kirim("tanya", []m{{"nama_produk": x[0], "mobil": x[1], "merk": " DNY ", "jumlah": 20 + i}}); code != 200 || len(d["label"].([]any)) != 1 {
			t.Fatalf("import %q: %d %v", x[0], code, d)
		}
	}
	cek("nama hanger", `SELECT COUNT(*) FROM nama_produk WHERE store_id = ? AND nama LIKE 'hanger%'`, 1)
	cek("produk hanger", `SELECT COUNT(*) FROM produk p JOIN nama_produk n ON n.id = p.nama_produk_id WHERE p.store_id = ? AND n.nama LIKE 'hanger%'`, 1)
	cek("stok hanger", `SELECT SUM(s.sisa) FROM stok_masuk s JOIN produk_merk pm ON pm.id = s.produk_merk_id JOIN produk p ON p.id = pm.produk_id
		JOIN nama_produk n ON n.id = p.nama_produk_id WHERE p.store_id = ? AND n.nama LIKE 'hanger%'`, 63)
	cek("nama baru dirapikan", `SELECT COUNT(*) FROM nama_produk WHERE store_id = ? AND CHAR_LENGTH(nama) = 10 AND nama = 'Rem Tangan'`, 1)
	if code, out := call("POST", "/api/v1/master/produk", token, m{"nama": "hanger ekstra"}); code != 409 {
		t.Errorf("tambah nama kembar: %d %v", code, out)
	}
	exec(`INSERT INTO nama_produk (id, store_id, nama, kode_barcode) VALUES (UUID(), ?, 'HANGER EKSTRA', 'H8')`, toko)
	var idHanger string
	if err := db.QueryRow(`SELECT id FROM nama_produk WHERE store_id = ? AND kode_barcode = 'H9'`, toko).Scan(&idHanger); err != nil {
		t.Fatal(err)
	}
	if code, out := call("PUT", "/api/v1/master/produk/"+idHanger, token, m{"nama": "Hanger  Ekstra", "kode_barcode": "H9", "kata_kunci": "gantungan"}); code != 200 {
		t.Errorf("ubah kata kunci nama lama: %d %v", code, out)
	}
	awal = angka(stok) - 5

	// Satu baris gagal di tengah: tidak ada yang tersimpan, termasuk nama baru.
	panjang := strings.Repeat("x", 400)
	if code, d := kirim("tanya", []m{{"nama_produk": "Batal Uji", "merk": "DNY", "jumlah": 1}, {"nama_produk": panjang, "merk": "DNY", "jumlah": 1}}); code == 200 {
		t.Errorf("baris rusak diterima: %v", d)
	}
	cek("stok batal", stok, awal+5)
	cek("nama batal", `SELECT COUNT(*) FROM nama_produk WHERE store_id = ? AND nama = 'Batal Uji'`, 0)

	// Tombol tertekan berkali-kali / kiriman ulang bersamaan: hanya satu yang menambah stok.
	hasil := make(chan string, 4)
	for range 4 {
		go func() {
			code, out := call("POST", "/api/v1/katalog/import", token, m{"sudah_ada": "tanya",
				"rows": []m{{"nama_produk": "Balapan", "mobil": "Mobil Balap", "merk": "DNY", "jumlah": 7}}})
			d, _ := out["data"].(m)
			_, ditanya := d["sudah_ada"]
			hasil <- fmt.Sprint(code, ditanya)
		}()
	}
	n := map[string]int{}
	for range 4 {
		n[<-hasil]++
	}
	if n["200 false"] != 1 || n["200 true"] != 3 {
		t.Errorf("bersamaan: %v", n)
	}
	cek("stok bersamaan", `SELECT COUNT(*) FROM stok_masuk WHERE jumlah = 7 AND store_id = ?`, 1)

	// Kode mobil 2 karakter habis di tengah file: panjangnya ditambah sendiri dan semua baris masuk sekali.
	const huruf = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ"
	var isi []string
	var args []any
	for i := range len(huruf) * len(huruf) {
		k := string(huruf[i/len(huruf)]) + string(huruf[i%len(huruf)])
		isi, args = append(isi, "(UUID(), ?, ?, ?, ?, ?)"), append(args, toko, "Penuh "+k, "Penuh "+k, "PENUH "+k, k)
	}
	exec(`DELETE pm FROM produk_mobil pm JOIN produk p ON p.id = pm.produk_id WHERE p.store_id = ?`, toko)
	exec(`DELETE x FROM produk_merk_harga_mobil x JOIN mobil mo ON mo.id = x.mobil_id WHERE mo.store_id = ?`, toko)
	exec(`DELETE FROM mobil WHERE store_id = ?`, toko)
	exec(`INSERT INTO mobil (id, store_id, nama, nama_layar, nama_barcode, kode_barcode) VALUES `+strings.Join(isi, ", "), args...)
	if code, out := call("GET", "/api/v1/master/mobil/kode-saran?nama=Baru", token, nil); code != 200 || out["data"].(m)["kode"] != "" {
		t.Errorf("saran saat kode habis: %d %v", code, out)
	}
	awal = angka(stok)
	code, d := kirim("tanya", []m{
		{"nama_produk": "Kode Habis", "mobil": "Penuh AA", "merk": "DNY", "jumlah": 1, "harga_modal": 50000, "harga_pasaran": 75000},
		{"nama_produk": "Kode Habis", "mobil": "Mobil Setelah Habis", "merk": "DNY", "jumlah": 1, "harga_modal": 50000}})
	if code != 200 || len(d["label"].([]any)) != 2 {
		t.Fatalf("import saat kode habis: %d %v", code, d)
	}
	for _, l := range d["label"].([]any) {
		if bc := l.(m)["barcode"].(string); len(bc) != 12 {
			t.Errorf("barcode %q, mau 12 karakter", bc)
		}
	}
	cek("stok kode habis", stok, awal+2)
	cek("panjang kode mobil", `SELECT panjang_kode_mobil FROM stores WHERE id = ?`, 3)
	cek("kode mobil baru", `SELECT CHAR_LENGTH(kode_barcode) FROM mobil WHERE store_id = ? AND nama = 'Mobil Setelah Habis'`, 3)

	// Layar penjualan menerima harga pasaran & modal per barcode dalam bentuk kode.
	exec(`INSERT INTO kode_harga (store_id, jenis, huruf, angka) VALUES (?, 'pasaran', 'G', '7'), (?, 'pasaran', 'E', '5'), (?, 'pasaran', 'M', '000'),
		(?, 'modal', 'E', '5'), (?, 'modal', 'J', '0'), (?, 'modal', 'L', '000')`, toko, toko, toko, toko, toko, toko)
	exec(`UPDATE stores SET kode_acak_modal = 0 WHERE id = ?`, toko)
	_, out = call("GET", "/api/v1/penjualan/cari?q="+url.QueryEscape("Kode Habis Penuh AA"), token, nil)
	if x := out["data"].([]any)[0].(m); x["harga_pasaran_kode"] != "GEM" || x["modal_kode"] != "ELJ" || x["batch"].([]any)[0].(m)["modal_kode"] != "ELJ" {
		t.Errorf("kode harga di penjualan: %v", x)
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
