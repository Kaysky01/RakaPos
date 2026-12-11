package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"

	"github.com/rakapos/backend/internal/auth"
	"github.com/rakapos/backend/internal/config"
)

// Setting Stok Ideal: periode rata-rata & jadwal pembaruan bisa minggu / bulan / tahun.
// Stok ideal = rata-rata terjual per satuan periode × (1 + cadangan%).
func TestStokIdealSatuan(t *testing.T) {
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
	exec(`INSERT INTO stores (id, kode, nama, tipe) VALUES (?, ?, 'Toko Satuan', 'pusat')`, toko, "SI"+tag)
	t.Cleanup(func() {
		for _, q := range []string{
			`DELETE i FROM penjualan_item i JOIN penjualan p ON p.id = i.penjualan_id WHERE p.store_id = ?`,
			`DELETE FROM penjualan WHERE store_id = ?`,
			`DELETE FROM stok_masuk WHERE store_id = ?`,
			`DELETE FROM kode_harga WHERE store_id = ?`,
			`DELETE pm FROM produk_merk pm JOIN produk p ON p.id = pm.produk_id WHERE p.store_id = ?`,
			`DELETE FROM produk WHERE store_id = ?`,
			`DELETE FROM nama_produk WHERE store_id = ?`,
			`DELETE FROM merk WHERE store_id = ?`,
			`DELETE FROM setting_stok_ideal WHERE store_id = ?`,
			`DELETE FROM setting_harga_pasaran WHERE store_id = ?`,
			`DELETE u FROM harga_pasaran_usulan u JOIN produk_merk pm ON pm.id = u.produk_merk_id JOIN produk p ON p.id = pm.produk_id WHERE p.store_id = ?`,
			`DELETE FROM riwayat_ubah WHERE store_id = ?`,
			`DELETE FROM akses_panel WHERE store_id = ?`,
			`DELETE FROM akses_toko WHERE store_id = ?`,
			`DELETE FROM login_log WHERE store_id = ?`,
			`DELETE FROM users WHERE store_id = ?`,
			`DELETE FROM stores WHERE id = ?`,
		} {
			db.Exec(q, toko)
		}
	})
	hash, _ := auth.HashPassword("rahasia123")
	uid, uname := u(), "uji_si_"+tag
	exec(`INSERT INTO users (id, store_id, nama, username, password, role) VALUES (?, ?, 'Admin', ?, ?, 'admin')`, uid, toko, uname, hash)
	if err := auth.IsiAksesPeran(t.Context(), db, uid, toko, auth.RoleAdmin); err != nil {
		t.Fatal(err)
	}
	code, out := call("POST", "/api/v1/auth/login", "", map[string]string{"username": uname, "password": "rahasia123", "aplikasi": "admin"})
	if code != 200 {
		t.Fatalf("login: %d %v", code, out)
	}
	token := out["data"].(map[string]any)["token"].(string)

	np, merk, produk, pm := u(), u(), u(), u()
	exec(`INSERT INTO nama_produk (id, store_id, nama, kode_barcode) VALUES (?, ?, ?, 'SN')`, np, toko, "Kampas SI "+tag)
	exec(`INSERT INTO merk (id, store_id, nama, kode_barcode) VALUES (?, ?, 'MerkSI', 'SM')`, merk, toko)
	exec(`INSERT INTO produk (id, store_id, nama_produk_id) VALUES (?, ?, ?)`, produk, toko, np)
	exec(`INSERT INTO produk_merk (id, produk_id, merk_id, stok_ideal_otomatis) VALUES (?, ?, ?, 1)`, pm, produk, merk)
	// Terjual 10 pcs 3 hari lalu dan 20 pcs 20 hari lalu.
	jual := func(qty int, waktu time.Time) {
		nota := u()
		exec(`INSERT INTO penjualan (id, store_id, no_nota, kasir_id, metode, subtotal, jasa, total, bayar, status, created_at)
			VALUES (?, ?, ?, ?, 'cash', 0, 0, 0, 0, 'lunas', ?)`, nota, toko, "SI"+u()[:8], uid, waktu)
		exec(`INSERT INTO penjualan_item (id, penjualan_id, produk_merk_id, nama_produk, mobil, merk, qty, harga_satuan, total, modal_total)
			VALUES (?, ?, ?, 'Kampas', '', 'MerkSI', ?, 0, 0, 0)`, u(), nota, pm, qty)
	}
	jual(10, time.Now().AddDate(0, 0, -3))
	jual(20, time.Now().AddDate(0, 0, -20))

	ideal := func() int {
		t.Helper()
		var n int
		if err := db.QueryRow(`SELECT stok_ideal FROM produk_merk WHERE id = ?`, pm).Scan(&n); err != nil {
			t.Fatal(err)
		}
		return n
	}
	simpan := func(periode int, satuan string, perbarui int, satuanPerbarui string) (int, map[string]any) {
		return call("PUT", "/api/v1/setting/stok-ideal", token, map[string]any{
			"periode_bulan": periode, "periode_satuan": satuan, "persen_cadangan": 0,
			"perbarui_bulan": perbarui, "perbarui_satuan": satuanPerbarui})
	}

	// 2 minggu: hanya 10 pcs (3 hari lalu) → rata-rata 5 per minggu.
	if code, out := simpan(2, "minggu", 1, "minggu"); code != 200 {
		t.Fatalf("simpan minggu: %d %v", code, out)
	}
	if n := ideal(); n != 5 {
		t.Errorf("2 minggu: stok ideal %d, mau 5", n)
	}
	_, out = call("GET", "/api/v1/setting/stok-ideal", token, nil)
	if d := out["data"].(map[string]any); d["periode_satuan"] != "minggu" || d["perbarui_satuan"] != "minggu" {
		t.Errorf("setting tersimpan %v", d)
	}
	// 1 bulan: 30 pcs → 30 per bulan.
	if code, _ := simpan(1, "bulan", 1, "bulan"); code != 200 {
		t.Fatal("simpan bulan gagal")
	}
	if n := ideal(); n != 30 {
		t.Errorf("1 bulan: stok ideal %d, mau 30", n)
	}
	// 1 tahun: 30 pcs → 30 per tahun.
	if code, _ := simpan(1, "tahun", 1, "tahun"); code != 200 {
		t.Fatal("simpan tahun gagal")
	}
	if n := ideal(); n != 30 {
		t.Errorf("1 tahun: stok ideal %d, mau 30", n)
	}
	if code, _ := simpan(1, "hari", 1, "bulan"); code != 400 {
		t.Errorf("satuan hari diterima: %d", code)
	}
	// Klien lama tanpa satuan: dianggap bulan.
	if code, _ := call("PUT", "/api/v1/setting/stok-ideal", token, map[string]any{
		"periode_bulan": 1, "persen_cadangan": 0, "perbarui_bulan": 1}); code != 200 {
		t.Error("simpan tanpa satuan ditolak")
	}
	_, out = call("GET", "/api/v1/setting/stok-ideal", token, nil)
	if d := out["data"].(map[string]any); d["periode_satuan"] != "bulan" {
		t.Errorf("tanpa satuan → %v, mau bulan", d["periode_satuan"])
	}

	// Mulai tanggal: tiap 1 bulan mulai tanggal 1 → jadwal berikutnya tanggal 1 bulan depan.
	mulai := time.Now().AddDate(0, 0, -time.Now().Day()+1).Format("2006-01-02")
	if code, out := call("PUT", "/api/v1/setting/stok-ideal", token, map[string]any{
		"periode_bulan": 1, "persen_cadangan": 0, "perbarui_bulan": 1, "perbarui_satuan": "bulan", "perbarui_mulai": mulai}); code != 200 {
		t.Fatalf("simpan mulai tanggal: %d %v", code, out)
	}
	_, out = call("GET", "/api/v1/setting/stok-ideal", token, nil)
	d := out["data"].(map[string]any)
	awalBulanDepan := time.Date(time.Now().Year(), time.Now().Month()+1, 1, 0, 0, 0, 0, time.Local)
	if d["perbarui_mulai"] != mulai {
		t.Errorf("perbarui_mulai = %v, mau %s", d["perbarui_mulai"], mulai)
	}
	if b, _ := d["jadwal_berikut"].(string); b == "" {
		t.Errorf("jadwal_berikut kosong")
	} else if w, err := time.Parse(time.RFC3339, b); err != nil || !w.Equal(awalBulanDepan) {
		t.Errorf("jadwal_berikut = %s, mau %s", b, awalBulanDepan)
	}
	if code, _ := call("PUT", "/api/v1/setting/stok-ideal", token, map[string]any{
		"periode_bulan": 1, "persen_cadangan": 0, "perbarui_bulan": 1, "perbarui_mulai": "11-12-2026"}); code != 400 {
		t.Errorf("tanggal salah format diterima: %d", code)
	}
	// Tanpa tanggal mulai lagi → jadwal lama.
	if code, _ := call("PUT", "/api/v1/setting/stok-ideal", token, map[string]any{
		"periode_bulan": 1, "persen_cadangan": 0, "perbarui_bulan": 1}); code != 200 {
		t.Fatal("hapus tanggal mulai gagal")
	}
	_, out = call("GET", "/api/v1/setting/stok-ideal", token, nil)
	if d := out["data"].(map[string]any); d["perbarui_mulai"] != nil || d["jadwal_berikut"] != nil {
		t.Errorf("tanggal mulai tidak terhapus: %v", d)
	}

	// Jadwal: terakhir dihitung 8 hari lalu, perbarui tiap 1 minggu → sudah jatuh tempo; tiap 1 bulan → belum.
	exec(`UPDATE setting_stok_ideal SET terakhir_dihitung = NOW() - INTERVAL 8 DAY, perbarui_bulan = 1, perbarui_satuan = 'minggu' WHERE store_id = ?`, toko)
	jatuh := func() bool {
		var n int
		if err := db.QueryRow(`SELECT COUNT(*) FROM setting_stok_ideal WHERE store_id = ? AND
			(CASE perbarui_satuan WHEN 'minggu' THEN terakhir_dihitung + INTERVAL perbarui_bulan WEEK
			 WHEN 'tahun' THEN terakhir_dihitung + INTERVAL perbarui_bulan YEAR ELSE terakhir_dihitung + INTERVAL perbarui_bulan MONTH END) <= NOW()`,
			toko).Scan(&n); err != nil {
			t.Fatal(err)
		}
		return n == 1
	}
	if !jatuh() {
		t.Error("jadwal mingguan 8 hari lalu belum jatuh tempo")
	}
	exec(`UPDATE setting_stok_ideal SET perbarui_satuan = 'bulan' WHERE store_id = ?`, toko)
	if jatuh() {
		t.Error("jadwal bulanan 8 hari lalu sudah jatuh tempo")
	}
	// Hapus kelompok / keluar dari kelompok: stok ideal tiap merk diatur, "Dihitung Otomatis" langsung dihitung.
	merk2, pm2 := u(), u()
	exec(`INSERT INTO merk (id, store_id, nama, kode_barcode) VALUES (?, ?, 'MerkSI2', 'SL')`, merk2, toko)
	exec(`INSERT INTO produk_merk (id, produk_id, merk_id, stok_ideal_otomatis) VALUES (?, ?, ?, 1)`, pm2, produk, merk2)
	buatKelompok := func() string {
		k := u()
		exec(`INSERT INTO kelompok_merk (id, produk_id, nama, stok_ideal) VALUES (?, ?, 'Klp', 50)`, k, produk)
		exec(`UPDATE produk_merk SET kelompok_id = ?, stok_ideal = 0, stok_ideal_otomatis = 1 WHERE id IN (?, ?)`, k, pm, pm2)
		return k
	}
	merkState := func(id string) (ideal int, oto bool, adaKelompok bool) {
		t.Helper()
		var kel *string
		if err := db.QueryRow(`SELECT stok_ideal, stok_ideal_otomatis, kelompok_id FROM produk_merk WHERE id = ?`, id).Scan(&ideal, &oto, &kel); err != nil {
			t.Fatal(err)
		}
		return ideal, oto, kel != nil
	}
	k := buatKelompok()
	if code, out := call("DELETE", "/api/v1/kelompok/"+k, token, map[string]any{
		"stok_ideal_keluar":          map[string]int{pm2: 7},
		"stok_ideal_keluar_otomatis": map[string]bool{pm: true, pm2: false}}); code != 200 {
		t.Fatalf("hapus kelompok: %d %v", code, out)
	}
	if n, oto, kel := merkState(pm); n != 30 || !oto || kel {
		t.Errorf("hapus kelompok, merk otomatis: ideal %d otomatis %v kelompok %v; mau 30 true false", n, oto, kel)
	}
	if n, oto, kel := merkState(pm2); n != 7 || oto || kel {
		t.Errorf("hapus kelompok, merk manual: ideal %d otomatis %v kelompok %v; mau 7 false false", n, oto, kel)
	}
	// Manual tanpa angka ditolak, kelompok tidak terhapus.
	k = buatKelompok()
	if code, _ := call("DELETE", "/api/v1/kelompok/"+k, token, map[string]any{
		"stok_ideal_keluar_otomatis": map[string]bool{pm: true, pm2: false}}); code != 400 {
		t.Errorf("manual tanpa angka diterima: %d", code)
	}
	if _, _, kel := merkState(pm); !kel {
		t.Error("kelompok terhapus padahal ditolak")
	}
	// Klien lama tanpa body tetap bisa menghapus.
	if code, out := call("DELETE", "/api/v1/kelompok/"+k, token, nil); code != 200 {
		t.Fatalf("hapus kelompok tanpa body: %d %v", code, out)
	}
	// Edit kelompok: merk yang dikeluarkan dengan Dihitung Otomatis langsung dihitung.
	k = buatKelompok()
	if code, out := call("PUT", "/api/v1/kelompok/"+k, token, map[string]any{
		"nama": "Klp", "stok_ideal": 50, "stok_ideal_otomatis": false, "produk_merk_ids": []string{pm2},
		"stok_ideal_keluar_otomatis": map[string]bool{pm: true}}); code != 200 {
		t.Fatalf("edit kelompok: %d %v", code, out)
	}
	if n, oto, kel := merkState(pm); n != 30 || !oto || kel {
		t.Errorf("keluar kelompok otomatis: ideal %d otomatis %v kelompok %v; mau 30 true false", n, oto, kel)
	}
	// Waktu ubah harga pasaran (tanggal + jam): umum & lainnya tercatat; harga lainnya yang tidak berubah
	// waktunya tetap.
	if code, out := call("PUT", "/api/v1/produk-merk/"+pm, token, map[string]any{
		"harga_pasaran": 90000, "harga_lain": []map[string]any{{"nama": "Bengkel", "harga": 80000}, {"nama": "Grosir", "harga": 70000}}}); code != 200 {
		t.Fatalf("ubah merk: %d %v", code, out)
	}
	exec(`UPDATE produk_merk_harga_lain SET diubah = '2020-01-02 03:04:05' WHERE produk_merk_id = ?`, pm)
	if code, out := call("PUT", "/api/v1/produk-merk/"+pm, token, map[string]any{
		"harga_lain": []map[string]any{{"nama": "Bengkel", "harga": 80000}, {"nama": "Grosir", "harga": 75000}}}); code != 200 {
		t.Fatalf("ubah harga lain: %d %v", code, out)
	}
	_, out = call("GET", "/api/v1/produk/"+produk, token, nil)
	for _, x := range out["data"].(map[string]any)["merk"].([]any) {
		m := x.(map[string]any)
		if m["id"] != pm {
			continue
		}
		if m["harga_pasaran_diubah"] == nil {
			t.Error("harga_pasaran_diubah kosong")
		}
		for _, y := range m["harga_lain"].([]any) {
			h := y.(map[string]any)
			lamaTetap := h["diubah"] != nil && h["diubah"].(string)[:4] == "2020"
			if h["nama"] == "Bengkel" && !lamaTetap {
				t.Errorf("Bengkel tidak berubah tapi waktunya diganti: %v", h["diubah"])
			}
			if h["nama"] == "Grosir" && (h["diubah"] == nil || lamaTetap) {
				t.Errorf("Grosir berubah tapi waktunya tidak diperbarui: %v", h["diubah"])
			}
		}
	}
	// Tampilan Modal di Penjualan: modal acuan (Setting Harga Modal) + kode dari Setting Kode toko.
	for i, h := range []string{"J", "A", "B", "C", "D", "E", "F", "G", "H", "I"} {
		exec(`INSERT INTO kode_harga (store_id, jenis, huruf, angka) VALUES (?, 'modal', ?, ?)`, toko, h, fmt.Sprint(i))
	}
	exec(`INSERT INTO kode_harga (store_id, jenis, huruf, angka) VALUES (?, 'modal', 'K', '00'), (?, 'modal', 'L', '000')`, toko, toko)
	exec(`UPDATE stores SET kode_acak_modal = 0 WHERE id = ?`, toko)
	exec(`INSERT INTO stok_masuk (id, store_id, produk_merk_id, harga_modal, jumlah, sisa, tanggal_masuk, barcode)
		VALUES (?, ?, ?, 50000, 5, 5, CURDATE(), ?)`, u(), toko, pm, "BC"+tag)
	_, out = call("GET", "/api/v1/produk/"+produk, token, nil)
	for _, x := range out["data"].(map[string]any)["merk"].([]any) {
		m := x.(map[string]any)
		if m["id"] == pm && (m["modal_tampil"] != float64(50000) || m["modal_tampil_kode"] != "ELJ" || m["modal_tampil_tanggal"] == nil) {
			t.Errorf("modal tampil = %v kode %v tanggal %v; mau 50000 ELJ + tanggal", m["modal_tampil"], m["modal_tampil_kode"], m["modal_tampil_tanggal"])
		}
	}
	// Harga modal yang tampil: "Dihitung Otomatis" dilepas → modal manual; dicentang lagi → modal acuan.
	modalMerk := func() map[string]any {
		_, out := call("GET", "/api/v1/produk/"+produk, token, nil)
		for _, x := range out["data"].(map[string]any)["merk"].([]any) {
			if m := x.(map[string]any); m["id"] == pm {
				return m
			}
		}
		t.Fatal("merk tidak ada")
		return nil
	}
	if code, _ := call("PUT", "/api/v1/produk-merk/"+pm, token, map[string]any{"modal_otomatis": false}); code != 400 {
		t.Errorf("modal manual tanpa angka diterima: %d", code)
	}
	if code, out := call("PUT", "/api/v1/produk-merk/"+pm, token, map[string]any{"modal_otomatis": false, "modal_manual": 77000}); code != 200 {
		t.Fatalf("modal manual: %d %v", code, out)
	}
	if m := modalMerk(); m["modal_tampil"] != float64(77000) || m["modal_otomatis"] != false || m["modal_tampil_tanggal"] == nil {
		t.Errorf("modal manual: %v otomatis %v tanggal %v", m["modal_tampil"], m["modal_otomatis"], m["modal_tampil_tanggal"])
	}
	if code, _ := call("PUT", "/api/v1/produk-merk/"+pm, token, map[string]any{"modal_otomatis": true}); code != 200 {
		t.Fatal("kembali otomatis gagal")
	}
	if m := modalMerk(); m["modal_tampil"] != float64(50000) || m["modal_otomatis"] != true {
		t.Errorf("modal otomatis: %v otomatis %v; mau 50000 true", m["modal_tampil"], m["modal_otomatis"])
	}
	// Stok Ideal Minimal diisi manual per merk.
	if code, _ := call("PUT", "/api/v1/produk-merk/"+pm, token, map[string]any{"stok_ideal_minimal": -1}); code != 400 {
		t.Errorf("stok ideal minimal negatif diterima: %d", code)
	}
	if code, out := call("PUT", "/api/v1/produk-merk/"+pm, token, map[string]any{"stok_ideal_minimal": 5}); code != 200 {
		t.Fatalf("stok ideal minimal: %d %v", code, out)
	}
	_, out = call("GET", "/api/v1/stok-ideal", token, nil)
	adaMinimal := false
	for _, x := range out["data"].([]any) {
		if r := x.(map[string]any); r["id"] == pm {
			adaMinimal = r["stok_ideal_minimal"] == float64(5)
		}
	}
	if !adaMinimal {
		t.Error("stok_ideal_minimal 5 tidak muncul di daftar stok ideal")
	}
	// Stok ideal tidak boleh di bawah minimal: manual ditolak, otomatis dinaikkan ke minimal.
	if code, _ := call("PUT", "/api/v1/produk-merk/"+pm, token, map[string]any{"stok_ideal": 3}); code != 400 {
		t.Errorf("stok ideal 3 < minimal 5 diterima: %d", code)
	}
	if code, out := call("PUT", "/api/v1/produk-merk/"+pm, token, map[string]any{"stok_ideal": 8}); code != 200 {
		t.Errorf("stok ideal 8 >= minimal 5 ditolak: %d %v", code, out)
	}
	if code, _ := call("PUT", "/api/v1/produk-merk/"+pm, token, map[string]any{"stok_ideal_minimal": 20}); code != 400 {
		t.Errorf("minimal 20 > stok ideal manual 8 diterima: %d", code)
	}
	call("PUT", "/api/v1/produk-merk/"+pm, token, map[string]any{"stok_ideal_otomatis": true})
	if code, out := call("PUT", "/api/v1/produk-merk/"+pm, token, map[string]any{"stok_ideal_minimal": 20}); code != 200 {
		t.Fatalf("minimal 20 merk otomatis: %d %v", code, out)
	}
	var idealNaik int
	_ = db.QueryRow(`SELECT stok_ideal FROM produk_merk WHERE id = ?`, pm).Scan(&idealNaik)
	if idealNaik != 20 {
		t.Errorf("stok ideal otomatis dinaikkan ke minimal: %d; mau 20", idealNaik)
	}
	if code, out := call("PUT", "/api/v1/setting/stok-ideal", token, map[string]any{
		"periode_bulan": 3, "persen_cadangan": 40, "perbarui_bulan": 1}); code != 200 {
		t.Fatalf("hitung ulang stok ideal: %d %v", code, out)
	}
	_ = db.QueryRow(`SELECT stok_ideal FROM produk_merk WHERE id = ?`, pm).Scan(&idealNaik)
	if idealNaik < 20 {
		t.Errorf("hitung otomatis turun di bawah minimal: %d", idealNaik)
	}
	call("PUT", "/api/v1/produk-merk/"+pm, token, map[string]any{"stok_ideal_minimal": 0})
	// Pembulatan Tampilan Harga Modal juga berlaku untuk angka asli (bukan hanya kode).
	if code, out := call("PUT", "/api/v1/setting/pembulatan-modal", token, map[string]any{"pembulatan": []map[string]int{
		{"dari": 100000, "sampai": 200000, "bulat": 500}}}); code != 200 {
		t.Fatalf("pembulatan modal: %d %v", code, out)
	}
	if code, out := call("PUT", "/api/v1/produk-merk/"+pm, token, map[string]any{"modal_otomatis": false, "modal_manual": 150090}); code != 200 {
		t.Fatalf("modal manual 150090: %d %v", code, out)
	}
	if m := modalMerk(); m["modal_tampil"] != float64(150500) {
		t.Errorf("modal tampil dibulatkan: %v; mau 150500", m["modal_tampil"])
	}
	_, out = call("GET", "/api/v1/harga-pasaran", token, nil)
	ketemu := false
	for _, x := range out["data"].([]any) {
		r := x.(map[string]any)
		if r["produk_merk_id"] == pm {
			ketemu = true
			if r["harga_modal"] != float64(150500) {
				t.Errorf("Setting Harga harga_modal: %v; mau 150500", r["harga_modal"])
			}
		}
	}
	if !ketemu {
		t.Error("merk tidak ada di daftar Setting Harga")
	}
	call("PUT", "/api/v1/setting/pembulatan-modal", token, map[string]any{"pembulatan": []any{}})
	call("PUT", "/api/v1/produk-merk/"+pm, token, map[string]any{"modal_otomatis": true})
	// Harga pasaran merk "Dihitung Otomatis" yang diketik manual ikut pembulatan Setting Harga Pasaran Otomatis.
	if code, out := call("PUT", "/api/v1/setting/harga-pasaran", token, map[string]any{
		"periode_bulan": 1, "pembulatan": []map[string]any{{"dari": 100000, "sampai": 200000, "bulat": 500}}}); code != 200 {
		t.Fatalf("setting pembulatan: %d %v", code, out)
	}
	pasaran := func() float64 { return modalMerk()["harga_pasaran"].(float64) }
	call("PUT", "/api/v1/produk-merk/"+pm, token, map[string]any{"harga_pasaran": 150090, "harga_pasaran_otomatis": true})
	if n := pasaran(); n != 150500 {
		t.Errorf("otomatis: harga pasaran %v, mau 150500 (dibulatkan)", n)
	}
	call("PUT", "/api/v1/produk-merk/"+pm, token, map[string]any{"harga_pasaran": 150090, "harga_pasaran_otomatis": false})
	if n := pasaran(); n != 150090 {
		t.Errorf("manual: harga pasaran %v, mau 150090 (apa adanya)", n)
	}
	// Usulan turun: harga lama membawa tanggal ubahnya.
	exec(`INSERT INTO harga_pasaran_usulan (produk_merk_id, harga_lama, harga_baru, dibuat_at) VALUES (?, 150090, 140000, NOW())`, pm)
	_, out = call("GET", "/api/v1/harga-pasaran/usulan", token, nil)
	if l := out["data"].([]any); len(l) != 1 || l[0].(map[string]any)["harga_lama_diubah"] == nil {
		t.Errorf("usulan tanpa tanggal harga lama: %v", l)
	}
}





