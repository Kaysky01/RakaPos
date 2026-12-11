package laporan

import (
	"database/sql"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/rakapos/backend/internal/api"
	"github.com/rakapos/backend/internal/poin"
)

// ---- Daftar Karyawan (PDF hal. 57–59) ----
// Karyawan = baris users di toko ini; karyawan tanpa akun login punya username NULL.

type bodyKaryawan struct {
	Nama         string  `json:"nama"`
	Pekerjaan    string  `json:"pekerjaan"`
	Telp         string  `json:"telp"`
	Alamat       string  `json:"alamat"`
	TanggalMasuk string  `json:"tanggal_masuk"` // YYYY-MM-DD, boleh kosong
	GajiBulanan  int64   `json:"gaji_bulanan"`
	UangHarian   int64   `json:"uang_harian"`
	NilaiPoin    int64   `json:"nilai_poin"`
	GajiMulai    *string `json:"gaji_mulai"` // edit: gaji baru dihitung mulai tanggal ini (kosong = bulan ini penuh)
}

func (b *bodyKaryawan) cek() (tanggalMasuk any, err error) {
	b.Nama = strings.TrimSpace(b.Nama)
	switch {
	case b.Nama == "":
		return nil, api.BadRequest("Nama karyawan wajib diisi")
	case len([]rune(b.Nama)) > 150 || len([]rune(b.Pekerjaan)) > 60 || len(b.Telp) > 30 || len([]rune(b.Alamat)) > 255:
		return nil, api.BadRequest("Isian terlalu panjang")
	case b.GajiBulanan < 0 || b.UangHarian < 0 || b.NilaiPoin < 0:
		return nil, api.BadRequest("Nominal tidak boleh minus")
	}
	if t := strings.TrimSpace(b.TanggalMasuk); t != "" {
		if _, err := time.Parse("2006-01-02", t); err != nil {
			return nil, api.BadRequest("Format tanggal masuk kerja harus YYYY-MM-DD")
		}
		return t, nil
	}
	return nil, nil
}

func (h *Handler) tambahKaryawan(c *gin.Context) {
	var b bodyKaryawan
	if !api.Bind(c, &b) {
		return
	}
	masuk, err := b.cek()
	if err != nil {
		api.Error(c, err)
		return
	}
	id := uuid.NewString()
	if _, err := h.db.ExecContext(c, `INSERT INTO users (id, store_id, nama, username, password, role, is_active,
		pekerjaan, telp, alamat, tanggal_masuk, gaji_bulanan, uang_harian, nilai_poin)
		VALUES (?, ?, ?, NULL, NULL, 'penjualan', 1, ?, ?, ?, ?, ?, ?, ?)`,
		id, api.StoreID(c), b.Nama, kosongNil(strings.TrimSpace(b.Pekerjaan)), kosongNil(strings.TrimSpace(b.Telp)), kosongNil(strings.TrimSpace(b.Alamat)), masuk,
		b.GajiBulanan, b.UangHarian, b.NilaiPoin); err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{"id": id})
}

// ubahKaryawan: Edit Karyawan. Gaji bulanan yang berubah dengan gaji_mulai di tengah bulan dihitung sebanding hari
// (lihat gajiBulanSQL); tanpa gaji_mulai / mulai ≤ awal bulan ini = langsung berlaku penuh bulan ini.
func (h *Handler) ubahKaryawan(c *gin.Context) {
	var b bodyKaryawan
	if !api.Bind(c, &b) {
		return
	}
	masuk, err := b.cek()
	if err != nil {
		api.Error(c, err)
		return
	}
	var mulai *time.Time
	if b.GajiMulai != nil && strings.TrimSpace(*b.GajiMulai) != "" {
		t, err := time.ParseInLocation("2006-01-02", strings.TrimSpace(*b.GajiMulai), time.Local)
		if err != nil {
			api.Error(c, api.BadRequest("Format tanggal mulai gaji harus YYYY-MM-DD"))
			return
		}
		mulai = &t
	}
	awal := awalBulan(time.Now())
	err = h.tx(c, func(tx *sql.Tx) error {
		var gaji int64
		var baru sql.NullInt64
		var baruMulai sql.NullTime
		err := tx.QueryRowContext(c, `SELECT gaji_bulanan, gaji_baru, gaji_baru_mulai FROM users
			WHERE id = ? AND store_id = ? AND deleted_at IS NULL FOR UPDATE`, c.Param("id"), api.StoreID(c)).
			Scan(&gaji, &baru, &baruMulai)
		if err == sql.ErrNoRows {
			return api.NotFound("Karyawan tidak ditemukan")
		}
		if err != nil {
			return err
		}
		// Gaji baru yang sudah berlaku sejak sebelum bulan ini dijadikan gaji tetap.
		if baru.Valid && baruMulai.Valid && !baruMulai.Time.After(awal) {
			gaji, baru, baruMulai = baru.Int64, sql.NullInt64{}, sql.NullTime{}
		}
		terakhir := gaji
		if baru.Valid {
			terakhir = baru.Int64
		}
		switch {
		case b.GajiBulanan == terakhir && mulai == nil:
			// gaji tidak diubah
		case mulai == nil || !mulai.After(awal):
			gaji, baru, baruMulai = b.GajiBulanan, sql.NullInt64{}, sql.NullTime{}
		default:
			baru, baruMulai = sql.NullInt64{Int64: b.GajiBulanan, Valid: true}, sql.NullTime{Time: *mulai, Valid: true}
		}
		var mulaiStr any
		if baruMulai.Valid {
			mulaiStr = baruMulai.Time.Format("2006-01-02")
		}
		_, err = tx.ExecContext(c, `UPDATE users SET nama = ?, pekerjaan = ?, telp = ?, alamat = ?, tanggal_masuk = ?,
			gaji_bulanan = ?, gaji_baru = ?, gaji_baru_mulai = ?, uang_harian = ?, nilai_poin = ? WHERE id = ?`,
			b.Nama, kosongNil(strings.TrimSpace(b.Pekerjaan)), kosongNil(strings.TrimSpace(b.Telp)), kosongNil(strings.TrimSpace(b.Alamat)), masuk,
			gaji, baru, mulaiStr, b.UangHarian, b.NilaiPoin, c.Param("id"))
		return err
	})
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{"id": c.Param("id")})
}

// hapusKaryawan: hanya karyawan tanpa akun login; akun dihapus lewat Setting Daftar Akun (ada aturan admin terakhir,
// akses toko lain, dst.). Riwayat gaji/uang harian tetap tersimpan (hapus lunak).
func (h *Handler) hapusKaryawan(c *gin.Context) {
	var username sql.NullString
	err := h.db.QueryRowContext(c, `SELECT username FROM users WHERE id = ? AND store_id = ? AND deleted_at IS NULL`,
		c.Param("id"), api.StoreID(c)).Scan(&username)
	if err == sql.ErrNoRows {
		api.Error(c, api.NotFound("Karyawan tidak ditemukan"))
		return
	}
	if err != nil {
		api.Error(c, err)
		return
	}
	if username.Valid {
		api.Error(c, api.BadRequest("Karyawan ini punya akun login: hapus akunnya di Setting Daftar Akun"))
		return
	}
	if _, err := h.db.ExecContext(c, `UPDATE users SET deleted_at = NOW(), is_active = 0 WHERE id = ?`, c.Param("id")); err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, nil)
}

// detailKaryawan: popup Buka — data, gaji & sisa gaji, point × nilai point, tidak hadir, dan history transaksi
// untuk satu bulan (?bulan=YYYY-MM, bawaan bulan ini).
func (h *Handler) detailKaryawan(c *gin.Context) {
	storeID, id := api.StoreID(c), c.Param("id")
	awal := awalBulan(time.Now())
	if b := c.Query("bulan"); b != "" {
		t, err := time.ParseInLocation("2006-01", b, time.Local)
		if err != nil {
			api.Error(c, api.BadRequest("Format bulan harus YYYY-MM"))
			return
		}
		awal = t
	}
	akhir := awal.AddDate(0, 1, 0)

	var nama, role string
	var username, pekerjaan, telp, alamat sql.NullString
	var masuk, baruMulai sql.NullTime
	var gajiDasar, harian, nilaiPoin, gajiBulan, sisa, potong int64
	var baru sql.NullInt64
	var aktif bool
	err := h.db.QueryRowContext(c, `SELECT u.nama, u.role, u.username, u.pekerjaan, u.telp, u.alamat, u.tanggal_masuk,
		       u.gaji_bulanan, u.gaji_baru, u.gaji_baru_mulai, u.uang_harian, u.nilai_poin, u.is_active,
		       `+gajiBulanSQL(awal)+`, `+sisaGajiSQL(awal)+`, `+potongGajiSQL(awal)+`
		FROM users u WHERE u.id = ? AND u.store_id = ? AND u.deleted_at IS NULL`, id, storeID).
		Scan(&nama, &role, &username, &pekerjaan, &telp, &alamat, &masuk, &gajiDasar, &baru, &baruMulai, &harian,
			&nilaiPoin, &aktif, &gajiBulan, &sisa, &potong)
	if err == sql.ErrNoRows {
		api.Error(c, api.NotFound("Karyawan tidak ditemukan"))
		return
	}
	if err != nil {
		api.Error(c, err)
		return
	}

	aturan, err := poin.Muat(c, h.db, storeID)
	if err != nil {
		api.Error(c, err)
		return
	}
	hasil, err := aturan.PerKaryawan(c, h.db, storeID, awal, akhir, id)
	if err != nil {
		api.Error(c, err)
		return
	}
	jumlahPoin := hasil[id].Total()

	tidakHadir := []gin.H{}
	rows, err := h.db.QueryContext(c, `SELECT id, tanggal, ijin, potong_gaji FROM kehadiran
		WHERE karyawan_id = ? AND hadir = 0 AND tanggal >= ? AND tanggal < ? ORDER BY tanggal`, id, awal, akhir)
	if err != nil {
		api.Error(c, err)
		return
	}
	for rows.Next() {
		var kid string
		var tgl time.Time
		var ijin sql.NullString
		var potongGaji bool
		if err := rows.Scan(&kid, &tgl, &ijin, &potongGaji); err != nil {
			rows.Close()
			api.Error(c, err)
			return
		}
		tidakHadir = append(tidakHadir, gin.H{"id": kid, "tanggal": tgl.Format("2006-01-02"), "ijin": ns(ijin), "potong_gaji": potongGaji})
	}
	rows.Close()

	transaksi := []gin.H{}
	rows, err = h.db.QueryContext(c, `SELECT id, jumlah, jenis, metode, created_at FROM pengeluaran_karyawan
		WHERE karyawan_id = ? AND store_id = ? AND created_at >= ? AND created_at < ? ORDER BY created_at DESC`,
		id, storeID, awal, akhir)
	if err != nil {
		api.Error(c, err)
		return
	}
	defer rows.Close()
	for rows.Next() {
		var tid, jenis, metode string
		var jumlah int64
		var waktu time.Time
		if err := rows.Scan(&tid, &jumlah, &jenis, &metode, &waktu); err != nil {
			api.Error(c, err)
			return
		}
		transaksi = append(transaksi, gin.H{"id": tid, "jumlah": jumlah, "jenis": jenis, "metode": metode,
			"waktu": waktu.Format("2006-01-02 15:04:05")})
	}
	if err := rows.Err(); err != nil {
		api.Error(c, err)
		return
	}

	tanggal := func(t sql.NullTime) any {
		if !t.Valid {
			return nil
		}
		return t.Time.Format("2006-01-02")
	}
	var gajiBaru any
	if baru.Valid {
		gajiBaru = baru.Int64
	}
	api.OK(c, gin.H{
		"id": id, "nama": nama, "role": role, "pekerjaan": ns(pekerjaan), "pekerjaan_label": pekerjaanLabel(pekerjaan, role),
		"punya_akun": username.Valid, "username": ns(username), "aktif": aktif,
		"telp": ns(telp), "alamat": ns(alamat), "tanggal_masuk": tanggal(masuk),
		"gaji_bulanan": gajiDasar, "gaji_baru": gajiBaru, "gaji_baru_mulai": tanggal(baruMulai),
		"uang_harian": harian, "nilai_poin": nilaiPoin,
		"bulan": awal.Format("2006-01"), "gaji_bulan": gajiBulan, "potongan": potong, "sisa_gaji": sisa,
		"poin": jumlahPoin, "poin_rupiah": jumlahPoin * nilaiPoin, "poin_aktif": aturan.Aktif,
		"tidak_hadir": tidakHadir, "transaksi": transaksi,
	})
}

// potongGaji: centang "Potong Gaji" pada hari tidak hadir.
func (h *Handler) potongGaji(c *gin.Context) {
	var b struct {
		Potong bool `json:"potong_gaji"`
	}
	if !api.Bind(c, &b) {
		return
	}
	res, err := h.db.ExecContext(c, `UPDATE kehadiran SET potong_gaji = ? WHERE id = ? AND store_id = ? AND hadir = 0`,
		b.Potong, c.Param("id"), api.StoreID(c))
	if err != nil {
		api.Error(c, err)
		return
	}
	if n, _ := res.RowsAffected(); n == 0 {
		var ada int
		if err := h.db.QueryRowContext(c, `SELECT COUNT(*) FROM kehadiran WHERE id = ? AND store_id = ? AND hadir = 0`,
			c.Param("id"), api.StoreID(c)).Scan(&ada); err != nil || ada == 0 {
			api.Error(c, api.NotFound("Data tidak hadir tidak ditemukan"))
			return
		}
	}
	api.OK(c, gin.H{"potong_gaji": b.Potong})
}

// bayarGaji: popup Bayar Gaji (tombol Bayar Sekarang) — sama dengan Ambil Gaji Bulanan di Pembukuan.
func (h *Handler) bayarGaji(c *gin.Context) {
	var b struct {
		Jumlah int64  `json:"jumlah"`
		Metode string `json:"metode"`
	}
	if !api.Bind(c, &b) {
		return
	}
	if b.Jumlah < 1 {
		api.Error(c, api.BadRequest("Isi gaji yang diambil"))
		return
	}
	if err := metodeKas(b.Metode); err != nil {
		api.Error(c, err)
		return
	}
	id, err := h.catatPengeluaranKaryawan(c, c.Param("id"), "gaji", b.Jumlah, b.Metode)
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{"id": id})
}
