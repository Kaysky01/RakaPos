package toko

import (
	"database/sql"
	"strings"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"

	"github.com/rakapos/backend/internal/api"
)

// RegisterKelola: Menu Toko pemilik — semua toko pusat & cabang di server (dijaga middleware: hanya pemilik).
func (h *Handler) RegisterKelola(r gin.IRouter) {
	r.GET("/kelola-toko", h.daftarSemua)
	r.POST("/kelola-toko", h.tambahToko)
	r.PUT("/kelola-toko/:id", h.ubahToko)
	r.DELETE("/kelola-toko/:id", h.hapusToko)
	r.PUT("/kelola-toko/regional/:id", h.ubahRegional)
}

type tokoKelola struct {
	ID           string  `json:"id"`
	Kode         string  `json:"kode"`
	Nama         string  `json:"nama"`
	Alamat       *string `json:"alamat"`
	Telp         *string `json:"telp"`
	Tipe         string  `json:"tipe"`
	Aktif        bool    `json:"aktif"`
	KelompokID   string  `json:"kelompok_id"`
	KelompokNama string  `json:"kelompok_nama"`
	// PelangganGabung: daftar pelanggan dipakai bersama satu regional (PDF hal. 74).
	PelangganGabung bool   `json:"pelanggan_gabung"`
	PusatID         string `json:"pusat_id"`
	JumlahAkun      int    `json:"jumlah_akun"`
	TokoIni         bool   `json:"toko_ini"`
}

// daftarSemua: semua toko, urut per regional (pusat dulu, lalu cabangnya).
func (h *Handler) daftarSemua(c *gin.Context) {
	rows, err := h.db.QueryContext(c, `
		SELECT s.id, s.kode, s.nama, s.alamat, s.telp, s.tipe, s.aktif,
		       COALESCE(k.id, ''), COALESCE(k.nama, ''), COALESCE(k.pelanggan_gabung, 0),
		       COALESCE((SELECT p.id FROM stores p WHERE p.kelompok_id = s.kelompok_id AND p.tipe = 'pusat'
		                 ORDER BY p.created_at LIMIT 1), s.id),
		       (SELECT COUNT(*) FROM akses_toko a JOIN users u ON u.id = a.user_id
		        WHERE a.store_id = s.id AND u.deleted_at IS NULL)
		FROM stores s LEFT JOIN kelompok_toko k ON k.id = s.kelompok_id
		ORDER BY COALESCE(k.nama, s.nama), s.tipe = 'cabang', s.nama`)
	if err != nil {
		api.Error(c, err)
		return
	}
	defer rows.Close()
	out := []tokoKelola{}
	for rows.Next() {
		var t tokoKelola
		var alamat, telp sql.NullString
		if err := rows.Scan(&t.ID, &t.Kode, &t.Nama, &alamat, &telp, &t.Tipe, &t.Aktif,
			&t.KelompokID, &t.KelompokNama, &t.PelangganGabung, &t.PusatID, &t.JumlahAkun); err != nil {
			api.Error(c, err)
			return
		}
		if alamat.Valid {
			t.Alamat = &alamat.String
		}
		if telp.Valid {
			t.Telp = &telp.String
		}
		t.TokoIni = t.ID == api.StoreID(c)
		out = append(out, t)
	}
	if err := rows.Err(); err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, out)
}

type tokoBaruBody struct {
	Nama   string  `json:"nama"`
	Alamat *string `json:"alamat"`
	Telp   *string `json:"telp"`
	Tipe   string  `json:"tipe"`     // pusat | cabang
	Pusat  string  `json:"pusat_id"` // wajib untuk cabang
	// Nama regional untuk pusat baru (kosong = "Regional <nama toko>").
	Regional string `json:"regional"`
}

// tambahToko: pusat baru = regional baru dengan katalog sendiri (kosong); cabang = ikut katalog pusatnya.
// Pemilik otomatis bisa membuka toko baru; akses akun lain diatur di Menu Akun.
func (h *Handler) tambahToko(c *gin.Context) {
	var b tokoBaruBody
	if !api.Bind(c, &b) {
		return
	}
	nama := strings.TrimSpace(b.Nama)
	switch {
	case nama == "":
		api.Error(c, api.BadRequest("Nama toko wajib diisi"))
		return
	case b.Tipe != "pusat" && b.Tipe != "cabang":
		api.Error(c, api.BadRequest("Jenis toko harus pusat atau cabang"))
		return
	case b.Tipe == "cabang" && b.Pusat == "":
		api.Error(c, api.BadRequest("Pilih toko pusat untuk cabang ini"))
		return
	}

	tx, err := h.db.BeginTx(c, nil)
	if err != nil {
		api.Error(c, err)
		return
	}
	defer tx.Rollback()

	var kelompokID string
	if b.Tipe == "pusat" {
		regional := strings.TrimSpace(b.Regional)
		if regional == "" {
			regional = "Regional " + nama
		}
		kelompokID = uuid.NewString()
		_, err = tx.ExecContext(c, `INSERT INTO kelompok_toko (id, nama) VALUES (?, ?)`, kelompokID, namaKelompokUnik(c, tx, regional))
	} else {
		var kid sql.NullString
		var tipe string
		var pusatNama string
		err = tx.QueryRowContext(c, `SELECT kelompok_id, tipe, nama FROM stores WHERE id = ? FOR UPDATE`, b.Pusat).Scan(&kid, &tipe, &pusatNama)
		switch {
		case err == sql.ErrNoRows:
			err = api.BadRequest("Toko pusat tidak ditemukan")
		case err == nil && tipe != "pusat":
			err = api.BadRequest("Cabang hanya bisa dibuat di bawah toko pusat")
		case err == nil && kid.Valid:
			kelompokID = kid.String
		case err == nil:
			// Pusat lama tanpa regional: buatkan dulu.
			kelompokID = uuid.NewString()
			if _, err = tx.ExecContext(c, `INSERT INTO kelompok_toko (id, nama) VALUES (?, ?)`,
				kelompokID, namaKelompokUnik(c, tx, "Regional "+pusatNama)); err == nil {
				_, err = tx.ExecContext(c, `UPDATE stores SET kelompok_id = ? WHERE id = ?`, kelompokID, b.Pusat)
			}
		}
	}
	var kode string
	if err == nil {
		kode, err = kodeTokoUnik(c, tx, nama)
	}
	if err == nil {
		_, err = tx.ExecContext(c, `
			INSERT INTO stores (id, kode, nama, alamat, telp, kelompok_id, tipe) VALUES (?, ?, ?, ?, ?, ?, ?)`,
			uuid.NewString(), kode, nama, teks(b.Alamat), teks(b.Telp), kelompokID, b.Tipe)
	}
	if err == nil {
		err = tx.Commit()
	}
	if err != nil {
		api.Error(c, err)
		return
	}
	h.daftarSemua(c)
}

// ubahToko: nama, alamat, telp, aktif. Toko nonaktif tidak bisa dipilih saat login dan sesi ke toko itu berhenti.
func (h *Handler) ubahToko(c *gin.Context) {
	var b struct {
		Nama   string  `json:"nama"`
		Alamat *string `json:"alamat"`
		Telp   *string `json:"telp"`
		Aktif  *bool   `json:"aktif"`
	}
	if !api.Bind(c, &b) {
		return
	}
	id := c.Param("id")
	nama := strings.TrimSpace(b.Nama)
	if nama == "" {
		api.Error(c, api.BadRequest("Nama toko wajib diisi"))
		return
	}
	aktif := b.Aktif == nil || *b.Aktif
	if !aktif {
		if id == api.StoreID(c) {
			api.Error(c, api.BadRequest("Toko yang sedang dibuka tidak bisa dinonaktifkan, pindah ke toko lain dulu"))
			return
		}
		var cabangAktif int
		if err := h.db.QueryRowContext(c, `
			SELECT COUNT(*) FROM stores s JOIN stores p ON p.id = ? AND p.tipe = 'pusat'
			WHERE s.kelompok_id = p.kelompok_id AND s.tipe = 'cabang' AND s.aktif = 1`, id).Scan(&cabangAktif); err != nil {
			api.Error(c, err)
			return
		}
		if cabangAktif > 0 {
			api.Error(c, api.BadRequest("Nonaktifkan dulu semua cabang dari toko pusat ini"))
			return
		}
	}
	res, err := h.db.ExecContext(c, `UPDATE stores SET nama = ?, alamat = ?, telp = ?, aktif = ? WHERE id = ?`,
		nama, teks(b.Alamat), teks(b.Telp), aktif, id)
	if err != nil {
		api.Error(c, err)
		return
	}
	if n, _ := res.RowsAffected(); n == 0 {
		var ada int
		_ = h.db.QueryRowContext(c, `SELECT COUNT(*) FROM stores WHERE id = ?`, id).Scan(&ada)
		if ada == 0 {
			api.Error(c, api.NotFound("Toko tidak ditemukan"))
			return
		}
	}
	h.daftarSemua(c)
}
