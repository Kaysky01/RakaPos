package main

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"

	"github.com/rakapos/backend/internal/auth"
	"github.com/rakapos/backend/internal/config"
	"github.com/rakapos/backend/internal/middleware"
)

// Uji hak akses multi toko + panel terhadap router asli (butuh MySQL lokal; dilewati kalau tidak ada).
func TestAksesPanel(t *testing.T) {
	config.LoadEnv()
	db, err := config.NewDatabase()
	if err != nil {
		t.Skip("MySQL tidak tersedia:", err)
	}
	// Cleanup (bukan defer) supaya koneksi baru ditutup SETELAH data uji dihapus (Cleanup jalan terbalik).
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

	// Toko pusat bawaan + cabang uji sementara (dihapus di akhir).
	const pusat = "00000000-0000-0000-0000-000000000001"
	cabang := uuid.NewString()
	if _, err := db.Exec(`
		INSERT INTO stores (id, kode, nama, kelompok_id, tipe)
		SELECT ?, ?, 'Cabang Uji', kelompok_id, 'cabang' FROM stores WHERE id = ?`, cabang, "UJI"+cabang[:6], pusat); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { db.Exec(`DELETE FROM stores WHERE id = ?`, cabang) })

	hash, _ := auth.HashPassword("rahasia123")
	akun := map[string]string{} // nama uji -> username
	idAkun := map[string]string{}
	buat := func(nama, role string, pemilik bool) string {
		id := uuid.NewString()
		user := "uji_" + nama + "_" + id[:6]
		if _, err := db.Exec(`INSERT INTO users (id, store_id, nama, username, password, role, pemilik) VALUES (?, ?, ?, ?, ?, ?, ?)`,
			id, pusat, "Uji "+nama, user, hash, role, pemilik); err != nil {
			t.Fatal(err)
		}
		akun[nama], idAkun[nama] = user, id
		t.Cleanup(func() {
			db.Exec(`DELETE FROM riwayat_ubah WHERE user_id = ?`, id)
			db.Exec(`DELETE FROM users WHERE id = ?`, id)
		})
		return id
	}
	beri := func(userID, storeID string, panel ...string) {
		db.Exec(`INSERT IGNORE INTO akses_toko (user_id, store_id, peran) VALUES (?, ?, 'khusus')`, userID, storeID)
		for _, p := range panel {
			db.Exec(`INSERT IGNORE INTO akses_panel (user_id, store_id, panel) VALUES (?, ?, ?)`, userID, storeID, p)
		}
	}
	for _, role := range []string{"admin", "kasir", "penjualan"} {
		id := buat(role, role, false)
		if err := auth.IsiAksesPeran(t.Context(), db, id, pusat, role); err != nil {
			t.Fatal(err)
		}
	}
	// Akun campuran: Kasir + Laporan di pusat, Penjualan di cabang.
	campur := buat("campur", "kasir", false)
	beri(campur, pusat, auth.PanelKasir, auth.PanelLaporan)
	beri(campur, cabang, auth.PanelPenjualan)
	// Admin kecil: Kasir + Kelola Akun di pusat (uji eskalasi).
	kecil := buat("kecil", "kasir", false)
	beri(kecil, pusat, auth.PanelKasir, auth.PanelKelolaAkun)
	buat("pemilik", "admin", true)

	type hasil struct {
		code  int
		token string
		data  map[string]any
	}
	login := func(nama, aplikasi string) hasil {
		code, out := call("POST", "/api/v1/auth/login", "", map[string]string{
			"username": akun[nama], "password": "rahasia123", "aplikasi": aplikasi})
		d, _ := out["data"].(map[string]any)
		tok, _ := d["token"].(string)
		return hasil{code, tok, d}
	}

	// Login per aplikasi: ditentukan panel, bukan peran.
	tok := map[string]string{}
	for _, c := range []struct {
		nama, app string
		boleh     bool
	}{
		{"admin", "admin", true}, {"admin", "kasir", true}, {"admin", "penjualan", true},
		{"kasir", "kasir", true}, {"kasir", "admin", false},
		{"penjualan", "penjualan", true}, {"penjualan", "admin", false}, {"kecil", "kasir", true},
		{"campur", "admin", true}, {"campur", "kasir", true}, {"campur", "penjualan", true},
		{"pemilik", "admin", true},
	} {
		h := login(c.nama, c.app)
		if (h.code == 200) != c.boleh {
			t.Errorf("login %s ke aplikasi %s: status %d, boleh=%v", c.nama, c.app, h.code, c.boleh)
		}
		if h.code == 200 {
			tok[c.nama+"/"+c.app] = h.token
			// Penjualan akun campuran hanya ada di cabang: otomatis masuk ke cabang.
			if c.nama == "campur" && c.app == "penjualan" && h.data["store_id"] != cabang {
				t.Errorf("campur/penjualan harus masuk cabang, dapat %v", h.data["store_id"])
			}
		}
	}

	// Matriks akses peran template di toko pusat: 403 = ditolak; selain itu lolos ke handler.
	cek := []struct {
		method, path            string
		admin, kasir, penjualan bool
	}{
		{"GET", "/api/v1/auth/me", true, true, true},
		{"GET", "/api/v1/auth/toko", true, true, true},
		{"GET", "/api/v1/toko", true, true, true},
		{"GET", "/api/v1/kelompok-toko", true, false, false},
		{"PUT", "/api/v1/kelompok-toko", false, false, false}, // hanya pemilik
		{"GET", "/api/v1/kelola-toko", false, false, false},   // hanya pemilik
		{"GET", "/api/v1/penjualan/cari?q=a", true, false, true},
		{"POST", "/api/v1/penjualan/kirim", true, false, true},
		{"GET", "/api/v1/tampilan/1", true, false, true},
		{"GET", "/api/v1/kasir/antrian", true, true, false},
		{"POST", "/api/v1/kasir/x/bayar", true, true, false},
		{"GET", "/api/v1/pengeluaran", true, true, false},
		{"GET", "/api/v1/katalog", true, false, false},
		{"PUT", "/api/v1/master/rak/x", true, false, false},
		{"DELETE", "/api/v1/produk/x", true, false, false},
		{"GET", "/api/v1/transaksi", true, false, false},
		{"DELETE", "/api/v1/transaksi/x", true, false, false},
		{"GET", "/api/v1/nota-sales", true, false, false},
		{"POST", "/api/v1/order", true, false, false},
		{"PUT", "/api/v1/toko", true, false, false},
		{"GET", "/api/v1/toko/logo", true, true, true},
		{"PUT", "/api/v1/toko/logo", true, false, false},
		{"GET", "/api/v1/iklan", true, false, true},
		{"GET", "/api/v1/karyawan/poin", true, false, false},
		{"GET", "/api/v1/karyawan/poin/saya", true, true, true},
		{"GET", "/api/v1/akun", true, false, false},
		{"POST", "/api/v1/akun", true, false, false},
		{"GET", "/api/v1/laporan", true, false, false},
		{"GET", "/api/v1/pembukuan", true, false, false},
		{"GET", "/api/v1/customer/daftar", true, false, false},
		{"GET", "/api/v1/retur-customer", true, false, true},
		{"GET", "/api/v1/hutang-customer", true, false, true},
		{"POST", "/api/v1/hutang-customer/x/bayar", true, false, true},
		{"POST", "/api/v1/penarikan-saldo", true, false, false},
		{"PUT", "/api/v1/karyawan/x/gaji", true, false, false},
	}
	for _, c := range cek {
		for nama, boleh := range map[string]bool{"admin": c.admin, "kasir": c.kasir, "penjualan": c.penjualan} {
			code, out := call(c.method, c.path, tok[nama+"/"+nama], map[string]any{})
			if (code != http.StatusForbidden) != boleh {
				t.Errorf("%s %s sebagai %s: status %d (%v), seharusnya boleh=%v", c.method, c.path, nama, code, out["error"], boleh)
			}
		}
	}

	// Akun campuran di Menu Admin pusat: hanya Laporan.
	tCampur := tok["campur/admin"]
	if code, _ := call("GET", "/api/v1/laporan", tCampur, nil); code == 403 {
		t.Error("campur tidak bisa buka laporan")
	}
	if code, _ := call("GET", "/api/v1/katalog", tCampur, nil); code != 403 {
		t.Errorf("campur bisa buka katalog: %d", code)
	}
	// Token penjualan cabang tidak membawa panel Laporan pusat.
	if code, _ := call("GET", "/api/v1/laporan", tok["campur/penjualan"], nil); code != 403 {
		t.Errorf("laporan dari token cabang: %d", code)
	}
	// Pindah toko: penjualan ke pusat ditolak, kasir ke pusat boleh.
	if code, _ := call("POST", "/api/v1/auth/toko", tCampur, map[string]string{"store_id": pusat, "aplikasi": "penjualan"}); code != 403 {
		t.Errorf("pindah ke pusat sebagai penjualan: %d", code)
	}
	if code, _ := call("POST", "/api/v1/auth/toko", tCampur, map[string]string{"store_id": cabang, "aplikasi": "admin"}); code != 403 {
		t.Errorf("pindah ke cabang tanpa panel admin: %d", code)
	}
	code, out := call("POST", "/api/v1/auth/toko", tCampur, map[string]string{"store_id": cabang, "aplikasi": "penjualan"})
	if code != 200 {
		t.Fatalf("pindah ke cabang sebagai penjualan: %d %v", code, out)
	}
	tCabang := out["data"].(map[string]any)["token"].(string)
	if code, _ := call("GET", "/api/v1/penjualan/cari?q=a", tCabang, nil); code == 403 || code == 401 {
		t.Errorf("penjualan di cabang ditolak: %d", code)
	}
	// Login dengan toko yang tidak boleh.
	if code, _ := call("POST", "/api/v1/auth/login", "", map[string]string{
		"username": akun["kasir"], "password": "rahasia123", "aplikasi": "kasir", "store_id": cabang}); code != 403 {
		t.Errorf("login kasir ke cabang tanpa akses: %d", code)
	}

	// Pencabutan langsung berlaku: panel dicabut → 403, akses toko dicabut → 401.
	db.Exec(`DELETE FROM akses_panel WHERE user_id = ? AND store_id = ? AND panel = 'laporan'`, campur, pusat)
	if code, _ := call("GET", "/api/v1/laporan", tCampur, nil); code != 403 {
		t.Errorf("panel laporan dicabut tapi masih bisa: %d", code)
	}
	db.Exec(`DELETE FROM akses_toko WHERE user_id = ? AND store_id = ?`, campur, cabang)
	if code, _ := call("GET", "/api/v1/toko", tCabang, nil); code != 401 {
		t.Errorf("akses cabang dicabut tapi token masih jalan: %d", code)
	}

	// Pemilik: semua toko, termasuk Menu Toko; toko nonaktif langsung menutup sesi ke toko itu.
	tPemilik := tok["pemilik/admin"]
	if code, out := call("GET", "/api/v1/kelola-toko", tPemilik, nil); code != 200 {
		t.Errorf("pemilik buka kelola-toko: %d %v", code, out)
	}
	code, out = call("POST", "/api/v1/auth/toko", tPemilik, map[string]string{"store_id": cabang, "aplikasi": "admin"})
	if code != 200 {
		t.Fatalf("pemilik pindah ke cabang: %d %v", code, out)
	}
	tPemilikCabang := out["data"].(map[string]any)["token"].(string)
	if code, _ := call("GET", "/api/v1/katalog", tPemilikCabang, nil); code != 200 {
		t.Errorf("pemilik buka katalog cabang: %d", code)
	}
	if code, _ := call("PUT", "/api/v1/kelola-toko/"+cabang, tPemilik, map[string]any{"nama": "Cabang Uji", "aktif": false}); code != 200 {
		t.Errorf("nonaktifkan cabang: %d", code)
	}
	if code, _ := call("GET", "/api/v1/toko", tPemilikCabang, nil); code != 200 {
		t.Errorf("pemilik harus tetap bisa membuka toko nonaktif: %d", code)
	}
	if code, out := call("POST", "/api/v1/auth/toko", tPemilik, map[string]string{"store_id": cabang, "aplikasi": "admin"}); code != 200 {
		t.Errorf("pemilik pindah ke toko nonaktif: %d %v", code, out)
	}
	db.Exec(`UPDATE stores SET aktif = 1 WHERE id = ?`, cabang)

	// Hapus toko: toko kosong boleh dihapus pemilik; toko yang sedang dibuka ditolak.
	kosong := uuid.NewString()
	if _, err := db.Exec(`
		INSERT INTO stores (id, kode, nama, kelompok_id, tipe)
		SELECT ?, ?, 'Kosong Uji', kelompok_id, 'cabang' FROM stores WHERE id = ?`, kosong, "KSG"+kosong[:6], pusat); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { db.Exec(`DELETE FROM stores WHERE id = ?`, kosong) })
	if code, _ := call("DELETE", "/api/v1/kelola-toko/"+kosong, tok["admin/admin"], nil); code != 403 {
		t.Errorf("admin bukan pemilik menghapus toko: %d", code)
	}
	if code, _ := call("DELETE", "/api/v1/kelola-toko/"+cabang, tPemilikCabang, nil); code != 400 {
		t.Errorf("menghapus toko yang sedang dibuka: %d", code)
	}
	if code, out := call("DELETE", "/api/v1/kelola-toko/"+kosong, tPemilik, nil); code != 200 {
		t.Errorf("pemilik menghapus toko kosong: %d %v", code, out)
	}
	var sisa int
	db.QueryRow(`SELECT COUNT(*) FROM stores WHERE id = ?`, kosong).Scan(&sisa)
	if sisa != 0 {
		t.Errorf("toko kosong belum terhapus")
	}
	if code, _ := call("DELETE", "/api/v1/kelola-toko/"+pusat, tPemilikCabang, nil); code != 400 {
		t.Errorf("pusat yang masih punya cabang harus ditolak: %d", code)
	}

	// Kelola akses: admin toko tidak bisa memberi akses toko lain; pemilik bisa.
	tAdmin := tok["admin/admin"]
	if code, _ := call("PUT", "/api/v1/akun/"+idAkun["kasir"]+"/akses", tAdmin, map[string]any{
		"akses": []map[string]any{{"store_id": cabang, "panel": []string{"kasir"}}}}); code != 403 {
		t.Errorf("admin toko memberi akses cabang: %d", code)
	}
	if code, out := call("PUT", "/api/v1/akun/"+idAkun["kasir"]+"/akses", tAdmin, map[string]any{
		"akses": []map[string]any{{"store_id": pusat, "panel": []string{"kasir", "laporan"}}}}); code != 200 {
		t.Errorf("admin toko memberi panel laporan: %d %v", code, out)
	}
	if code, out := call("PUT", "/api/v1/akun/"+idAkun["kasir"]+"/akses", tPemilik, map[string]any{
		"akses": []map[string]any{
			{"store_id": pusat, "panel": []string{"kasir"}},
			{"store_id": cabang, "panel": []string{"kasir", "nota_sales"}},
		}}); code != 200 {
		t.Errorf("pemilik memberi akses dua toko: %d %v", code, out)
	}
	// Kasir sekarang juga punya akses di cabang: admin pusat (bukan pemilik) tidak boleh mengganti password / menghapusnya
	// (bisa dipakai login sebagai kasir itu di cabang). Pemilik boleh.
	if code, out := call("PUT", "/api/v1/akun/"+idAkun["kasir"], tAdmin, map[string]any{
		"nama": "Uji kasir", "username": akun["kasir"], "role": "kasir", "aktif": true, "password": "passwordBaru1"}); code != 403 {
		t.Errorf("admin toko mengganti password akun lintas toko: %d %v", code, out)
	}
	if code, _ := call("DELETE", "/api/v1/akun/"+idAkun["kasir"], tAdmin, nil); code != 403 {
		t.Errorf("admin toko menghapus akun lintas toko: %d", code)
	}
	var n int
	db.QueryRow(`SELECT COUNT(*) FROM akses_panel WHERE user_id = ?`, idAkun["kasir"]).Scan(&n)
	if n != 3 {
		t.Errorf("akses kasir setelah diatur pemilik: %d panel, harusnya 3", n)
	}
	if code, _ := call("PUT", "/api/v1/akun/"+idAkun["pemilik"]+"/akses", tAdmin, map[string]any{"akses": []any{}}); code != 404 {
		t.Errorf("admin toko mengubah akses pemilik: %d", code)
	}

	// Eskalasi: akun dengan Kelola Akun tapi tanpa panel lain tidak bisa membuat admin / memberi panel yang tak dimiliki.
	tKecil := tok["kecil/kasir"]
	if code, _ := call("POST", "/api/v1/akun", tKecil, map[string]any{
		"nama": "X", "username": "uji_eskalasi", "role": "admin", "password": "rahasia123"}); code != 403 {
		t.Errorf("eskalasi buat admin: %d", code)
	}
	if code, _ := call("PUT", "/api/v1/akun/"+idAkun["penjualan"]+"/akses", tKecil, map[string]any{
		"akses": []map[string]any{{"store_id": pusat, "panel": []string{"laporan"}}}}); code != 403 {
		t.Errorf("eskalasi beri laporan: %d", code)
	}

	// Laporan per toko: pemilik melihat pusat + cabang; admin pusat hanya toko yang ia punya panel Laporan-nya.
	jumlahToko := func(token, lingkup string) (int, []string) {
		code, out := call("GET", "/api/v1/laporan/per-toko?lingkup="+lingkup, token, nil)
		if code != 200 {
			t.Fatalf("laporan per-toko %s: %d %v", lingkup, code, out)
		}
		var ids []string
		for _, x := range out["data"].(map[string]any)["toko"].([]any) {
			ids = append(ids, x.(map[string]any)["id"].(string))
		}
		return len(ids), ids
	}
	if _, ids := jumlahToko(tPemilik, "semua"); !strings.Contains(strings.Join(ids, ","), cabang) {
		t.Errorf("pemilik: cabang tidak ada di laporan semua toko: %v", ids)
	}
	if n, ids := jumlahToko(tAdmin, "semua"); n != 1 || ids[0] != pusat {
		t.Errorf("admin pusat melihat toko lain di laporan: %v", ids)
	}
	// Halaman Semua Toko: hanya pemilik.
	code, out = call("GET", "/api/v1/semua-toko/ringkasan", tPemilik, nil)
	if code != 200 || len(out["data"].(map[string]any)["regional"].([]any)) == 0 {
		t.Errorf("semua-toko ringkasan pemilik: %d %v", code, out)
	}
	if code, out := call("GET", "/api/v1/semua-toko/stok?pusat="+pusat+"&q=zzzz-tidak-ada", tPemilik, nil); code != 200 {
		t.Errorf("semua-toko stok pemilik: %d %v", code, out)
	}
	if code, _ := call("GET", "/api/v1/semua-toko/stok?pusat="+cabang, tPemilik, nil); code != 400 {
		t.Errorf("semua-toko stok dengan id cabang: %d", code)
	}
	if code, _ := call("GET", "/api/v1/semua-toko/kiriman", tPemilik, nil); code != 200 {
		t.Errorf("semua-toko kiriman pemilik: %d", code)
	}
	for _, p := range []string{"ringkasan", "stok?pusat=" + pusat, "kiriman"} {
		if code, _ := call("GET", "/api/v1/semua-toko/"+p, tAdmin, nil); code != 403 {
			t.Errorf("admin toko membuka semua-toko/%s: %d", p, code)
		}
	}

	// Katalog stok per toko: kolom toko satu regional ikut terkirim.
	if code, out := call("GET", "/api/v1/katalog?stok=per-toko&q=zzzz-tidak-ada", tAdmin, nil); code != 200 ||
		out["data"].(map[string]any)["toko"] == nil {
		t.Errorf("katalog stok per toko: %d %v", code, out)
	}

	// Tanpa token / token palsu / akun nonaktif.
	if code, _ := call("GET", "/api/v1/toko", "", nil); code != 401 {
		t.Errorf("tanpa token: %d", code)
	}
	if code, _ := call("GET", "/api/v1/toko", tok["kasir/kasir"]+"x", nil); code != 401 {
		t.Errorf("token palsu: %d", code)
	}
	db.Exec(`UPDATE users SET is_active = 0 WHERE username = ?`, akun["penjualan"])
	if code, _ := call("GET", "/api/v1/toko", tok["penjualan/penjualan"], nil); code != 401 {
		t.Errorf("akun nonaktif masih bisa akses: %d", code)
	}
	db.Exec(`UPDATE users SET is_active = 1 WHERE username = ?`, akun["penjualan"])

	// Kelola akun: username kembar, password pendek, peran asing ditolak.
	if code, _ := call("POST", "/api/v1/akun", tAdmin, map[string]any{
		"nama": "X", "username": akun["kasir"], "role": "kasir", "password": "rahasia123"}); code != 409 {
		t.Errorf("username kembar: %d", code)
	}
	if code, _ := call("POST", "/api/v1/akun", tAdmin, map[string]any{
		"nama": "X", "username": "uji_pendek", "role": "kasir", "password": "123"}); code != 400 {
		t.Errorf("password pendek: %d", code)
	}
	if code, _ := call("POST", "/api/v1/akun", tAdmin, map[string]any{
		"nama": "X", "username": "uji_peran", "role": "owner", "password": "rahasia123"}); code != 400 {
		t.Errorf("peran tidak dikenal: %d", code)
	}

	// Kunci login setelah 5 kali salah.
	for i := 0; i < 6; i++ {
		code, _ = call("POST", "/api/v1/auth/login", "", map[string]string{"username": akun["kasir"], "password": "salah"})
	}
	if code != http.StatusTooManyRequests {
		t.Errorf("login tidak terkunci setelah 6x salah: %d", code)
	}
}

// Setiap route wajib punya izin panel ATAU sengaja ditandai hanya pemilik; setiap entri menunjuk route yang ada.
func TestIzinLengkap(t *testing.T) {
	gin.SetMode(gin.TestMode)
	r := setupRouter(nil)
	ada := map[string]bool{}
	for _, rt := range r.Routes() {
		ada[rt.Method+" "+rt.Path] = true
	}
	terdaftar := map[string]bool{}
	for _, k := range middleware.IzinKeys() {
		terdaftar[k] = true
		if !ada[k] {
			t.Errorf("izin untuk route yang tidak ada: %s", k)
		}
		for _, p := range middleware.PanelRoute(k) {
			if p != "*" && !auth.PanelValid(p) {
				t.Errorf("%s: panel tidak dikenal %q", k, p)
			}
		}
	}
	for _, k := range middleware.HanyaPemilik() {
		if terdaftar[k] {
			t.Errorf("route dobel di izin panel & hanya pemilik: %s", k)
		}
		if !ada[k] {
			t.Errorf("hanya-pemilik untuk route yang tidak ada: %s", k)
		}
		terdaftar[k] = true
	}
	for k := range ada {
		path := strings.SplitN(k, " ", 2)[1]
		// Tanpa login: login, status server lokal, dan tarik data server lokal (pakai kunci sendiri).
		if !strings.HasPrefix(path, "/api/v1/") || k == "POST /api/v1/auth/login" ||
			strings.HasPrefix(path, "/api/v1/sinkron/") || strings.HasPrefix(path, "/api/v1/lokal/") {
			continue
		}
		if !terdaftar[k] {
			t.Errorf("route belum diberi izin panel (atau tandai hanya pemilik): %s", k)
		}
	}
}
