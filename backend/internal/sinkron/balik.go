package sinkron

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/rs/zerolog/log"

	"github.com/rakapos/backend/internal/api"
	"github.com/rakapos/backend/internal/auth"
)

// ruteBalik: transaksi offline yang boleh diputar ulang di server online (sama dengan rute yang dicatat di
// antrian oleh middleware.ModeLokal; dicek test), beserta label untuk tampilan.
var ruteBalik = map[string]string{
	"POST /api/v1/penjualan/kirim":           "Nota penjualan",
	"POST /api/v1/customer":                  "Customer baru",
	"POST /api/v1/kasir/:id/bayar":           "Pembayaran di kasir",
	"POST /api/v1/kasir/:id/batal":           "Batal nota di kasir",
	"POST /api/v1/hutang-customer/:id/bayar": "Bayar bon",
	"POST /api/v1/pengeluaran":               "Pengeluaran",
}

// RuteBalik dipakai test.
func RuteBalik() map[string]string { return ruteBalik }

// ItemKirim: satu transaksi offline dari antrian server lokal (url & body sudah memakai ID online).
type ItemKirim struct {
	AntrianID    int64  `json:"antrian_id"`
	Rute         string `json:"rute"`
	Metode       string `json:"metode"`
	URL          string `json:"url"`
	Body         string `json:"body"`
	ResponsLokal string `json:"respons_lokal"`
	UserID       string `json:"user_id"`
	UserNama     string `json:"user_nama"`
	Perangkat    string `json:"perangkat"`
	Waktu        string `json:"waktu"` // saat transaksi terjadi di toko (offline)
}

// HasilKirim: jawaban server online untuk satu item.
type HasilKirim struct {
	OK      bool            `json:"ok"`
	Masalah bool            `json:"masalah"`
	Alasan  string          `json:"alasan,omitempty"`
	Respons json.RawMessage `json:"respons,omitempty"`
}

// terimaKirim: POST /sinkron/kirim — putar ulang satu transaksi offline. Item yang sudah pernah diterima
// dijawab sama seperti dulu (tidak diproses dua kali). Ditolak (4xx) = masuk daftar masalah; gangguan server
// (5xx) = server lokal mencoba lagi nanti.
func (s *Server) terimaKirim(c *gin.Context) {
	var it ItemKirim
	if !api.Bind(c, &it) {
		return
	}
	slID, toko := c.GetString("sinkron_id"), c.GetString("sinkron_toko")
	var status int
	var simpan sql.NullString
	err := s.db.QueryRowContext(c, `SELECT status_http, respons FROM sinkron_terima WHERE server_lokal_id = ? AND antrian_id = ?`,
		slID, it.AntrianID).Scan(&status, &simpan)
	if err == nil {
		api.OK(c, hasilDari(status, []byte(simpan.String)))
		return
	}
	if !errors.Is(err, sql.ErrNoRows) {
		api.Error(c, err)
		return
	}
	if _, ok := ruteBalik[it.Rute]; !ok {
		api.Fail(c, http.StatusBadRequest, "Transaksi offline jenis ini tidak dikenal")
		return
	}

	status, body := s.putarUlang(c, it, toko)
	if status == 0 || status >= 500 {
		api.Fail(c, http.StatusBadGateway, "Server online gagal memproses transaksi offline, dicoba lagi nanti")
		return
	}
	hasil := hasilDari(status, body)
	if hasil.OK {
		s.rapikan(c, it, toko, body)
	} else if _, err := s.db.ExecContext(c, `
		INSERT IGNORE INTO sinkron_masalah (id, store_id, server_lokal_id, antrian_id, rute, url, body, respons_lokal,
		                                    user_id, user_nama, perangkat, waktu_offline, alasan)
		VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
		uuid.NewString(), toko, slID, it.AntrianID, it.Rute, it.URL, it.Body, it.ResponsLokal,
		it.UserID, it.UserNama, it.Perangkat, waktuAtauSekarang(it.Waktu), hasil.Alasan); err != nil {
		api.Error(c, err)
		return
	}
	if _, err := s.db.ExecContext(c, `
		INSERT INTO sinkron_terima (server_lokal_id, antrian_id, store_id, rute, status_http, respons) VALUES (?, ?, ?, ?, ?, ?)`,
		slID, it.AntrianID, toko, it.Rute, status, string(body)); err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, hasil)
}

func hasilDari(status int, body []byte) HasilKirim {
	if status >= 200 && status < 300 {
		var w struct {
			Data json.RawMessage `json:"data"`
		}
		_ = json.Unmarshal(body, &w)
		return HasilKirim{OK: true, Respons: w.Data}
	}
	var w struct {
		Error string `json:"error"`
	}
	_ = json.Unmarshal(body, &w)
	if w.Error == "" {
		w.Error = http.StatusText(status)
	}
	return HasilKirim{Masalah: true, Alasan: w.Error}
}

// waktuAtauSekarang: waktu offline dipotong ke detik. Pecahan detik tidak boleh ikut: kolom DATETIME membulatkannya
// ke atas, sehingga transaksi 23:59:59,6 pindah ke hari berikutnya di laporan.
func waktuAtauSekarang(w string) string {
	w = w[:min(len(w), 19)]
	if _, err := time.ParseInLocation("2006-01-02 15:04:05", w, time.Local); err != nil {
		return time.Now().Format("2006-01-02 15:04:05")
	}
	return w
}

// putarUlang: jalankan request transaksi offline lewat router server ini sendiri atas nama user aslinya,
// lengkap dengan aturan bisnisnya (stok FIFO, hutang, dll.).
func (s *Server) putarUlang(ctx context.Context, it ItemKirim, toko string) (int, []byte) {
	if s.Mesin == nil {
		return 0, nil
	}
	// Yang diputar ulang harus persis jenis transaksi offline yang diizinkan: label rute saja tidak cukup,
	// metode & alamatnya juga dicek (kalau tidak, pemegang kunci server lokal bisa menjalankan endpoint apa pun
	// atas nama akun mana pun di toko itu).
	if _, ok := ruteBalik[it.Rute]; !ok || !CocokRute(it.Rute, it.Metode, it.URL) {
		return http.StatusBadRequest, galat("Isi transaksi offline tidak cocok dengan jenisnya")
	}
	var username string
	var pemilik, punyaAkses bool
	err := s.db.QueryRowContext(ctx, `
		SELECT u.username, u.pemilik, EXISTS (SELECT 1 FROM akses_toko a WHERE a.user_id = u.id AND a.store_id = ?)
		FROM users u WHERE u.id = ? AND u.is_active = 1 AND u.deleted_at IS NULL`, toko, it.UserID).
		Scan(&username, &pemilik, &punyaAkses)
	if errors.Is(err, sql.ErrNoRows) {
		return http.StatusForbidden, galat("Akun " + it.UserNama + " sudah tidak aktif atau dihapus")
	}
	if err != nil {
		return 0, nil
	}
	if !pemilik && !punyaAkses {
		return http.StatusForbidden, galat("Akun " + it.UserNama + " sudah tidak punya akses ke toko ini")
	}
	token, err := auth.GenerateToken(it.UserID, username, toko, time.Now().Add(5*time.Minute))
	if err != nil {
		return 0, nil
	}
	req, err := http.NewRequestWithContext(ctx, it.Metode, it.URL, strings.NewReader(it.Body))
	if err != nil {
		return http.StatusBadRequest, galat("Isi transaksi offline rusak")
	}
	req.RemoteAddr = "127.0.0.1:1"
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Authorization", "Bearer "+token)
	req.Header.Set("X-Perangkat", bersihkanHeader(it.Perangkat))
	req.Header.Set(api.HeaderPutarUlang, api.RahasiaPutarUlang())
	rec := httptest.NewRecorder()
	s.Mesin.ServeHTTP(rec, req)
	return rec.Code, rec.Body.Bytes()
}

// CocokRute: metode sama dan path (tanpa query) persis pola rute; ":x" = satu segmen ID biasa.
func CocokRute(rute, metode, url string) bool {
	m, pola, ok := strings.Cut(rute, " ")
	if !ok || m != metode || strings.ContainsAny(url, "?#%\\") {
		return false
	}
	ps, us := strings.Split(pola, "/"), strings.Split(url, "/")
	if len(ps) != len(us) {
		return false
	}
	for i := range ps {
		if strings.HasPrefix(ps[i], ":") {
			if us[i] == "" || us[i] == "." || us[i] == ".." {
				return false
			}
			continue
		}
		if ps[i] != us[i] {
			return false
		}
	}
	return true
}

// bersihkanHeader: buang karakter kontrol & non-ASCII (nilai datang dari server lokal).
func bersihkanHeader(s string) string {
	b := make([]rune, 0, len(s))
	for _, r := range s {
		if r >= 0x20 && r < 0x7f {
			b = append(b, r)
		}
	}
	if len(b) > 100 {
		b = b[:100]
	}
	return string(b)
}

func galat(pesan string) []byte {
	b, _ := json.Marshal(gin.H{"error": pesan})
	return b
}

// rapikan: samakan data online dengan yang terjadi di toko — waktu transaksi saat offline (laporan harian
// tetap benar) dan nomor nota offline (sama dengan nota yang sudah dicetak).
func (s *Server) rapikan(ctx context.Context, it ItemKirim, toko string, body []byte) {
	waktu := waktuAtauSekarang(it.Waktu)
	idOnline := idData(body)
	idURL := segmenID(it.URL)
	var err error
	switch it.Rute {
	case "POST /api/v1/penjualan/kirim":
		noNota := ""
		var lokal struct {
			Data struct {
				NoNota string `json:"no_nota"`
			} `json:"data"`
		}
		if json.Unmarshal([]byte(it.ResponsLokal), &lokal) == nil {
			noNota = lokal.Data.NoNota
		}
		_, err = s.db.ExecContext(ctx, `UPDATE penjualan SET created_at = ?, no_nota = COALESCE(NULLIF(?, ''), no_nota)
			WHERE id = ? AND store_id = ?`, waktu, noNota, idOnline, toko)
	case "POST /api/v1/kasir/:id/bayar":
		_, err = s.db.ExecContext(ctx, `UPDATE penjualan SET dibayar_at = ? WHERE id = ? AND store_id = ?`, waktu, idURL, toko)
	case "POST /api/v1/hutang-customer/:id/bayar":
		_, err = s.db.ExecContext(ctx, `UPDATE bayar_bon SET created_at = ? WHERE penjualan_id = ? AND store_id = ? AND user_id = ?
			ORDER BY created_at DESC LIMIT 1`, waktu, idURL, toko, it.UserID)
	case "POST /api/v1/pengeluaran":
		_, err = s.db.ExecContext(ctx, `UPDATE pengeluaran SET created_at = ? WHERE id = ? AND store_id = ?`, waktu, idOnline, toko)
	case "POST /api/v1/customer":
		_, err = s.db.ExecContext(ctx, `UPDATE customer SET created_at = ? WHERE id = ? AND store_id = ?`, waktu, idOnline, toko)
	}
	if err != nil {
		log.Error().Err(err).Str("rute", it.Rute).Msg("sinkron balik: gagal merapikan waktu/nomor nota")
	}
}

// idData: field data.id pada respons JSON ("" kalau tidak ada).
func idData(body []byte) string {
	var w struct {
		Data struct {
			ID string `json:"id"`
		} `json:"data"`
	}
	_ = json.Unmarshal(body, &w)
	return w.Data.ID
}

// segmenID: id di path /api/v1/<jenis>/<id>/<aksi>.
func segmenID(url string) string {
	p := strings.Split(strings.Trim(strings.SplitN(url, "?", 2)[0], "/"), "/")
	if len(p) >= 4 {
		return p[3]
	}
	return ""
}

// ---------------------------------------------------------------- keputusan di Menu Admin

// RegisterMasalah: daftar transaksi offline yang ditolak & stok minus (di grup yang sudah login).
func (s *Server) RegisterMasalah(r gin.IRouter) {
	r.GET("/sinkron-masalah/ringkas", s.ringkasMasalah)
	r.GET("/sinkron-masalah", s.daftarMasalah)
	r.POST("/sinkron-masalah/:id/coba", s.cobaMasalah)
	r.POST("/sinkron-masalah/:id/lewati", s.lewatiMasalah)
	r.GET("/stok-minus", s.daftarStokMinus)
	r.POST("/stok-minus/:id/selesai", s.selesaiStokMinus)
}

// lingkupToko: pemilik melihat semua toko; selain itu toko yang sedang dibuka.
func lingkupToko(c *gin.Context, kolom string) (string, []any) {
	if api.Pemilik(c) {
		return "1 = 1", nil
	}
	return kolom + " = ?", []any{api.StoreID(c)}
}

func (s *Server) ringkasMasalah(c *gin.Context) {
	w1, a1 := lingkupToko(c, "store_id")
	var masalah, minus int
	if err := s.db.QueryRowContext(c, `SELECT COUNT(*) FROM sinkron_masalah WHERE status = 'menunggu' AND `+w1, a1...).
		Scan(&masalah); err != nil {
		api.Error(c, err)
		return
	}
	if err := s.db.QueryRowContext(c, `SELECT COUNT(*) FROM stok_minus WHERE selesai_at IS NULL AND `+w1, a1...).
		Scan(&minus); err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{"masalah": masalah, "stok_minus": minus})
}

func (s *Server) daftarMasalah(c *gin.Context) {
	w, args := lingkupToko(c, "m.store_id")
	st := c.DefaultQuery("status", "menunggu")
	rows, err := s.db.QueryContext(c, `
		SELECT m.id, m.store_id, COALESCE(t.nama, ''), m.rute, m.url, COALESCE(m.body, ''), m.user_nama, m.perangkat,
		       m.waktu_offline, m.alasan, m.status, m.created_at, COALESCE(u.nama, ''), m.diputus_at
		FROM sinkron_masalah m LEFT JOIN stores t ON t.id = m.store_id LEFT JOIN users u ON u.id = m.diputus_oleh
		WHERE m.status = ? AND `+w+` ORDER BY m.waktu_offline, m.antrian_id LIMIT 500`, append([]any{st}, args...)...)
	if err != nil {
		api.Error(c, err)
		return
	}
	defer rows.Close()
	out := []gin.H{}
	for rows.Next() {
		var id, toko, tokoNama, rute, url, body, user, perangkat, alasan, status, pemutus string
		var waktu, dibuat time.Time
		var diputus sql.NullTime
		if err := rows.Scan(&id, &toko, &tokoNama, &rute, &url, &body, &user, &perangkat, &waktu, &alasan, &status,
			&dibuat, &pemutus, &diputus); err != nil {
			api.Error(c, err)
			return
		}
		var isi any
		_ = json.Unmarshal([]byte(body), &isi)
		var tgl any
		if diputus.Valid {
			tgl = diputus.Time.Format("2006-01-02 15:04")
		}
		out = append(out, gin.H{"id": id, "toko": tokoNama, "jenis": ruteBalik[rute], "rute": rute, "url": url, "isi": isi,
			"user": user, "perangkat": perangkat, "waktu_offline": waktu.Format("2006-01-02 15:04:05"), "alasan": alasan,
			"status": status, "dikirim": dibuat.Format("2006-01-02 15:04"), "diputus_oleh": pemutus, "diputus_at": tgl})
	}
	if err := rows.Err(); err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, out)
}

// ambilMasalah: masalah yang masih menunggu dalam lingkup akun ini.
func (s *Server) ambilMasalah(c *gin.Context) (ItemKirim, string, error) {
	w, args := lingkupToko(c, "store_id")
	var it ItemKirim
	var toko string
	var waktu time.Time
	err := s.db.QueryRowContext(c, `
		SELECT antrian_id, rute, url, COALESCE(body, ''), COALESCE(respons_lokal, ''), user_id, user_nama, perangkat,
		       waktu_offline, store_id
		FROM sinkron_masalah WHERE id = ? AND status = 'menunggu' AND `+w, append([]any{c.Param("id")}, args...)...).
		Scan(&it.AntrianID, &it.Rute, &it.URL, &it.Body, &it.ResponsLokal, &it.UserID, &it.UserNama, &it.Perangkat, &waktu, &toko)
	if errors.Is(err, sql.ErrNoRows) {
		return it, "", api.NotFound("Masalah tidak ditemukan atau sudah diputuskan")
	}
	it.Metode = strings.SplitN(it.Rute, " ", 2)[0]
	it.Waktu = waktu.Format("2006-01-02 15:04:05.000")
	return it, toko, err
}

// cobaMasalah: putar ulang lagi (mis. setelah bon dibuka / akses diberikan lagi).
func (s *Server) cobaMasalah(c *gin.Context) {
	it, toko, err := s.ambilMasalah(c)
	if err != nil {
		api.Error(c, err)
		return
	}
	status, body := s.putarUlang(c, it, toko)
	if status == 0 || status >= 500 {
		api.Fail(c, http.StatusBadGateway, "Server gagal memproses, coba lagi")
		return
	}
	hasil := hasilDari(status, body)
	if hasil.OK {
		s.rapikan(c, it, toko, body)
		_, err = s.db.ExecContext(c, `UPDATE sinkron_masalah SET status = 'berhasil', diputus_oleh = ?, diputus_at = NOW() WHERE id = ?`,
			api.UserID(c), c.Param("id"))
	} else {
		_, err = s.db.ExecContext(c, `UPDATE sinkron_masalah SET alasan = ? WHERE id = ?`, hasil.Alasan, c.Param("id"))
	}
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, hasil)
}

// lewatiMasalah: transaksi offline ini tidak dimasukkan ke server online (keputusan tercatat).
func (s *Server) lewatiMasalah(c *gin.Context) {
	if _, _, err := s.ambilMasalah(c); err != nil {
		api.Error(c, err)
		return
	}
	if _, err := s.db.ExecContext(c, `UPDATE sinkron_masalah SET status = 'dilewati', diputus_oleh = ?, diputus_at = NOW() WHERE id = ?`,
		api.UserID(c), c.Param("id")); err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{"ok": true})
}

func (s *Server) daftarStokMinus(c *gin.Context) {
	w, args := lingkupToko(c, "x.store_id")
	rows, err := s.db.QueryContext(c, `
		SELECT x.id, COALESCE(t.nama, ''), CONCAT(np.nama, ' · ', m.nama), x.qty, COALESCE(pj.no_nota, ''), x.created_at,
		       COALESCE((SELECT SUM(s.sisa) FROM stok_masuk s WHERE s.produk_merk_id = x.produk_merk_id AND s.store_id = x.store_id), 0)
		FROM stok_minus x
		LEFT JOIN stores t ON t.id = x.store_id
		JOIN produk_merk pm ON pm.id = x.produk_merk_id JOIN produk p ON p.id = pm.produk_id
		JOIN nama_produk np ON np.id = p.nama_produk_id JOIN merk m ON m.id = pm.merk_id
		LEFT JOIN penjualan pj ON pj.id = x.penjualan_id
		WHERE x.selesai_at IS NULL AND `+w+` ORDER BY x.created_at DESC LIMIT 500`, args...)
	if err != nil {
		api.Error(c, err)
		return
	}
	defer rows.Close()
	out := []gin.H{}
	for rows.Next() {
		var id, toko, barang, nota string
		var qty, stok int
		var waktu time.Time
		if err := rows.Scan(&id, &toko, &barang, &qty, &nota, &waktu, &stok); err != nil {
			api.Error(c, err)
			return
		}
		out = append(out, gin.H{"id": id, "toko": toko, "barang": barang, "kurang": qty, "no_nota": nota,
			"waktu": waktu.Format("2006-01-02 15:04"), "stok_sekarang": stok})
	}
	if err := rows.Err(); err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, out)
}

func (s *Server) selesaiStokMinus(c *gin.Context) {
	w, args := lingkupToko(c, "store_id")
	res, err := s.db.ExecContext(c, `UPDATE stok_minus SET selesai_at = NOW(), selesai_oleh = ? WHERE id = ? AND selesai_at IS NULL AND `+w,
		append([]any{api.UserID(c), c.Param("id")}, args...)...)
	if err != nil {
		api.Error(c, err)
		return
	}
	if n, _ := res.RowsAffected(); n == 0 {
		api.Error(c, api.NotFound("Data tidak ditemukan"))
		return
	}
	api.OK(c, gin.H{"ok": true})
}
