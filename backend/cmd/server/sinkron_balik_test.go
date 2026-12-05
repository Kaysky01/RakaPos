package main

import (
	"bytes"
	"context"
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/go-sql-driver/mysql"
	"github.com/google/uuid"

	"github.com/rakapos/backend/internal/auth"
	"github.com/rakapos/backend/internal/config"
	"github.com/rakapos/backend/internal/middleware"
	"github.com/rakapos/backend/internal/sinkron"
)

// Rute yang dicatat di antrian offline = rute yang bisa diputar ulang di server online.
func TestRuteBalikSamaDenganAntrian(t *testing.T) {
	for rute, dicatat := range middleware.RuteOffline() {
		if _, ada := sinkron.RuteBalik()[rute]; dicatat != ada {
			t.Errorf("%s: dicatat di antrian=%v, bisa diputar ulang=%v", rute, dicatat, ada)
		}
	}
}

// Satu putaran penuh: transaksi saat offline di server lokal -> internet kembali -> sinkron balik ke server online.
// Butuh MySQL lokal; semua data uji dihapus di akhir.
func TestSinkronBalik(t *testing.T) {
	config.LoadEnv()
	db, err := config.NewDatabase()
	if err != nil {
		t.Skip("MySQL tidak tersedia:", err)
	}
	t.Cleanup(func() { db.Close() })
	gin.SetMode(gin.TestMode)
	sinkron.JedaKomit = 0
	ctx := context.Background()

	exec := func(d *sql.DB, q string, args ...any) {
		t.Helper()
		if _, err := d.Exec(q, args...); err != nil {
			t.Fatal(err)
		}
	}
	u := func() string { return uuid.NewString() }
	tag := u()[:6]

	// Server online: koneksi seperti hasil installer.
	cfg, err := mysql.ParseDSN(os.Getenv("DATABASE_URL"))
	if err != nil {
		t.Fatal(err)
	}
	cfgServer := *cfg
	cfgServer.ParseTime, cfgServer.InterpolateParams = true, false
	dbServer, err := sql.Open("mysql", cfgServer.FormatDSN())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { dbServer.Close() })
	tsOnline := httptest.NewServer(setupRouter(dbServer))
	t.Cleanup(tsOnline.Close)

	// Database server lokal (struktur sama).
	utama, lokalNama := cfg.DBName, "raka_pos_baliktest"
	exec(db, "DROP DATABASE IF EXISTS "+lokalNama)
	exec(db, "CREATE DATABASE "+lokalNama+" CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci")
	t.Cleanup(func() { db.Exec("DROP DATABASE IF EXISTS " + lokalNama) })
	rows, err := db.Query(`SELECT TABLE_NAME FROM information_schema.TABLES WHERE TABLE_SCHEMA = ?`, utama)
	if err != nil {
		t.Fatal(err)
	}
	var tabel []string
	for rows.Next() {
		var n string
		rows.Scan(&n)
		tabel = append(tabel, n)
	}
	rows.Close()
	for _, n := range tabel {
		exec(db, "CREATE TABLE "+lokalNama+".`"+n+"` LIKE `"+utama+"`.`"+n+"`")
	}
	cfgLokal := cfgServer
	cfgLokal.DBName = lokalNama
	lokal, err := sql.Open("mysql", cfgLokal.FormatDSN())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { lokal.Close() })

	// Toko uji (pusat, katalog sendiri): 1 barang, stok 3.
	toko := u()
	exec(db, `INSERT INTO stores (id, kode, nama, tipe) VALUES (?, ?, 'Toko Balik Uji', 'pusat')`, toko, "BU"+tag)
	t.Cleanup(func() {
		for _, q := range []string{
			`DELETE FROM sinkron_masalah WHERE store_id = ?`,
			`DELETE FROM sinkron_terima WHERE store_id = ?`,
			`DELETE FROM stok_minus WHERE store_id = ?`,
			`DELETE FROM server_lokal WHERE store_id = ?`,
			`DELETE FROM riwayat_ubah WHERE store_id = ?`,
			`DELETE s FROM penjualan_item_stok s JOIN penjualan_item i ON i.id = s.item_id JOIN penjualan p ON p.id = i.penjualan_id WHERE p.store_id = ?`,
			`DELETE i FROM penjualan_item i JOIN penjualan p ON p.id = i.penjualan_id WHERE p.store_id = ?`,
			`DELETE FROM penjualan WHERE store_id = ?`,
			`DELETE FROM pengeluaran WHERE store_id = ?`,
			`DELETE FROM customer WHERE store_id = ?`,
			`DELETE FROM stok_masuk WHERE store_id = ?`,
			`DELETE pm FROM produk_merk pm JOIN produk p ON p.id = pm.produk_id WHERE p.store_id = ?`,
			`DELETE FROM produk WHERE store_id = ?`,
			`DELETE FROM nama_produk WHERE store_id = ?`,
			`DELETE FROM merk WHERE store_id = ?`,
			`DELETE FROM users WHERE store_id = ?`,
			`DELETE FROM stores WHERE id = ?`,
		} {
			db.Exec(q, toko)
		}
	})
	np, merk, produk, pm := u(), u(), u(), u()
	exec(db, `INSERT INTO nama_produk (id, store_id, nama, kode_barcode) VALUES (?, ?, 'Oli Balik', 'OB')`, np, toko)
	exec(db, `INSERT INTO merk (id, store_id, nama, kode_barcode) VALUES (?, ?, 'MerkBalik', 'MB')`, merk, toko)
	exec(db, `INSERT INTO produk (id, store_id, nama_produk_id) VALUES (?, ?, ?)`, produk, toko, np)
	exec(db, `INSERT INTO produk_merk (id, produk_id, merk_id, harga_pasaran) VALUES (?, ?, ?, 5000)`, pm, produk, merk)
	batch := u()
	exec(db, `INSERT INTO stok_masuk (id, store_id, produk_merk_id, harga_modal, jumlah, sisa, tanggal_masuk, barcode)
		VALUES (?, ?, ?, 3000, 3, 3, '2026-01-01', 'OB1')`, batch, toko, pm)

	// Akun: kasir+penjualan (U), penjualan (V, aksesnya nanti dicabut), admin toko (A).
	hash, _ := auth.HashPassword("rahasia123")
	akun := map[string]string{}
	for _, x := range []struct{ nama, peran string }{{"u", "khusus"}, {"v", "penjualan"}, {"a", "admin"}} {
		id := u()
		akun[x.nama] = id
		exec(db, `INSERT INTO users (id, store_id, nama, username, password, role) VALUES (?, ?, ?, ?, ?, 'kasir')`,
			id, toko, "Uji "+strings.ToUpper(x.nama), "uji_bl_"+x.nama+"_"+tag, hash)
		switch x.peran {
		case "khusus":
			exec(db, `INSERT INTO akses_toko (user_id, store_id, peran) VALUES (?, ?, 'khusus')`, id, toko)
			exec(db, `INSERT INTO akses_panel (user_id, store_id, panel) VALUES (?, ?, 'penjualan'), (?, ?, 'kasir')`, id, toko, id, toko)
		default:
			if err := auth.IsiAksesPeran(ctx, db, id, toko, x.peran); err != nil {
				t.Fatal(err)
			}
		}
	}
	kunci := "RKS-balikuji" + tag
	h := sha256.Sum256([]byte(kunci))
	exec(db, `INSERT INTO server_lokal (id, store_id, nama, kunci_hash, dibuat_oleh) VALUES (?, ?, 'Uji Balik', ?, ?)`,
		u(), toko, hex.EncodeToString(h[:]), akun["a"])

	// Salinan awal ke server lokal.
	if _, err := sinkron.SinkronSekali(ctx, lokal, tsOnline.URL, kunci, true); err != nil {
		t.Fatalf("sinkron awal: %v", err)
	}

	// ---- Internet mati: transaksi di server lokal.
	t.Setenv("MODE", "lokal")
	rLokal := setupRouter(lokal)
	call := func(method, path, token string, body any) (int, map[string]any) {
		var buf bytes.Buffer
		if body != nil {
			_ = json.NewEncoder(&buf).Encode(body)
		}
		req := httptest.NewRequest(method, path, &buf)
		req.Header.Set("Content-Type", "application/json")
		req.Header.Set("X-Perangkat", "KASIR-BALIK - Kasir")
		if token != "" {
			req.Header.Set("Authorization", "Bearer "+token)
		}
		w := httptest.NewRecorder()
		rLokal.ServeHTTP(w, req)
		var out map[string]any
		_ = json.Unmarshal(w.Body.Bytes(), &out)
		return w.Code, out
	}
	data := func(out map[string]any) map[string]any { return out["data"].(map[string]any) }
	login := func(nama, app string) string {
		code, out := call("POST", "/api/v1/auth/login", "", map[string]string{
			"username": "uji_bl_" + nama + "_" + tag, "password": "rahasia123", "aplikasi": app})
		if code != 200 {
			t.Fatalf("login %s di server lokal: %d %v", nama, code, out)
		}
		return data(out)["token"].(string)
	}
	tU, tV := login("u", "penjualan"), login("v", "penjualan")

	code, out := call("POST", "/api/v1/customer", tU, map[string]any{"nama": "Pelanggan Offline " + tag})
	if code != 200 {
		t.Fatalf("customer offline: %d %v", code, out)
	}
	custLokal := data(out)["id"].(string)
	code, out = call("POST", "/api/v1/penjualan/kirim", tU, map[string]any{
		"customer_id": custLokal, "metode": "cash", "terminal": "1", "idem_key": "balik-" + tag,
		"items": []map[string]any{{"produk_merk_id": pm, "qty": 2, "harga_satuan": 5000}}})
	if code != 200 {
		t.Fatalf("nota offline: %d %v", code, out)
	}
	notaLokal, noNota := data(out)["id"].(string), data(out)["no_nota"].(string)
	if code, out := call("POST", "/api/v1/kasir/"+notaLokal+"/bayar", tU, map[string]any{"metode": "cash", "bayar": 10000}); code != 200 {
		t.Fatalf("bayar offline: %d %v", code, out)
	}
	if code, out := call("POST", "/api/v1/pengeluaran", tU, map[string]any{"keterangan": "Bensin " + tag, "jumlah": 20000, "metode": "cash"}); code != 200 {
		t.Fatalf("pengeluaran offline: %d %v", code, out)
	}
	if code, out := call("POST", "/api/v1/customer", tV, map[string]any{"nama": "Customer V " + tag}); code != 200 {
		t.Fatalf("customer offline V: %d %v", code, out)
	}
	// Transaksi terjadi kemarin (internet baru kembali hari ini): waktu harus tetap waktu offline.
	exec(lokal, `UPDATE antrian_offline SET created_at = '2026-01-02 10:00:00'`)

	// Sementara itu di server online: 2 barang terjual (sisa 1) dan akses V dicabut.
	exec(db, `UPDATE stok_masuk SET sisa = sisa - 2 WHERE id = ?`, batch)
	exec(db, `DELETE FROM akses_toko WHERE user_id = ? AND store_id = ?`, akun["v"], toko)

	// ---- Internet kembali: sinkron balik.
	if _, err := sinkron.SinkronSekali(ctx, lokal, tsOnline.URL, kunci, true); err != nil {
		t.Fatalf("sinkron balik: %v", err)
	}

	cek := func(d *sql.DB, q string, args ...any) string {
		t.Helper()
		var s sql.NullString
		if err := d.QueryRow(q, args...).Scan(&s); err != nil {
			t.Fatalf("%s: %v", q, err)
		}
		return s.String
	}
	// Nota masuk server online dengan nomor & waktu offline, sudah dibayar, customer = customer online yang benar.
	if n := cek(db, `SELECT COUNT(*) FROM penjualan WHERE store_id = ?`, toko); n != "1" {
		t.Fatalf("jumlah nota online: %s, mau 1", n)
	}
	if v := cek(db, `SELECT CONCAT(no_nota, '|', created_at, '|', status, '|', dibayar_at) FROM penjualan WHERE store_id = ?`, toko); v != noNota+"|2026-01-02 10:00:00|lunas|2026-01-02 10:00:00" {
		t.Errorf("nota online: %s (mau %s, waktu offline, lunas)", v, noNota)
	}
	if v := cek(db, `SELECT c.nama FROM penjualan p JOIN customer c ON c.id = p.customer_id WHERE p.store_id = ?`, toko); v != "Pelanggan Offline "+tag {
		t.Errorf("customer nota online: %q", v)
	}
	if v := cek(db, `SELECT CONCAT(COUNT(*), '|', MAX(created_at)) FROM customer WHERE store_id = ?`, toko); v != "1|2026-01-02 10:00:00" {
		t.Errorf("waktu customer online: %s", v)
	}
	if v := cek(db, `SELECT CONCAT(COUNT(*), '|', MIN(created_at)) FROM pengeluaran WHERE store_id = ?`, toko); v != "1|2026-01-02 10:00:00" {
		t.Errorf("pengeluaran online: %s (mau hanya milik U, waktu offline)", v)
	}
	// Stok online kurang 1: tetap tercatat, stok minus & ditandai.
	if v := cek(db, `SELECT SUM(sisa) FROM stok_masuk WHERE produk_merk_id = ? AND store_id = ?`, pm, toko); v != "-1" {
		t.Errorf("stok online setelah penjualan offline: %s, mau -1", v)
	}
	if v := cek(db, `SELECT CONCAT(COUNT(*), '|', COALESCE(SUM(qty), 0)) FROM stok_minus WHERE store_id = ?`, toko); v != "1|1" {
		t.Errorf("tanda stok minus: %s", v)
	}
	// Customer dari V ditolak (akses dicabut) -> daftar masalah, tidak masuk server online.
	if v := cek(db, `SELECT CONCAT(COUNT(*), '|', MAX(user_nama), '|', MAX(alasan)) FROM sinkron_masalah WHERE store_id = ? AND status = 'menunggu'`, toko); !strings.HasPrefix(v, "1|Uji V|") || !strings.Contains(v, "akses") {
		t.Errorf("masalah sinkron: %s", v)
	}

	// Server lokal: antrian habis, data dimuat ulang dari online (tidak dobel, ID = ID online).
	if v := cek(lokal, `SELECT COUNT(*) FROM antrian_offline WHERE terkirim_at IS NULL`); v != "0" {
		t.Errorf("antrian lokal tersisa %s", v)
	}
	if v := cek(lokal, `SELECT COUNT(*) FROM antrian_peta`); v != "0" {
		t.Errorf("peta ID lokal tidak dibersihkan: %s", v)
	}
	notaOnline := cek(db, `SELECT id FROM penjualan WHERE store_id = ?`, toko)
	if v := cek(lokal, `SELECT CONCAT(COUNT(*), '|', MAX(id)) FROM penjualan WHERE store_id = ?`, toko); v != "1|"+notaOnline {
		t.Errorf("nota di server lokal setelah sinkron: %s (mau 1|%s)", v, notaOnline)
	}
	if v := cek(lokal, `SELECT COUNT(*) FROM customer WHERE store_id = ?`, toko); v != "1" {
		t.Errorf("customer di server lokal dobel: %s", v)
	}

	// Kirim ulang item yang sama (mis. jawaban hilang di jalan) tidak menggandakan nota.
	var antrianID int64
	lokal.QueryRow(`SELECT MIN(id) FROM antrian_offline WHERE rute = 'POST /api/v1/penjualan/kirim'`).Scan(&antrianID)
	b, _ := json.Marshal(sinkron.ItemKirim{AntrianID: antrianID, Rute: "POST /api/v1/penjualan/kirim", Metode: "POST",
		URL: "/api/v1/penjualan/kirim", Body: `{}`, UserID: akun["u"]})
	req, _ := http.NewRequest("POST", tsOnline.URL+"/api/v1/sinkron/kirim", bytes.NewReader(b))
	req.Header.Set(sinkron.HeaderKunci, kunci)
	req.Header.Set("Content-Type", "application/json")
	if res, err := http.DefaultClient.Do(req); err != nil || res.StatusCode != 200 {
		t.Fatalf("kirim ulang: %v %v", err, res)
	}
	if n := cek(db, `SELECT COUNT(*) FROM penjualan WHERE store_id = ?`, toko); n != "1" {
		t.Errorf("kirim ulang menggandakan nota: %s", n)
	}

	// Pemegang kunci server lokal memalsukan item: label "Pengeluaran", isinya hapus akun V atas nama admin A.
	// Harus ditolak (masuk daftar masalah), akun V tetap ada.
	b, _ = json.Marshal(sinkron.ItemKirim{AntrianID: 9999, Rute: "POST /api/v1/pengeluaran", Metode: "DELETE",
		URL: "/api/v1/akun/" + akun["v"], UserID: akun["a"], UserNama: "Uji A"})
	req, _ = http.NewRequest("POST", tsOnline.URL+"/api/v1/sinkron/kirim", bytes.NewReader(b))
	req.Header.Set(sinkron.HeaderKunci, kunci)
	req.Header.Set("Content-Type", "application/json")
	if res, err := http.DefaultClient.Do(req); err != nil || res.StatusCode != 200 {
		t.Fatalf("kirim item palsu: %v %v", err, res)
	}
	if v := cek(db, `SELECT COUNT(*) FROM users WHERE id = ? AND deleted_at IS NULL`, akun["v"]); v != "1" {
		t.Fatal("item sinkron palsu berhasil menghapus akun")
	}
	if v := cek(db, `SELECT alasan FROM sinkron_masalah WHERE store_id = ? AND antrian_id = 9999`, toko); !strings.Contains(v, "tidak cocok") {
		t.Errorf("item palsu tidak masuk masalah: %q", v)
	}
	exec(db, `DELETE FROM sinkron_masalah WHERE store_id = ? AND antrian_id = 9999`, toko)

	// Keputusan di Menu Admin (server online): admin toko melihat & melewati masalah, menandai stok minus sudah dicek.
	online := func(method, path, token string, body any) (int, map[string]any) {
		var buf bytes.Buffer
		if body != nil {
			_ = json.NewEncoder(&buf).Encode(body)
		}
		req, _ := http.NewRequest(method, tsOnline.URL+path, &buf)
		req.Header.Set("Content-Type", "application/json")
		if token != "" {
			req.Header.Set("Authorization", "Bearer "+token)
		}
		res, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		defer res.Body.Close()
		var out map[string]any
		json.NewDecoder(res.Body).Decode(&out)
		return res.StatusCode, out
	}
	code, out = online("POST", "/api/v1/auth/login", "", map[string]string{"username": "uji_bl_a_" + tag, "password": "rahasia123", "aplikasi": "admin"})
	if code != 200 {
		t.Fatalf("login admin online: %d %v", code, out)
	}
	tA := data(out)["token"].(string)
	code, out = online("GET", "/api/v1/sinkron-masalah/ringkas", tA, nil)
	if code != 200 || data(out)["masalah"].(float64) != 1 || data(out)["stok_minus"].(float64) != 1 {
		t.Fatalf("ringkas masalah: %d %v", code, out)
	}
	code, out = online("GET", "/api/v1/sinkron-masalah", tA, nil)
	if code != 200 || len(out["data"].([]any)) != 1 {
		t.Fatalf("daftar masalah: %d %v", code, out)
	}
	m := out["data"].([]any)[0].(map[string]any)
	if m["jenis"] != "Customer baru" || m["perangkat"] != "KASIR-BALIK - Kasir" || m["waktu_offline"] != "2026-01-02 10:00:00" {
		t.Errorf("isi masalah: %v", m)
	}
	if code, out := online("POST", "/api/v1/sinkron-masalah/"+m["id"].(string)+"/lewati", tA, nil); code != 200 {
		t.Errorf("lewati masalah: %d %v", code, out)
	}
	code, out = online("GET", "/api/v1/stok-minus", tA, nil)
	if code != 200 || len(out["data"].([]any)) != 1 {
		t.Fatalf("daftar stok minus: %d %v", code, out)
	}
	sm := out["data"].([]any)[0].(map[string]any)
	if code, out := online("POST", "/api/v1/stok-minus/"+sm["id"].(string)+"/selesai", tA, nil); code != 200 {
		t.Errorf("stok minus selesai: %d %v", code, out)
	}
	code, out = online("GET", "/api/v1/sinkron-masalah/ringkas", tA, nil)
	if code != 200 || data(out)["masalah"].(float64) != 0 || data(out)["stok_minus"].(float64) != 0 {
		t.Errorf("ringkas setelah diputuskan: %d %v", code, out)
	}
}
