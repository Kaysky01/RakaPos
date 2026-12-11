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

// Kirim saldo cabang → toko pusat (PDF LAPORAN "Transfer Ke Toko Pusat" / "Kiriman Saldo Toko B"):
// toko pusat yang mengonfirmasi, lalu jumlahnya masuk kas toko pusat.
func TestKirimSaldoPusat(t *testing.T) {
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

	kelompok, pusat, cabang := u(), u(), u()
	exec(`INSERT INTO kelompok_toko (id, nama) VALUES (?, ?)`, kelompok, "Regional Saldo "+tag)
	exec(`INSERT INTO stores (id, kode, nama, kelompok_id, tipe) VALUES (?, ?, 'Pusat Saldo', ?, 'pusat')`, pusat, "PS"+tag, kelompok)
	exec(`INSERT INTO stores (id, kode, nama, kelompok_id, tipe) VALUES (?, ?, 'Cabang Saldo', ?, 'cabang')`, cabang, "CS"+tag, kelompok)
	t.Cleanup(func() {
		for _, s := range []string{cabang, pusat} {
			for _, q := range []string{
				`DELETE FROM penarikan_saldo WHERE store_id = ? OR ke_store_id = ?`,
				`DELETE FROM penjualan WHERE store_id = ? OR store_id = ?`,
				`DELETE FROM riwayat_ubah WHERE store_id = ? OR store_id = ?`,
				`DELETE FROM akses_panel WHERE store_id = ? OR store_id = ?`,
				`DELETE FROM akses_toko WHERE store_id = ? OR store_id = ?`,
				`DELETE FROM login_log WHERE store_id = ? OR store_id = ?`,
			} {
				db.Exec(q, s, s)
			}
		}
		db.Exec(`DELETE FROM users WHERE store_id IN (?, ?)`, pusat, cabang)
		db.Exec(`DELETE FROM stores WHERE id IN (?, ?)`, cabang, pusat)
		db.Exec(`DELETE FROM kelompok_toko WHERE id = ?`, kelompok)
	})

	hash, _ := auth.HashPassword("rahasia123")
	login := func(store, nama string) (string, string) {
		t.Helper()
		id, user := u(), "uji_sp_"+nama+"_"+tag
		exec(`INSERT INTO users (id, store_id, nama, username, password, role) VALUES (?, ?, ?, ?, ?, 'admin')`, id, store, nama, user, hash)
		if err := auth.IsiAksesPeran(t.Context(), db, id, store, auth.RoleAdmin); err != nil {
			t.Fatal(err)
		}
		code, out := call("POST", "/api/v1/auth/login", "", map[string]string{"username": user, "password": "rahasia123", "aplikasi": "admin"})
		if code != 200 {
			t.Fatalf("login %s: %d %v", nama, code, out)
		}
		return out["data"].(map[string]any)["token"].(string), id
	}
	tPusat, _ := login(pusat, "pusat")
	tCabang, idCabang := login(cabang, "cabang")

	// Saldo cash cabang 100.000.
	exec(`INSERT INTO penjualan (id, store_id, no_nota, kasir_id, metode, subtotal, jasa, total, bayar, status)
		VALUES (?, ?, ?, ?, 'cash', 100000, 0, 100000, 100000, 'lunas')`, u(), cabang, "SP"+tag, idCabang)

	saldo := func(token string) (cash int64) {
		t.Helper()
		_, out := call("GET", "/api/v1/laporan/keseluruhan", token, nil)
		return int64(out["data"].(map[string]any)["saldo_kas"].(map[string]any)["cash"].(float64))
	}
	menunggu := func(token string) []any {
		t.Helper()
		_, out := call("GET", "/api/v1/laporan", token, nil)
		return out["data"].(map[string]any)["penarikan_menunggu"].([]any)
	}

	// Toko pusat tidak bisa kirim "ke pusat".
	if code, _ := call("POST", "/api/v1/penarikan-saldo", tPusat, map[string]any{"jumlah": 1, "metode": "cash", "tujuan": "pusat"}); code != 400 {
		t.Errorf("pusat kirim ke pusat diterima: %d", code)
	}
	// Cabang kirim 40.000 cash ke pusat; nama penerima otomatis nama toko pusat.
	code, out := call("POST", "/api/v1/penarikan-saldo", tCabang, map[string]any{"jumlah": 40000, "metode": "cash", "tujuan": "pusat"})
	if code != 200 {
		t.Fatalf("kirim ke pusat: %d %v", code, out)
	}
	kirimID := out["data"].(map[string]any)["id"].(string)
	// Kiriman ke pemilik 10.000: tetap dikonfirmasi di cabang sendiri.
	if code, out := call("POST", "/api/v1/penarikan-saldo", tCabang, map[string]any{"jumlah": 10000, "metode": "cash", "atas_nama": "Pemilik"}); code != 200 {
		t.Fatalf("kirim ke pemilik: %d %v", code, out)
	}
	if s := saldo(tCabang); s != 50000 {
		t.Errorf("saldo cabang setelah kirim = %d, mau 50000", s)
	}

	mp, mc := menunggu(tPusat), menunggu(tCabang)
	if len(mp) != 1 || mp[0].(map[string]any)["asal_toko"] != "Cabang Saldo" || mp[0].(map[string]any)["atas_nama"] != "Pusat Saldo" {
		t.Errorf("menunggu di pusat: %v", mp)
	}
	if len(mc) != 1 || mc[0].(map[string]any)["tujuan"] != "pemilik" {
		t.Errorf("menunggu di cabang (hanya kiriman ke pemilik): %v", mc)
	}
	if saldo(tPusat) != 0 {
		t.Errorf("kas pusat bertambah sebelum dikonfirmasi")
	}
	// Cabang tidak bisa mengonfirmasi kiriman ke pusat; pusat bisa.
	if code, _ := call("POST", "/api/v1/penarikan-saldo/"+kirimID+"/terima", tCabang, nil); code != 404 {
		t.Errorf("cabang mengonfirmasi kiriman ke pusat: %d", code)
	}
	if code, out := call("POST", "/api/v1/penarikan-saldo/"+kirimID+"/terima", tPusat, nil); code != 200 {
		t.Fatalf("pusat konfirmasi: %d %v", code, out)
	}
	if s := saldo(tPusat); s != 40000 {
		t.Errorf("kas pusat setelah konfirmasi = %d, mau 40000", s)
	}
	if s := saldo(tCabang); s != 50000 {
		t.Errorf("saldo cabang berubah setelah konfirmasi = %d", s)
	}
	// Laporan KAS pusat: baris "Kiriman Saldo Cabang Saldo" dengan waktu; cabang: di Penarikan Saldo.
	hari := time.Now().Format("2006-01-02")
	_, out = call("GET", "/api/v1/laporan?dari="+hari+"&sampai="+hari, tPusat, nil)
	kas := out["data"].(map[string]any)["kas"].(map[string]any)
	masuk := kas["masuk"].([]any)
	if len(masuk) != 1 || masuk[0].(map[string]any)["kategori"] != "Kiriman Saldo Cabang Saldo" ||
		masuk[0].(map[string]any)["cash"].(float64) != 40000 || masuk[0].(map[string]any)["waktu"] == nil {
		t.Errorf("pemasukan kas pusat: %v", masuk)
	}
	if ak := kas["saldo_akhir"].(map[string]any)["cash"].(float64); ak != 40000 {
		t.Errorf("saldo akhir pusat = %v", ak)
	}
	_, out = call("GET", "/api/v1/laporan?dari="+hari+"&sampai="+hari, tCabang, nil)
	pc := out["data"].(map[string]any)["kas"].(map[string]any)["penarikan"].([]any)
	if len(pc) != 2 {
		t.Errorf("penarikan cabang: %v", pc)
	}
	// Sudah diterima pusat → tidak bisa dihapus cabang.
	if code, _ := call("DELETE", "/api/v1/penarikan-saldo/"+kirimID, tCabang, nil); code != 400 {
		t.Errorf("hapus kiriman yang sudah diterima: %d", code)
	}
}
