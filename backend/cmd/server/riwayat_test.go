package main

import (
	"bytes"
	"encoding/json"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"

	"github.com/rakapos/backend/internal/auth"
	"github.com/rakapos/backend/internal/config"
	"github.com/rakapos/backend/internal/riwayat"
)

// Setiap route tulis wajib dicatat riwayatnya ATAU tercantum di daftar dilewati beserta alasannya.
func TestRiwayatLengkap(t *testing.T) {
	gin.SetMode(gin.TestMode)
	r := setupRouter(nil)
	ada := map[string]bool{}
	for _, rt := range r.Routes() {
		ada[rt.Method+" "+rt.Path] = true
	}
	dicatat := map[string]bool{}
	for _, k := range riwayat.DaftarRoute() {
		dicatat[k] = true
		if !ada[k] {
			t.Errorf("riwayat untuk route yang tidak ada: %s", k)
		}
	}
	for k, alasan := range riwayat.Dilewati() {
		if dicatat[k] {
			t.Errorf("route dicatat sekaligus dilewati: %s", k)
		}
		if !ada[k] {
			t.Errorf("dilewati untuk route yang tidak ada: %s", k)
		}
		if alasan == "" {
			t.Errorf("alasan dilewati kosong: %s", k)
		}
	}
	for k := range ada {
		method, path, _ := strings.Cut(k, " ")
		if method == "GET" || !strings.HasPrefix(path, "/api/v1/") || k == "POST /api/v1/auth/login" {
			continue
		}
		if _, lewat := riwayat.Dilewati()[k]; !dicatat[k] && !lewat {
			t.Errorf("route tulis belum diputuskan dicatat atau dilewati di riwayat: %s", k)
		}
	}
}

// Riwayat ubah terhadap router asli (butuh MySQL lokal; dilewati kalau tidak ada). Data uji dihapus di akhir.
func TestRiwayatUbah(t *testing.T) {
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
		req.Header.Set(riwayat.HeaderPerangkat, "KOMPUTER-UJI · Menu Admin")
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
	tag := uuid.NewString()[:6]
	toko := uuid.NewString()
	exec(`INSERT INTO stores (id, kode, nama, tipe) VALUES (?, ?, 'Toko Riwayat Uji', 'pusat')`, toko, "RU"+tag)
	t.Cleanup(func() {
		db.Exec(`DELETE FROM riwayat_ubah WHERE store_id = ?`, toko)
		db.Exec(`DELETE FROM customer WHERE store_id = ?`, toko)
		db.Exec(`DELETE FROM users WHERE store_id = ?`, toko)
		db.Exec(`DELETE FROM stores WHERE id = ?`, toko)
	})
	hash, _ := auth.HashPassword("rahasia123")
	login := func(nama, role string, pemilik bool) (string, string) {
		id := uuid.NewString()
		user := "uji_rw_" + nama + "_" + tag
		exec(`INSERT INTO users (id, store_id, nama, username, password, role, pemilik) VALUES (?, ?, ?, ?, ?, ?, ?)`,
			id, toko, "Uji "+nama, user, hash, role, pemilik)
		if err := auth.IsiAksesPeran(t.Context(), db, id, toko, role); err != nil {
			t.Fatal(err)
		}
		app := map[string]string{"admin": "admin", "kasir": "kasir", "penjualan": "penjualan"}[role]
		code, out := call("POST", "/api/v1/auth/login", "", map[string]string{
			"username": user, "password": "rahasia123", "aplikasi": app, "store_id": toko})
		if code != 200 {
			t.Fatalf("login %s: %d %v", nama, code, out)
		}
		return id, out["data"].(map[string]any)["token"].(string)
	}
	_, tAdmin := login("admin", "admin", false)
	_, tPemilik := login("pemilik", "admin", true)
	idKasir, tKasir := login("kasir", "kasir", false)

	type rw struct{ aksi, kolom, lama, baru, user, perangkat, judul string }
	riwayatUntuk := func(barisID string) []rw {
		rows, err := db.Query(`SELECT aksi, kolom, COALESCE(nilai_lama, ''), COALESCE(nilai_baru, ''), user_nama, perangkat, judul
			FROM riwayat_ubah WHERE baris_id = ? ORDER BY id`, barisID)
		if err != nil {
			t.Fatal(err)
		}
		defer rows.Close()
		var out []rw
		for rows.Next() {
			var x rw
			rows.Scan(&x.aksi, &x.kolom, &x.lama, &x.baru, &x.user, &x.perangkat, &x.judul)
			out = append(out, x)
		}
		return out
	}

	// Edit customer: hanya kolom yang berubah tercatat, lengkap dengan user & komputer.
	cust := uuid.NewString()
	exec(`INSERT INTO customer (id, store_id, nama, no_member, telp, kategori) VALUES (?, ?, 'Pak Regi', ?, '0812111', 'umum')`, cust, toko, "RU"+tag)
	if code, out := call("PUT", "/api/v1/customer/"+cust, tAdmin, map[string]any{"nama": "Pak Regi", "telp": "0812999"}); code != 200 {
		t.Fatalf("edit customer: %d %v", code, out)
	}
	got := riwayatUntuk(cust)
	if len(got) != 1 || got[0].kolom != "telp" || got[0].lama != "0812111" || got[0].baru != "0812999" ||
		got[0].user != "Uji admin" || got[0].perangkat != "KOMPUTER-UJI · Menu Admin" || got[0].judul != "Pak Regi" {
		t.Fatalf("riwayat edit customer: %+v", got)
	}
	// Edit tanpa perubahan: tidak menambah riwayat. Edit gagal (400): tidak tercatat.
	call("PUT", "/api/v1/customer/"+cust, tAdmin, map[string]any{"nama": "Pak Regi", "telp": "0812999"})
	if code, _ := call("PUT", "/api/v1/customer/"+cust, tAdmin, map[string]any{"nama": "", "telp": "x"}); code != 400 {
		t.Errorf("edit customer tanpa nama: %d", code)
	}
	if n := len(riwayatUntuk(cust)); n != 1 {
		t.Errorf("riwayat bertambah padahal tidak ada perubahan / gagal: %d", n)
	}
	// Hapus customer: satu baris hapus berisi isi data sebelumnya.
	if code, out := call("DELETE", "/api/v1/customer/"+cust, tAdmin, nil); code != 200 {
		t.Fatalf("hapus customer: %d %v", code, out)
	}
	got = riwayatUntuk(cust)
	if len(got) != 2 || got[1].aksi != "hapus" || !strings.Contains(got[1].lama, "0812999") {
		t.Errorf("riwayat hapus customer: %+v", got)
	}

	// Setting toko: kolom kunci_pcs.
	if code, out := call("PUT", "/api/v1/toko/penjualan", tAdmin, map[string]any{"kunci_pcs": true}); code != 200 {
		t.Fatalf("setting penjualan: %d %v", code, out)
	}
	if got := riwayatUntuk(toko); len(got) != 1 || got[0].kolom != "kunci_pcs" || got[0].lama != "0" || got[0].baru != "1" {
		t.Errorf("riwayat setting toko: %+v", got)
	}

	// Kasir tidak punya panel Kelola Akun (dicek sebelum password kasir diganti, karena ganti password mencabut sesinya).
	if code, _ := call("GET", "/api/v1/riwayat", tKasir, nil); code != 403 {
		t.Errorf("kasir membuka riwayat: %d", code)
	}

	// Akses akun: panel tambahan tercatat; password tidak pernah tersimpan.
	if code, out := call("PUT", "/api/v1/akun/"+idKasir+"/akses", tPemilik, map[string]any{
		"akses": []map[string]any{{"store_id": toko, "panel": []string{"kasir", "laporan"}}}}); code != 200 {
		t.Fatalf("ubah akses: %d %v", code, out)
	}
	got = riwayatUntuk(idKasir)
	if len(got) != 1 || got[0].lama != "kasir" || got[0].baru != "kasir, laporan" {
		t.Errorf("riwayat akses: %+v", got)
	}
	if code, out := call("PUT", "/api/v1/akun/"+idKasir, tAdmin, map[string]any{
		"nama": "Uji kasir", "username": "uji_rw_kasir_" + tag, "role": "kasir", "aktif": true, "password": "rahasiaBaru1"}); code != 200 {
		t.Fatalf("ganti password akun: %d %v", code, out)
	}
	var bocor int
	db.QueryRow(`SELECT COUNT(*) FROM riwayat_ubah WHERE baris_id = ? AND (nilai_lama LIKE '$2%' OR nilai_baru LIKE '$2%')`,
		idKasir).Scan(&bocor)
	if bocor != 0 {
		t.Error("hash password tersimpan di riwayat")
	}

	// Halaman riwayat: admin toko (panel Kelola Akun) boleh.
	code, out := call("GET", "/api/v1/riwayat", tAdmin, nil)
	if code != 200 || len(out["data"].(map[string]any)["rows"].([]any)) < 4 {
		t.Errorf("daftar riwayat: %d %v", code, out)
	}
}
