package sinkron

import (
	"context"
	"database/sql"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"sort"
	"strings"
	"sync"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/go-sql-driver/mysql"
	"github.com/rs/zerolog/log"
)

// StatusLokal: keadaan sinkron server lokal (ditampilkan di aplikasi & GET /lokal/status).
type StatusLokal struct {
	Mode         string `json:"mode"` // online | lokal
	TokoID       string `json:"toko_id,omitempty"`
	TokoNama     string `json:"toko_nama,omitempty"`
	Server       string `json:"server,omitempty"`
	TerakhirOK   string `json:"terakhir_ok,omitempty"`
	TerakhirCoba string `json:"terakhir_coba,omitempty"`
	Error        string `json:"error,omitempty"`
	BarisMasuk   int64  `json:"baris_masuk"` // baris disalin pada siklus terakhir
	Siklus       int    `json:"siklus"`
	// AntrianOffline: transaksi offline yang belum terkirim ke server online. Selama > 0 data online
	// tidak ditarik supaya transaksi offline tidak tertimpa.
	AntrianOffline int `json:"antrian_offline"`
}

var (
	muStatus sync.Mutex
	status   = StatusLokal{Mode: "online"}
)

// Status: salinan status saat ini.
func Status() StatusLokal {
	muStatus.Lock()
	defer muStatus.Unlock()
	return status
}

// StatusHandler: GET /lokal/status (tanpa login) — dipakai aplikasi untuk tahu sedang di server lokal & kapan terakhir sinkron.
func StatusHandler(c *gin.Context) { c.JSON(http.StatusOK, gin.H{"data": Status()}) }

// Jalankan: loop sinkron server lokal sampai ctx selesai. Daftar ID dicocokkan setiap 10 siklus (dan saat mulai).
func Jalankan(ctx context.Context, db *sql.DB, server, kunci string, jeda time.Duration) {
	muStatus.Lock()
	status = StatusLokal{Mode: "lokal", Server: server}
	muStatus.Unlock()
	for siklus := 0; ; siklus++ {
		mulai := time.Now()
		n, err := SinkronSekali(ctx, db, server, kunci, siklus%10 == 0)
		muStatus.Lock()
		status.Siklus = siklus + 1
		status.TerakhirCoba = mulai.Format("2006-01-02 15:04:05")
		status.BarisMasuk = n
		if err != nil {
			status.Error = err.Error()
			log.Warn().Err(err).Msg("sinkron server lokal gagal")
		} else {
			status.Error = ""
			status.TerakhirOK = status.TerakhirCoba
		}
		muStatus.Unlock()
		select {
		case <-ctx.Done():
			return
		case <-time.After(jeda):
		}
	}
}

type klien struct {
	hc     *http.Client
	server string
	kunci  string
}

func (k *klien) get(ctx context.Context, path string, q url.Values, out any) error {
	u := strings.TrimRight(k.server, "/") + "/api/v1/sinkron/" + path
	if len(q) > 0 {
		u += "?" + q.Encode()
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, u, nil)
	if err != nil {
		return err
	}
	req.Header.Set(HeaderKunci, k.kunci)
	res, err := k.hc.Do(req)
	if err != nil {
		return fmt.Errorf("server online tidak terjangkau: %w", err)
	}
	defer res.Body.Close()
	body, err := io.ReadAll(res.Body)
	if err != nil {
		return err
	}
	var w struct {
		Data  json.RawMessage `json:"data"`
		Error string          `json:"error"`
	}
	if err := json.Unmarshal(body, &w); err != nil {
		return fmt.Errorf("jawaban server online tidak dikenal (%d)", res.StatusCode)
	}
	if res.StatusCode != http.StatusOK {
		return fmt.Errorf("server online menolak (%d): %s", res.StatusCode, w.Error)
	}
	return json.Unmarshal(w.Data, out)
}

// hitungAntrian: jumlah transaksi offline yang belum terkirim (juga dicatat di status).
func hitungAntrian(ctx context.Context, db *sql.DB) int {
	var n int
	_ = db.QueryRowContext(ctx, `SELECT COUNT(*) FROM antrian_offline WHERE terkirim_at IS NULL`).Scan(&n)
	muStatus.Lock()
	status.AntrianOffline = n
	muStatus.Unlock()
	return n
}

// SinkronSekali: satu siklus sinkron semua tabel. cekHapus = cocokkan juga daftar ID (hapus baris yang sudah
// tidak ada di server). Mengembalikan jumlah baris yang disalin.
func SinkronSekali(ctx context.Context, db *sql.DB, server, kunci string, cekHapus bool) (int64, error) {
	hitungAntrian(ctx, db)
	k := &klien{hc: &http.Client{Timeout: 90 * time.Second}, server: server, kunci: kunci}
	var info struct {
		TokoID   string `json:"toko_id"`
		TokoNama string `json:"toko_nama"`
	}
	if err := k.get(ctx, "info", nil, &info); err != nil {
		return 0, err
	}
	muStatus.Lock()
	status.TokoID, status.TokoNama = info.TokoID, info.TokoNama
	muStatus.Unlock()

	// 1. Transaksi offline dikirim dulu (berurutan). Selama belum habis, data online tidak ditarik supaya
	//    transaksi offline tidak tertimpa.
	if _, err := kirimAntrian(ctx, db, k); err != nil {
		hitungAntrian(ctx, db)
		return 0, fmt.Errorf("kirim transaksi offline: %w", err)
	}
	if n := hitungAntrian(ctx, db); n > 0 {
		return 0, fmt.Errorf("%d transaksi offline belum dikirim ke server online; tarik data ditunda", n)
	}
	// 2. Semua terkirim: data transaksi toko dimuat ulang dari server online.
	if err := muatUlangToko(ctx, db); err != nil {
		return 0, fmt.Errorf("muat ulang data toko: %w", err)
	}

	var total int64
	for _, t := range DaftarTabel {
		n, err := tarikTabel(ctx, db, k, t)
		total += n
		if err != nil {
			return total, fmt.Errorf("tabel %s: %w", t.Nama, err)
		}
		if cekHapus && t.BisaHapus {
			if err := cocokkanID(ctx, db, k, t); err != nil {
				return total, fmt.Errorf("cek hapus %s: %w", t.Nama, err)
			}
		}
	}
	return total, nil
}

func tarikTabel(ctx context.Context, db *sql.DB, k *klien, t Tabel) (int64, error) {
	var total int64
	kursor, err := bacaKursor(ctx, db, t.Nama)
	if err != nil {
		return 0, err
	}
	for {
		q := url.Values{"tabel": {t.Nama}, "batas": {"1000"}}
		if !t.Penuh && kursor != nil {
			kj, _ := json.Marshal(kursor.Kunci)
			q.Set("waktu", kursor.Waktu)
			q.Set("kunci", string(kj))
		}
		var p Paket
		if err := k.get(ctx, "tarik", q, &p); err != nil {
			return total, err
		}
		if err := simpanPaket(ctx, db, t, p); err != nil {
			return total, err
		}
		total += int64(len(p.Rows))
		if p.Berikut != nil {
			kursor = p.Berikut
		}
		if p.Selesai {
			return total, nil
		}
	}
}

func bacaKursor(ctx context.Context, db *sql.DB, tabel string) (*Kursor, error) {
	var waktu string
	var kunci sql.NullString
	err := db.QueryRowContext(ctx, `SELECT waktu, kunci FROM sinkron_status WHERE tabel = ?`, tabel).Scan(&waktu, &kunci)
	if errors.Is(err, sql.ErrNoRows) || (err == nil && waktu == "") {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	k := &Kursor{Waktu: waktu}
	_ = json.Unmarshal([]byte(kunci.String), &k.Kunci)
	return k, nil
}

// simpanPaket: upsert baris (pemeriksaan foreign key dimatikan karena salinan hanya sebagian data) dan kursor
// dalam satu transaksi. Tabel penuh: baris yang tidak ada lagi di server dihapus.
func simpanPaket(ctx context.Context, db *sql.DB, t Tabel, p Paket) error {
	conn, err := db.Conn(ctx)
	if err != nil {
		return err
	}
	defer conn.Close()
	if _, err := conn.ExecContext(ctx, `SET FOREIGN_KEY_CHECKS = 0`); err != nil {
		return err
	}
	// Sambungan kembali ke pool: pemeriksaan foreign key wajib dinyalakan lagi.
	defer conn.ExecContext(context.WithoutCancel(ctx), `SET FOREIGN_KEY_CHECKS = 1`)

	tx, err := conn.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if err := upsert(ctx, tx, t.Nama, p); err != nil {
		return err
	}
	if t.Penuh {
		if err := hapusSelain(ctx, tx, t, p.Rows); err != nil {
			return err
		}
	} else if p.Berikut != nil {
		kj, _ := json.Marshal(p.Berikut.Kunci)
		if _, err := tx.ExecContext(ctx, `
			INSERT INTO sinkron_status (tabel, waktu, kunci) VALUES (?, ?, ?)
			ON DUPLICATE KEY UPDATE waktu = VALUES(waktu), kunci = VALUES(kunci)`, t.Nama, p.Berikut.Waktu, string(kj)); err != nil {
			return err
		}
	}
	return tx.Commit()
}

func upsert(ctx context.Context, tx *sql.Tx, tabel string, p Paket) error {
	if len(p.Rows) == 0 {
		return nil
	}
	kolom := make([]string, 0, len(p.Rows[0]))
	for k := range p.Rows[0] {
		// Nama kolom datang dari server online dan dirakit ke SQL: hanya huruf, angka, garis bawah.
		if !namaAman(k) {
			return fmt.Errorf("nama kolom tidak sah di tabel %s: %q", tabel, k)
		}
		kolom = append(kolom, k)
	}
	sort.Strings(kolom)
	biner := map[string]bool{}
	for _, b := range p.Biner {
		biner[b] = true
	}
	daftar := make([]string, len(kolom))
	ubah := make([]string, len(kolom))
	for i, k := range kolom {
		daftar[i] = "`" + k + "`"
		ubah[i] = "`" + k + "` = VALUES(`" + k + "`)"
	}
	satu := "(" + strings.TrimSuffix(strings.Repeat("?, ", len(kolom)), ", ") + ")"
	const potong = 200
	for awal := 0; awal < len(p.Rows); awal += potong {
		akhir := min(awal+potong, len(p.Rows))
		tanda := make([]string, 0, akhir-awal)
		args := make([]any, 0, (akhir-awal)*len(kolom))
		for _, r := range p.Rows[awal:akhir] {
			tanda = append(tanda, satu)
			for _, k := range kolom {
				v, ada := r[k]
				switch {
				case !ada || v == nil:
					args = append(args, nil)
				case biner[k]:
					b, err := base64.StdEncoding.DecodeString(*v)
					if err != nil {
						return err
					}
					args = append(args, b)
				default:
					args = append(args, *v)
				}
			}
		}
		q := "INSERT INTO `" + tabel + "` (" + strings.Join(daftar, ", ") + ") VALUES " + strings.Join(tanda, ", ") +
			" ON DUPLICATE KEY UPDATE " + strings.Join(ubah, ", ")
		if _, err := tx.ExecContext(ctx, q, args...); err != nil {
			var me *mysql.MySQLError
			if errors.As(err, &me) && me.Number == 1054 {
				return fmt.Errorf("struktur database lokal berbeda dengan server online, perbarui server lokal: %w", err)
			}
			return err
		}
	}
	return nil
}

// hapusSelain: tabel penuh — hapus baris lokal yang tidak ada di daftar dari server.
func hapusSelain(ctx context.Context, tx *sql.Tx, t Tabel, rows []map[string]*string) error {
	q := "DELETE FROM `" + t.Nama + "`"
	var args []any
	if len(rows) > 0 {
		satu := "(" + strings.TrimSuffix(strings.Repeat("?, ", len(t.PK)), ", ") + ")"
		tanda := make([]string, len(rows))
		for i, r := range rows {
			tanda[i] = satu
			for _, pk := range t.PK {
				args = append(args, deref(r[pk]))
			}
		}
		q += " WHERE (" + kolomPK(t, "") + ") NOT IN (" + strings.Join(tanda, ", ") + ")"
	}
	_, err := tx.ExecContext(ctx, q, args...)
	return err
}

// cocokkanID: hapus baris lokal yang sudah dihapus permanen di server. Foreign key dinyalakan supaya anaknya
// ikut terhapus (cascade) seperti di server; kalau tertahan foreign key lain, dihapus tanpa pemeriksaan.
func cocokkanID(ctx context.Context, db *sql.DB, k *klien, t Tabel) error {
	var server []string
	if err := k.get(ctx, "id", url.Values{"tabel": {t.Nama}}, &server); err != nil {
		return err
	}
	ada := make(map[string]bool, len(server))
	for _, s := range server {
		ada[s] = true
	}
	rows, err := db.QueryContext(ctx, "SELECT CONCAT_WS('|', "+kolomPK(t, "")+") FROM `"+t.Nama+"`")
	if err != nil {
		return err
	}
	var hilang []string
	for rows.Next() {
		var s string
		if err := rows.Scan(&s); err != nil {
			rows.Close()
			return err
		}
		if !ada[s] {
			hilang = append(hilang, s)
		}
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return err
	}
	syarat := "(" + kolomPK(t, "") + ") = (" + strings.TrimSuffix(strings.Repeat("?, ", len(t.PK)), ", ") + ")"
	for _, h := range hilang {
		nilai := strings.Split(h, "|")
		if len(nilai) != len(t.PK) {
			continue
		}
		args := make([]any, len(nilai))
		for i, v := range nilai {
			args[i] = v
		}
		_, err := db.ExecContext(ctx, "DELETE FROM `"+t.Nama+"` WHERE "+syarat, args...)
		var me *mysql.MySQLError
		if errors.As(err, &me) && me.Number == 1451 {
			err = hapusTanpaFK(ctx, db, "DELETE FROM `"+t.Nama+"` WHERE "+syarat, args)
		}
		if err != nil {
			return err
		}
	}
	return nil
}

func hapusTanpaFK(ctx context.Context, db *sql.DB, q string, args []any) error {
	conn, err := db.Conn(ctx)
	if err != nil {
		return err
	}
	defer conn.Close()
	if _, err := conn.ExecContext(ctx, `SET FOREIGN_KEY_CHECKS = 0`); err != nil {
		return err
	}
	defer conn.ExecContext(context.WithoutCancel(ctx), `SET FOREIGN_KEY_CHECKS = 1`)
	_, err = conn.ExecContext(ctx, q, args...)
	return err
}

// namaAman: nama kolom/tabel hanya [A-Za-z0-9_], 1-64 karakter (batas MySQL).
func namaAman(s string) bool {
	if s == "" || len(s) > 64 {
		return false
	}
	for _, r := range s {
		if !(r == '_' || r >= '0' && r <= '9' || r >= 'a' && r <= 'z' || r >= 'A' && r <= 'Z') {
			return false
		}
	}
	return true
}
