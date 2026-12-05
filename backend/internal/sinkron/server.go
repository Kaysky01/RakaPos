package sinkron

import (
	"crypto/rand"
	"crypto/sha256"
	"database/sql"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"net/http"
	"strconv"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"

	"github.com/rakapos/backend/internal/api"
)

// HeaderKunci: kunci server lokal pada request tarik data.
const HeaderKunci = "X-Kunci-Sinkron"

// JedaKomit: baris yang baru berubah beberapa detik terakhir ditunda ke tarikan berikutnya, supaya transaksi
// yang belum selesai komit (sinkron_at lebih awal dari yang sudah terlihat) tidak terlewat. Test boleh mengubahnya.
var JedaKomit = 5 * time.Second

type Server struct {
	db *sql.DB
	// Mesin: router server ini sendiri, untuk memutar ulang transaksi offline (diisi setelah router dibuat).
	Mesin http.Handler
}

func NewServer(db *sql.DB) *Server { return &Server{db: db} }

// RegisterKunci: kelola kunci server lokal toko yang sedang dibuka (di grup yang sudah login).
func (s *Server) RegisterKunci(r gin.IRouter) {
	r.GET("/server-lokal", s.daftarKunci)
	r.POST("/server-lokal", s.buatKunci)
	r.DELETE("/server-lokal/:id", s.hapusKunci)
}

// RegisterTarik: endpoint untuk server lokal, diautentikasi dengan kunci (bukan akun user).
func (s *Server) RegisterTarik(r gin.IRouter) {
	g := r.Group("/sinkron", s.authKunci)
	g.GET("/info", s.info)
	g.GET("/tarik", s.tarik)
	g.GET("/id", s.daftarID)
	g.POST("/kirim", s.terimaKirim)
}

func hashKunci(k string) string {
	h := sha256.Sum256([]byte(strings.TrimSpace(k)))
	return hex.EncodeToString(h[:])
}

func (s *Server) authKunci(c *gin.Context) {
	kunci := c.GetHeader(HeaderKunci)
	if kunci == "" {
		api.Fail(c, http.StatusUnauthorized, "Kunci server lokal belum diisi")
		return
	}
	var id, toko, tokoNama, katalog string
	err := s.db.QueryRowContext(c, `
		SELECT sl.id, s.id, s.nama,
		       COALESCE((SELECT p.id FROM stores p WHERE p.kelompok_id = s.kelompok_id AND p.tipe = 'pusat'
		                 ORDER BY p.created_at LIMIT 1), s.id)
		FROM server_lokal sl JOIN stores s ON s.id = sl.store_id AND s.aktif = 1
		WHERE sl.kunci_hash = ? AND sl.aktif = 1`, hashKunci(kunci)).Scan(&id, &toko, &tokoNama, &katalog)
	if errors.Is(err, sql.ErrNoRows) {
		api.Fail(c, http.StatusUnauthorized, "Kunci server lokal tidak berlaku (dicabut atau salah)")
		return
	}
	if err != nil {
		api.Error(c, err)
		return
	}
	c.Set("sinkron_id", id)
	c.Set("sinkron_toko", toko)
	c.Set("sinkron_toko_nama", tokoNama)
	c.Set("sinkron_katalog", katalog)
	c.Next()
}

// info: awal setiap siklus sinkron; sekaligus mencatat kapan & dari mana server lokal terakhir terhubung.
func (s *Server) info(c *gin.Context) {
	_, _ = s.db.ExecContext(c, `UPDATE server_lokal SET terakhir_sinkron = NOW(), terakhir_ip = ? WHERE id = ?`,
		c.ClientIP(), c.GetString("sinkron_id"))
	nama := make([]string, len(DaftarTabel))
	for i, t := range DaftarTabel {
		nama[i] = t.Nama
	}
	api.OK(c, gin.H{
		"toko_id": c.GetString("sinkron_toko"), "toko_nama": c.GetString("sinkron_toko_nama"),
		"katalog_id": c.GetString("sinkron_katalog"), "server_waktu": time.Now().Format(time.RFC3339), "tabel": nama,
	})
}

// Paket: satu halaman data satu tabel.
type Paket struct {
	Rows    []map[string]*string `json:"rows"`
	Biner   []string             `json:"biner"` // kolom berisi base64 (blob)
	Selesai bool                 `json:"selesai"`
	Berikut *Kursor              `json:"berikut"`
}

// Kursor: posisi tarikan (sinkron_at + nilai PK baris terakhir).
type Kursor struct {
	Waktu string   `json:"waktu"`
	Kunci []string `json:"kunci"`
}

// tarik: baris tabel milik toko yang berubah setelah kursor, urut sinkron_at lalu PK. Tabel penuh: semua baris.
func (s *Server) tarik(c *gin.Context) {
	t, ok := cariTabel(c.Query("tabel"))
	if !ok {
		api.Fail(c, http.StatusBadRequest, "Tabel tidak dikenal")
		return
	}
	batas, _ := strconv.Atoi(c.DefaultQuery("batas", "1000"))
	if batas < 1 || batas > 5000 {
		batas = 1000
	}
	lingkup, args := lingkupSQL(t.Lingkup, c.GetString("sinkron_toko"), c.GetString("sinkron_katalog"))
	q := "SELECT t.* FROM `" + t.Nama + "` t WHERE " + lingkup
	if t.Penuh {
		q += " LIMIT 100000"
	} else {
		q += " AND t.sinkron_at <= NOW(3) - INTERVAL ? MICROSECOND"
		args = append(args, JedaKomit.Microseconds())
		if waktu := c.Query("waktu"); waktu != "" {
			var kunci []string
			if err := json.Unmarshal([]byte(c.DefaultQuery("kunci", "[]")), &kunci); err != nil || len(kunci) != len(t.PK) {
				api.Fail(c, http.StatusBadRequest, "Kursor sinkron tidak valid")
				return
			}
			tanda := strings.TrimSuffix(strings.Repeat("?, ", len(t.PK)), ", ")
			q += " AND (t.sinkron_at > ? OR (t.sinkron_at = ? AND (" + kolomPK(t, "t.") + ") > (" + tanda + ")))"
			args = append(args, waktu, waktu)
			for _, k := range kunci {
				args = append(args, k)
			}
		}
		q += " ORDER BY t.sinkron_at, " + kolomPK(t, "t.") + " LIMIT " + strconv.Itoa(batas)
	}
	paket, err := bacaPaket(c, s.db, q, args, t)
	if err != nil {
		api.Error(c, err)
		return
	}
	paket.Selesai = t.Penuh || len(paket.Rows) < batas
	api.OK(c, paket)
}

func bacaPaket(c *gin.Context, db *sql.DB, q string, args []any, t Tabel) (Paket, error) {
	p := Paket{Rows: []map[string]*string{}, Biner: []string{}}
	rows, err := db.QueryContext(c, q, args...)
	if err != nil {
		return p, err
	}
	defer rows.Close()
	tipe, err := rows.ColumnTypes()
	if err != nil {
		return p, err
	}
	biner := make([]bool, len(tipe))
	for i, ct := range tipe {
		n := strings.ToUpper(ct.DatabaseTypeName())
		if strings.Contains(n, "BLOB") || strings.Contains(n, "BINARY") {
			biner[i] = true
			p.Biner = append(p.Biner, ct.Name())
		}
	}
	for rows.Next() {
		nilai := make([]any, len(tipe))
		ptr := make([]any, len(tipe))
		for i := range nilai {
			ptr[i] = &nilai[i]
		}
		if err := rows.Scan(ptr...); err != nil {
			return p, err
		}
		baris := make(map[string]*string, len(tipe))
		for i, ct := range tipe {
			if b, ok := nilai[i].([]byte); ok && biner[i] {
				v := base64.StdEncoding.EncodeToString(b)
				baris[ct.Name()] = &v
				continue
			}
			baris[ct.Name()] = api.NilaiTeks(nilai[i], ct.DatabaseTypeName())
		}
		p.Rows = append(p.Rows, baris)
	}
	if err := rows.Err(); err != nil {
		return p, err
	}
	if n := len(p.Rows); n > 0 && !t.Penuh {
		akhir := p.Rows[n-1]
		k := &Kursor{Waktu: deref(akhir["sinkron_at"])}
		for _, pk := range t.PK {
			k.Kunci = append(k.Kunci, deref(akhir[pk]))
		}
		p.Berikut = k
	}
	return p, nil
}

func deref(s *string) string {
	if s == nil {
		return ""
	}
	return *s
}

// daftarID: semua PK baris milik toko untuk tabel yang bisa dihapus permanen (server lokal menghapus sisanya).
func (s *Server) daftarID(c *gin.Context) {
	t, ok := cariTabel(c.Query("tabel"))
	if !ok || !t.BisaHapus {
		api.Fail(c, http.StatusBadRequest, "Tabel tidak dikenal")
		return
	}
	lingkup, args := lingkupSQL(t.Lingkup, c.GetString("sinkron_toko"), c.GetString("sinkron_katalog"))
	rows, err := s.db.QueryContext(c, "SELECT CONCAT_WS('|', "+kolomPK(t, "t.")+") FROM `"+t.Nama+"` t WHERE "+lingkup, args...)
	if err != nil {
		api.Error(c, err)
		return
	}
	defer rows.Close()
	out := []string{}
	for rows.Next() {
		var k string
		if err := rows.Scan(&k); err != nil {
			api.Error(c, err)
			return
		}
		out = append(out, k)
	}
	if err := rows.Err(); err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, out)
}

// ---------------------------------------------------------------- kelola kunci (Menu Admin)

func (s *Server) daftarKunci(c *gin.Context) {
	rows, err := s.db.QueryContext(c, `
		SELECT id, nama, aktif, created_at, terakhir_sinkron, COALESCE(terakhir_ip, '')
		FROM server_lokal WHERE store_id = ? ORDER BY created_at DESC`, api.StoreID(c))
	if err != nil {
		api.Error(c, err)
		return
	}
	defer rows.Close()
	out := []gin.H{}
	for rows.Next() {
		var id, nama, ip string
		var aktif bool
		var dibuat time.Time
		var terakhir sql.NullTime
		if err := rows.Scan(&id, &nama, &aktif, &dibuat, &terakhir, &ip); err != nil {
			api.Error(c, err)
			return
		}
		var t any
		if terakhir.Valid {
			t = terakhir.Time.Format("2006-01-02 15:04:05")
		}
		out = append(out, gin.H{"id": id, "nama": nama, "aktif": aktif, "dibuat": dibuat.Format("2006-01-02 15:04"),
			"terakhir_sinkron": t, "terakhir_ip": ip})
	}
	if err := rows.Err(); err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, out)
}

// buatKunci: kunci baru untuk server lokal toko ini. Kuncinya hanya ditampilkan sekali (yang disimpan hash).
func (s *Server) buatKunci(c *gin.Context) {
	var b struct {
		Nama string `json:"nama"`
	}
	if !api.Bind(c, &b) {
		return
	}
	nama := strings.TrimSpace(b.Nama)
	if nama == "" {
		api.Fail(c, http.StatusBadRequest, "Isi nama server lokal, mis. Komputer Kasir 1")
		return
	}
	// Satu server lokal per toko: dua server lokal akan membuat nomor nota offline yang sama (L...).
	var ada string
	err := s.db.QueryRowContext(c, `SELECT nama FROM server_lokal WHERE store_id = ? AND aktif = 1 LIMIT 1`, api.StoreID(c)).Scan(&ada)
	if err == nil {
		api.Fail(c, http.StatusConflict, "Toko ini sudah punya server lokal ("+ada+"). Cabut kunci lama dulu kalau mau pindah komputer.")
		return
	}
	if !errors.Is(err, sql.ErrNoRows) {
		api.Error(c, err)
		return
	}
	acak := make([]byte, 24)
	if _, err := rand.Read(acak); err != nil {
		api.Error(c, err)
		return
	}
	kunci := "RKS-" + hex.EncodeToString(acak)
	id := uuid.NewString()
	if _, err := s.db.ExecContext(c, `
		INSERT INTO server_lokal (id, store_id, nama, kunci_hash, dibuat_oleh) VALUES (?, ?, ?, ?, ?)`,
		id, api.StoreID(c), nama, hashKunci(kunci), api.UserID(c)); err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{"id": id, "nama": nama, "kunci": kunci})
}

// hapusKunci: cabut kunci; server lokal yang memakainya langsung tidak bisa menarik data lagi.
func (s *Server) hapusKunci(c *gin.Context) {
	res, err := s.db.ExecContext(c, `DELETE FROM server_lokal WHERE id = ? AND store_id = ?`, c.Param("id"), api.StoreID(c))
	if err != nil {
		api.Error(c, err)
		return
	}
	if n, _ := res.RowsAffected(); n == 0 {
		api.Error(c, api.NotFound("Kunci tidak ditemukan"))
		return
	}
	api.OK(c, gin.H{"ok": true})
}
