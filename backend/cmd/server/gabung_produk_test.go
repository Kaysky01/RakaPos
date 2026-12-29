package main

import (
	"bytes"
	"encoding/json"
	"net/http/httptest"
	"slices"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"

	"github.com/rakapos/backend/internal/auth"
	"github.com/rakapos/backend/internal/config"
)

// Gabung barang dobel: stok, barcode, nota, order, opname, dan harga pindah ke barang tujuan; barang asal hilang.
func TestGabungProduk(t *testing.T) {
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
			t.Fatal(q, err)
		}
	}
	u := uuid.NewString

	// Tabel baru yang menunjuk produk_merk harus diputuskan cara gabungnya di katalog/gabung.go.
	ditangani := []string{"stok_masuk", "penjualan_item", "order_item", "retur_sales", "retur_customer", "kirim_toko_item",
		"minta_toko", "stok_minus", "stok_opname_item", "kirim_draft", "produk_merk_harga_mobil", "produk_merk_harga_lain",
		"harga_pasaran_usulan"} // usulan harga merk asal ikut terhapus
	rows, err := db.Query(`SELECT c.TABLE_NAME FROM information_schema.COLUMNS c JOIN information_schema.TABLES x
		ON x.TABLE_SCHEMA = c.TABLE_SCHEMA AND x.TABLE_NAME = c.TABLE_NAME AND x.TABLE_TYPE = 'BASE TABLE'
		WHERE c.TABLE_SCHEMA = DATABASE() AND c.COLUMN_NAME = 'produk_merk_id'
		UNION SELECT TABLE_NAME FROM information_schema.KEY_COLUMN_USAGE WHERE TABLE_SCHEMA = DATABASE() AND REFERENCED_TABLE_NAME = 'produk_merk'`)
	if err != nil {
		t.Fatal(err)
	}
	n := 0
	for rows.Next() {
		var x string
		_ = rows.Scan(&x)
		if n++; !slices.Contains(ditangani, x) {
			t.Errorf("tabel %s belum ditangani saat gabung barang", x)
		}
	}
	rows.Close()
	if n != len(ditangani) {
		t.Errorf("tabel merk: %d, mau %d", n, len(ditangani))
	}

	toko, cabang, lain, user := u(), u(), u(), u()
	tag := toko[:6]
	exec(`INSERT INTO stores (id, kode, nama, tipe) VALUES (?, ?, 'Toko Gabung', 'pusat'), (?, ?, 'Cabang Gabung', 'cabang'), (?, ?, 'Toko Lain', 'pusat')`,
		toko, "GA"+tag, cabang, "GB"+tag, lain, "GC"+tag)
	t.Cleanup(func() {
		for _, id := range []string{toko, cabang, lain} {
			for _, q := range []string{
				`DELETE FROM riwayat_ubah WHERE store_id = ?`, `DELETE FROM kirim_draft WHERE store_id = ?`, `DELETE FROM stok_opname WHERE store_id = ?`,
				`DELETE i FROM penjualan_item i JOIN penjualan p ON p.id = i.penjualan_id WHERE p.store_id = ?`, `DELETE FROM penjualan WHERE store_id = ?`,
				`DELETE FROM stok_masuk WHERE store_id = ?`, `DELETE FROM produk WHERE store_id = ?`, `DELETE FROM nama_produk WHERE store_id = ?`,
				`DELETE FROM mobil WHERE store_id = ?`, `DELETE FROM merk WHERE store_id = ?`, `DELETE FROM login_log WHERE store_id = ?`,
				`DELETE FROM users WHERE store_id = ?`, `DELETE FROM stores WHERE id = ?`,
			} {
				if _, err := db.Exec(q, id); err != nil {
					t.Errorf("bersih-bersih %s: %v", q, err)
				}
			}
		}
	})
	hash, _ := auth.HashPassword("rahasia123")
	exec(`INSERT INTO users (id, store_id, nama, username, password, role, pemilik) VALUES (?, ?, 'Uji', ?, ?, 'admin', 1)`, user, toko, "uji_ga_"+tag, hash)
	code, out := call("POST", "/api/v1/auth/login", "", map[string]string{"username": "uji_ga_" + tag, "password": "rahasia123", "aplikasi": "admin", "store_id": toko})
	if code != 200 {
		t.Fatalf("login: %d %v", code, out)
	}
	token := out["data"].(map[string]any)["token"].(string)

	namaA, namaB, mobil, mobil2, gap, dny, ori := u(), u(), u(), u(), u(), u(), u()
	exec(`INSERT INTO nama_produk (id, store_id, nama, kode_barcode, kata_kunci) VALUES (?, ?, 'HANGER EKSTRA', 'H1', 'gantungan'), (?, ?, 'Hanger  Ekstra', 'H2', 'kait')`,
		namaA, toko, namaB, toko)
	exec(`INSERT INTO mobil (id, store_id, nama, nama_layar, nama_barcode, kode_barcode) VALUES (?, ?, 'NKR 71', 'NKR 71', 'NKR 71', 'N1'), (?, ?, 'NKR 66', 'NKR 66', 'NKR 66', 'N2')`,
		mobil, toko, mobil2, toko)
	exec(`INSERT INTO merk (id, store_id, nama, kode_barcode) VALUES (?, ?, 'GAP', 'G1'), (?, ?, 'DNY', 'D1'), (?, ?, 'ABC', 'O1')`, gap, toko, dny, toko, ori, toko)
	a, b, luar := u(), u(), u()
	exec(`INSERT INTO produk (id, store_id, nama_produk_id, note) VALUES (?, ?, ?, NULL), (?, ?, ?, 'catatan B')`, a, toko, namaA, b, toko, namaB)
	exec(`INSERT INTO produk_mobil (id, produk_id, mobil_id) VALUES (?, ?, ?), (?, ?, ?)`, u(), a, mobil, u(), b, mobil)
	kel := u()
	exec(`INSERT INTO kelompok_merk (id, produk_id, nama) VALUES (?, ?, 'KW')`, kel, b)
	aGap, bGap, bDny, bOri := u(), u(), u(), u()
	exec(`INSERT INTO produk_merk (id, produk_id, merk_id, harga_pasaran, sku, rak, stok_ideal_minimal) VALUES
		(?, ?, ?, 0, NULL, 'A1', 0), (?, ?, ?, 50000, 'SKU-B', 'B2', 4), (?, ?, ?, 70000, NULL, 'C3', 0), (?, ?, ?, 0, NULL, NULL, 0)`,
		aGap, a, gap, bGap, b, gap, bDny, b, dny, bOri, b, ori)
	exec(`UPDATE produk_merk SET kelompok_id = ? WHERE id IN (?, ?)`, kel, bDny, bOri)
	exec(`INSERT INTO produk_merk_harga_lain (produk_merk_id, nama, harga) VALUES (?, 'Grosir', 40000), (?, 'Grosir', 41000), (?, 'Bengkel', 45000)`, aGap, bGap, bGap)
	exec(`INSERT INTO produk_merk_harga_mobil (produk_merk_id, mobil_id, harga) VALUES (?, ?, 52000)`, bGap, mobil)
	exec(`INSERT INTO harga_pasaran_usulan (produk_merk_id, harga_lama, harga_baru) VALUES (?, 2, 1)`, bGap)
	exec(`INSERT INTO stok_masuk (id, store_id, produk_merk_id, harga_modal, jumlah, sisa, tanggal_masuk, barcode) VALUES
		(?, ?, ?, 30000, 3, 3, CURDATE(), ?), (?, ?, ?, 31000, 3, 3, CURDATE(), ?), (?, ?, ?, 32000, 2, 2, CURDATE(), ?), (?, ?, ?, 33000, 5, 5, CURDATE(), ?)`,
		u(), toko, aGap, "BCA"+tag, u(), toko, bGap, "BCB"+tag, u(), toko, bDny, "BCD"+tag, u(), cabang, bGap, "BCC"+tag)
	nota := u()
	exec(`INSERT INTO penjualan (id, store_id, no_nota, kasir_id, metode, subtotal, total, status) VALUES (?, ?, ?, ?, 'cash', 60000, 60000, 'lunas')`, nota, toko, "GA"+tag, user)
	exec(`INSERT INTO penjualan_item (id, penjualan_id, produk_merk_id, nama_produk, mobil, merk, qty, harga_satuan, total, modal_total)
		VALUES (?, ?, ?, 'Hanger  Ekstra', 'NKR 71', 'GAP', 6, 10000, 60000, 30000)`, u(), nota, bGap)
	exec(`INSERT INTO kirim_draft (id, store_id, ke_store_id, produk_merk_id, qty) VALUES (?, ?, ?, ?, 2), (?, ?, ?, ?, 3)`, u(), toko, cabang, aGap, u(), toko, cabang, bGap)
	opSelesai, opDraft := u(), u()
	exec(`INSERT INTO stok_opname (id, store_id, no_opname, status, dibuat_oleh) VALUES (?, ?, 'OP1', 'selesai', 'Uji'), (?, ?, 'OP2', 'draft', 'Uji')`, opSelesai, toko, opDraft, toko)
	exec(`INSERT INTO stok_opname_item (id, opname_id, produk_merk_id, stok_sistem, stok_fisik, selisih, nilai_selisih) VALUES
		(?, ?, ?, 4, 3, -1, -30000), (?, ?, ?, 3, NULL, NULL, NULL), (?, ?, ?, 3, NULL, NULL, NULL)`, u(), opSelesai, aGap, u(), opSelesai, bGap, u(), opDraft, bGap)

	var x int
	angka := func(q string, args ...any) int {
		t.Helper()
		if err := db.QueryRow(q, args...).Scan(&x); err != nil {
			t.Fatal(q, err)
		}
		return x
	}
	cek := func(nama string, mau int, q string, args ...any) {
		t.Helper()
		if n := angka(q, args...); n != mau {
			t.Errorf("%s = %d, mau %d", nama, n, mau)
		}
	}
	gabung := func(ke string, asal ...string) (int, map[string]any) {
		return call("POST", "/api/v1/produk/"+ke+"/gabung", token, map[string]any{"produk": asal})
	}

	// Yang ditolak tidak mengubah apa pun.
	namaLuar := u()
	exec(`INSERT INTO nama_produk (id, store_id, nama, kode_barcode) VALUES (?, ?, 'Luar', 'L1')`, namaLuar, lain)
	exec(`INSERT INTO produk (id, store_id, nama_produk_id) VALUES (?, ?, ?)`, luar, lain, namaLuar)
	if code, out := gabung(a, b); code != 409 {
		t.Errorf("saat opname berjalan: %d %v", code, out)
	}
	exec(`UPDATE stok_opname SET status = 'batal' WHERE id = ?`, opDraft)
	if code, _ := gabung(a, b, luar); code != 404 {
		t.Errorf("barang toko lain: %d", code)
	}
	if code, _ := gabung(a, a); code != 400 {
		t.Errorf("dengan dirinya sendiri: %d", code)
	}
	cek("belum berubah", 2, `SELECT COUNT(*) FROM produk WHERE store_id = ?`, toko)
	cek("stok belum pindah", 1, `SELECT COUNT(*) FROM stok_masuk WHERE produk_merk_id = ?`, aGap)

	if code, out := gabung(a, b, b); code != 200 {
		t.Fatalf("gabung: %d %v", code, out)
	} else if d := out["data"].(map[string]any); d["total_stok"] != 8.0 {
		t.Errorf("total stok toko ini: %v, mau 8", d["total_stok"])
	}
	cek("tinggal satu barang", 1, `SELECT COUNT(*) FROM produk WHERE store_id = ?`, toko)
	cek("merk", 3, `SELECT COUNT(*) FROM produk_merk WHERE produk_id = ?`, a)
	cek("stok GAP semua toko", 11, `SELECT SUM(sisa) FROM stok_masuk WHERE produk_merk_id = ?`, aGap)
	cek("nota ikut", 1, `SELECT COUNT(*) FROM penjualan_item WHERE produk_merk_id = ?`, aGap)
	cek("stok ideal dihitung ulang (6 terjual / 3 bulan + 40%, minimal 4)", 4, `SELECT stok_ideal FROM produk_merk WHERE id = ?`, aGap)
	cek("harga kosong dilengkapi", 50000, `SELECT harga_pasaran FROM produk_merk WHERE id = ?`, aGap)
	cek("sku & rak", 1, `SELECT COUNT(*) FROM produk_merk WHERE id = ? AND sku = 'SKU-B' AND rak = 'A1' AND harga_bengkel = 45000`, aGap)
	cek("grosir tujuan tetap", 40000, `SELECT harga FROM produk_merk_harga_lain WHERE produk_merk_id = ? AND nama = 'Grosir'`, aGap)
	cek("harga mobil", 52000, `SELECT harga FROM produk_merk_harga_mobil WHERE produk_merk_id = ?`, aGap)
	cek("kelompok ikut", 2, `SELECT COUNT(*) FROM produk_merk pm JOIN kelompok_merk k ON k.id = pm.kelompok_id WHERE k.produk_id = ? AND pm.produk_id = ?`, a, a)
	cek("draft kirim", 5, `SELECT SUM(qty) FROM kirim_draft WHERE produk_merk_id = ?`, aGap)
	cek("opname selesai", 1, `SELECT COUNT(*) FROM stok_opname_item WHERE opname_id = ? AND produk_merk_id = ? AND stok_sistem = 7 AND stok_fisik = 3 AND selisih = -1`, opSelesai, aGap)
	cek("nama kembar dihapus", 1, `SELECT COUNT(*) FROM nama_produk WHERE store_id = ? AND nama = 'HANGER EKSTRA' AND kata_kunci = 'gantungan, kait'`, toko)
	cek("nama tersisa", 1, `SELECT COUNT(*) FROM nama_produk WHERE store_id = ?`, toko)
	cek("catatan", 1, `SELECT COUNT(*) FROM produk WHERE id = ? AND note = 'catatan B'`, a)
	cek("riwayat", 1, `SELECT COUNT(*) FROM riwayat_ubah WHERE store_id = ? AND jenis = 'Gabung barang' AND kolom = 'Stok GAP' AND nilai_lama = '3' AND nilai_baru = '11'`, toko)

	// Stiker lama dari kedua barang tetap bisa di-scan dan menunjuk barang yang sama.
	for _, bc := range []string{"BCA" + tag, "BCB" + tag} {
		code, out := call("GET", "/api/v1/penjualan/barcode/"+bc, token, nil)
		if d, _ := out["data"].(map[string]any); code != 200 || d["produk_merk_id"] != aGap || d["batch_dipilih"] != bc {
			t.Errorf("scan %s: %d %v", bc, code, out)
		}
	}

	// Nama yang memang berbeda: barangnya digabung, namanya tetap ada di Setting Nama.
	namaC, c := u(), u()
	exec(`INSERT INTO nama_produk (id, store_id, nama, kode_barcode) VALUES (?, ?, 'Gantungan', 'H3')`, namaC, toko)
	exec(`INSERT INTO produk (id, store_id, nama_produk_id) VALUES (?, ?, ?)`, c, toko, namaC)
	if code, out := gabung(a, c); code != 200 {
		t.Errorf("gabung nama beda: %d %v", code, out)
	}
	cek("nama beda tetap ada", 2, `SELECT COUNT(*) FROM nama_produk WHERE store_id = ?`, toko)
}
