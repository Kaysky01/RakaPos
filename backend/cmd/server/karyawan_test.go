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

// Daftar Karyawan (PDF hal. 57–59): karyawan tanpa akun, edit gaji dihitung mulai tanggal, potong gaji tidak hadir,
// bayar gaji dari sisa gaji, buat akun login dari karyawan, hapus.
func TestDaftarKaryawan(t *testing.T) {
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
	exec(`INSERT INTO stores (id, kode, nama, tipe) VALUES (?, ?, 'Toko Karyawan Uji', 'pusat')`, toko, "KY"+tag)
	t.Cleanup(func() {
		for _, q := range []string{
			`DELETE FROM pengeluaran_karyawan WHERE store_id = ?`,
			`DELETE FROM kehadiran WHERE store_id = ?`,
			`DELETE FROM akses_panel WHERE store_id = ?`,
			`DELETE FROM akses_toko WHERE store_id = ?`,
			`DELETE FROM users WHERE store_id = ?`,
			`DELETE FROM stores WHERE id = ?`,
		} {
			db.Exec(q, toko)
		}
	})
	hash, _ := auth.HashPassword("rahasia123")
	admin := func() string {
		id, uname := u(), "uji_ky_admin_"+tag
		exec(`INSERT INTO users (id, store_id, nama, username, password, role) VALUES (?, ?, 'Admin Uji', ?, ?, 'admin')`, id, toko, uname, hash)
		exec(`INSERT INTO akses_toko (user_id, store_id, peran) VALUES (?, ?, 'admin')`, id, toko)
		for _, p := range []string{"karyawan", "kelola_akun", "penjualan"} {
			exec(`INSERT INTO akses_panel (user_id, store_id, panel) VALUES (?, ?, ?)`, id, toko, p)
		}
		code, out := call("POST", "/api/v1/auth/login", "", map[string]string{"username": uname, "password": "rahasia123", "aplikasi": "admin"})
		if code != 200 {
			t.Fatalf("login admin: %d %v", code, out)
		}
		return out["data"].(map[string]any)["token"].(string)
	}()

	code, out := call("POST", "/api/v1/karyawan", admin, map[string]any{"nama": "Dita", "pekerjaan": "Mekanik",
		"telp": "0812", "alamat": "Jl. Uji", "tanggal_masuk": "2023-08-05", "gaji_bulanan": 3000000, "uang_harian": 20000, "nilai_poin": 3000})
	if code != 200 {
		t.Fatalf("tambah karyawan: %d %v", code, out)
	}
	id := out["data"].(map[string]any)["id"].(string)
	if code, _ := call("POST", "/api/v1/karyawan", admin, map[string]any{"nama": " "}); code != 400 {
		t.Errorf("nama kosong: %d, mau 400", code)
	}

	detail := func(bulan string) map[string]any {
		t.Helper()
		path := "/api/v1/karyawan/" + id
		if bulan != "" {
			path += "?bulan=" + bulan
		}
		code, out := call("GET", path, admin, nil)
		if code != 200 {
			t.Fatalf("detail: %d %v", code, out)
		}
		return out["data"].(map[string]any)
	}
	d := detail("")
	if d["punya_akun"] != false || d["pekerjaan_label"] != "Mekanik" || d["sisa_gaji"].(float64) != 3000000 {
		t.Fatalf("detail awal: %v", d)
	}

	// Karyawan tanpa akun tidak tampil di Setting Daftar Akun dan tidak bisa login.
	akunAda := func() bool {
		_, out := call("GET", "/api/v1/akun", admin, nil)
		for _, a := range out["data"].([]any) {
			if a.(map[string]any)["id"] == id {
				return true
			}
		}
		return false
	}
	if akunAda() {
		t.Error("karyawan tanpa akun tampil di daftar akun")
	}

	// Tidak hadir + potong gaji: 3.000.000 / 30 = 100.000.
	hari := time.Now().Format("2006-01-02")
	kid := u()
	exec(`INSERT INTO kehadiran (id, store_id, karyawan_id, tanggal, hadir, ijin, user_id) VALUES (?, ?, ?, ?, 0, 'sakit', ?)`, kid, toko, id, hari, id)
	if code, out := call("PUT", "/api/v1/kehadiran/"+kid+"/potong", admin, map[string]any{"potong_gaji": true}); code != 200 {
		t.Fatalf("potong gaji: %d %v", code, out)
	}
	d = detail("")
	if d["potongan"].(float64) != 100000 || d["sisa_gaji"].(float64) != 2900000 || len(d["tidak_hadir"].([]any)) != 1 {
		t.Fatalf("setelah potong gaji: %v", d)
	}

	// Bayar gaji: melebihi sisa ditolak, 1.000.000 tercatat di history.
	if code, _ := call("POST", "/api/v1/karyawan/"+id+"/bayar-gaji", admin, map[string]any{"jumlah": 2900001, "metode": "cash"}); code != 400 {
		t.Errorf("bayar melebihi sisa: %d, mau 400", code)
	}
	if code, out := call("POST", "/api/v1/karyawan/"+id+"/bayar-gaji", admin, map[string]any{"jumlah": 1000000, "metode": "transfer"}); code != 200 {
		t.Fatalf("bayar gaji: %d %v", code, out)
	}
	d = detail("")
	if d["sisa_gaji"].(float64) != 1900000 || len(d["transaksi"].([]any)) != 1 {
		t.Fatalf("setelah bayar: %v", d)
	}

	// Edit gaji mulai tanggal 16 bulan depan: bulan depan dihitung sebanding hari.
	awalDepan := time.Date(time.Now().Year(), time.Now().Month()+1, 1, 0, 0, 0, 0, time.Local)
	mulai := awalDepan.AddDate(0, 0, 15)
	hariDepan := awalDepan.AddDate(0, 1, -1).Day()
	if code, out := call("PUT", "/api/v1/karyawan/"+id, admin, map[string]any{"nama": "Dita", "pekerjaan": "Mekanik",
		"gaji_bulanan": 6000000, "uang_harian": 20000, "nilai_poin": 3000, "gaji_mulai": mulai.Format("2006-01-02")}); code != 200 {
		t.Fatalf("edit gaji: %d %v", code, out)
	}
	if d := detail(""); d["gaji_bulan"].(float64) != 3000000 || d["gaji_baru"].(float64) != 6000000 {
		t.Errorf("bulan ini masih gaji lama: %v", d)
	}
	mau := float64((3000000*15 + 6000000*(hariDepan-15) + hariDepan/2) / hariDepan)
	if d := detail(awalDepan.Format("2006-01")); d["gaji_bulan"].(float64) != mau {
		t.Errorf("bulan peralihan: %v, mau %v", d["gaji_bulan"], mau)
	}
	if d := detail(awalDepan.AddDate(0, 1, 0).Format("2006-01")); d["gaji_bulan"].(float64) != 6000000 {
		t.Errorf("bulan setelahnya: %v", d["gaji_bulan"])
	}

	// Buat akun login dari karyawan: baris yang sama, bisa login, tampil di daftar akun, tidak bisa dihapus dari sini.
	if code, out := call("POST", "/api/v1/akun", admin, map[string]any{"nama": "Dita", "username": "uji_ky_dita_" + tag,
		"password": "rahasia123", "role": "penjualan", "karyawan_id": id}); code != 200 {
		t.Fatalf("buat akun dari karyawan: %d %v", code, out)
	}
	if code, _ := call("POST", "/api/v1/auth/login", "", map[string]string{"username": "uji_ky_dita_" + tag,
		"password": "rahasia123", "aplikasi": "penjualan"}); code != 200 {
		t.Errorf("login akun dari karyawan: %d", code)
	}
	if !akunAda() || detail("")["punya_akun"] != true {
		t.Error("akun dari karyawan tidak tampil")
	}
	if code, _ := call("POST", "/api/v1/akun", admin, map[string]any{"nama": "Dita", "username": "uji_ky_dita2_" + tag,
		"password": "rahasia123", "role": "penjualan", "karyawan_id": id}); code != 404 {
		t.Errorf("buat akun kedua: %d, mau 404", code)
	}
	if code, _ := call("DELETE", "/api/v1/karyawan/"+id, admin, nil); code != 400 {
		t.Errorf("hapus karyawan berakun: %d, mau 400", code)
	}

	// Karyawan tanpa akun bisa dihapus dan hilang dari daftar.
	_, out = call("POST", "/api/v1/karyawan", admin, map[string]any{"nama": "Erwan"})
	id2 := out["data"].(map[string]any)["id"].(string)
	if code, _ := call("DELETE", "/api/v1/karyawan/"+id2, admin, nil); code != 200 {
		t.Errorf("hapus karyawan: %d", code)
	}
	_, out = call("GET", "/api/v1/karyawan/poin", admin, nil)
	for _, k := range out["data"].(map[string]any)["karyawan"].([]any) {
		if k.(map[string]any)["id"] == id2 {
			t.Error("karyawan terhapus masih tampil")
		}
	}
}
