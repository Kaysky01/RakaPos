package laporan

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/rakapos/backend/internal/api"
)

// pembukuan: Menu Pembukuan untuk satu tanggal (bawaan hari ini). Tanpa angka keuntungan.
func (h *Handler) pembukuan(c *gin.Context) {
	storeID := api.StoreID(c)
	d, err := time.ParseInLocation("2006-01-02", c.DefaultQuery("tanggal", time.Now().Format("2006-01-02")), time.Local)
	if err != nil {
		api.Error(c, api.BadRequest("Format tanggal harus YYYY-MM-DD"))
		return
	}
	besok := d.AddDate(0, 0, 1)
	r, err := h.rincian(c, storeID, d, besok)
	if err != nil {
		api.Error(c, err)
		return
	}
	saldo, err := h.saldoKas(c, storeID)
	if err != nil {
		api.Error(c, err)
		return
	}
	harian, err := h.listPengeluaran(c, storeID, d, besok)
	if err != nil {
		api.Error(c, err)
		return
	}
	karyawan, err := h.listPengeluaranKaryawan(c, storeID, d, besok)
	if err != nil {
		api.Error(c, err)
		return
	}
	bayarSales, err := h.listBayarSales(c, storeID, d, besok)
	if err != nil {
		api.Error(c, err)
		return
	}
	retur, err := h.listRetur(c, storeID, d, besok)
	if err != nil {
		api.Error(c, err)
		return
	}
	bayarBon, err := h.listBayarBon(c, storeID, d, besok)
	if err != nil {
		api.Error(c, err)
		return
	}
	menunggu, err := h.penarikanMenunggu(c, storeID)
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{
		"tanggal":              d.Format("2006-01-02"),
		"pemasukan_kas":        r.PemasukanKas,
		"bon":                  gin.H{"jumlah": r.Pendapatan.Bon, "nota": r.JumlahNotaBon}, // bon baru dikurangi retur potong bon
		"saldo_kas":            saldo,
		"pengeluaran_harian":   harian,
		"pengeluaran_karyawan": karyawan,
		"bayar_sales":          bayarSales,
		"retur":                retur,
		"bayar_bon":            bayarBon,
		"penarikan_menunggu":   menunggu,
	})
}

func (h *Handler) hapusPengeluaran(c *gin.Context) {
	res, err := h.db.ExecContext(c, `DELETE FROM pengeluaran WHERE id = ? AND store_id = ?`, c.Param("id"), api.StoreID(c))
	if err != nil {
		api.Error(c, err)
		return
	}
	if n, _ := res.RowsAffected(); n == 0 {
		api.Error(c, api.NotFound("Pengeluaran tidak ditemukan"))
		return
	}
	api.OK(c, nil)
}

func awalBulan(t time.Time) time.Time {
	return time.Date(t.Year(), t.Month(), 1, 0, 0, 0, 0, time.Local)
}

// gajiBulanSQL: gaji bulan yang dimulai awal (alias users = u). Kalau gaji diedit "dihitung mulai tanggal" di
// tengah bulan, bulan itu dihitung sebanding jumlah hari gaji lama & baru. Tanggal ditulis langsung (dibuat dari
// time.Time, bukan masukan pengguna) karena dipakai berkali-kali dalam satu ekspresi.
func gajiBulanSQL(awal time.Time) string {
	a, b := "'"+awal.Format("2006-01-02")+"'", "'"+awal.AddDate(0, 1, 0).Format("2006-01-02")+"'"
	return `(CASE WHEN u.gaji_baru_mulai IS NULL OR u.gaji_baru_mulai >= ` + b + ` THEN u.gaji_bulanan
		WHEN u.gaji_baru_mulai <= ` + a + ` THEN u.gaji_baru
		ELSE ROUND((u.gaji_bulanan * DATEDIFF(u.gaji_baru_mulai, ` + a + `)
		          + u.gaji_baru * DATEDIFF(` + b + `, u.gaji_baru_mulai)) / DATEDIFF(` + b + `, ` + a + `)) END)`
}

// potongGajiSQL: potongan bulan itu = jumlah hari tidak hadir yang dicentang Potong Gaji × (gaji bulanan ÷ 30).
func potongGajiSQL(awal time.Time) string {
	a, b := "'"+awal.Format("2006-01-02")+"'", "'"+awal.AddDate(0, 1, 0).Format("2006-01-02")+"'"
	return `(SELECT COUNT(*) FROM kehadiran k WHERE k.karyawan_id = u.id AND k.potong_gaji = 1
		AND k.tanggal >= ` + a + ` AND k.tanggal < ` + b + `) * ROUND(` + gajiBulanSQL(awal) + ` / 30)`
}

// sisaGajiSQL: gaji bulan berjalan dikurangi bon & gaji yang sudah diambil dan potongan tidak hadir.
// Uang harian tidak memotong gaji.
func sisaGajiSQL(awal time.Time) string {
	a, b := "'"+awal.Format("2006-01-02")+"'", "'"+awal.AddDate(0, 1, 0).Format("2006-01-02")+"'"
	return gajiBulanSQL(awal) + ` - COALESCE((SELECT SUM(p.jumlah) FROM pengeluaran_karyawan p
		WHERE p.karyawan_id = u.id AND p.jenis IN ('bon', 'gaji') AND p.created_at >= ` + a + ` AND p.created_at < ` + b + `), 0)
		- ` + potongGajiSQL(awal)
}

// daftarKaryawan: pilihan karyawan untuk popup Uang Harian / Bon / Ambil Gaji, beserta absen hari ini.
func (h *Handler) daftarKaryawan(c *gin.Context) {
	now := time.Now()
	rows, err := h.db.QueryContext(c, `
		SELECT u.id, u.nama, u.role, u.pekerjaan, `+gajiBulanSQL(awalBulan(now))+`, u.uang_harian,
		       `+sisaGajiSQL(awalBulan(now))+`, k.hadir, k.ijin
		FROM users u
		LEFT JOIN kehadiran k ON k.karyawan_id = u.id AND k.tanggal = ?
		WHERE u.store_id = ? AND u.deleted_at IS NULL AND u.is_active = 1
		ORDER BY u.nama`, now.Format("2006-01-02"), api.StoreID(c))
	if err != nil {
		api.Error(c, err)
		return
	}
	defer rows.Close()
	out := []gin.H{}
	for rows.Next() {
		var id, nama, role string
		var pekerjaan sql.NullString
		var gaji, harian, sisa int64
		var hadir sql.NullBool
		var ijin sql.NullString
		if err := rows.Scan(&id, &nama, &role, &pekerjaan, &gaji, &harian, &sisa, &hadir, &ijin); err != nil {
			api.Error(c, err)
			return
		}
		var absen any
		if hadir.Valid {
			absen = gin.H{"hadir": hadir.Bool, "ijin": ns(ijin)}
		}
		out = append(out, gin.H{"id": id, "nama": nama, "pekerjaan": pekerjaanLabel(pekerjaan, role), "gaji_bulanan": gaji,
			"uang_harian": harian, "sisa_gaji": sisa, "absen_hari_ini": absen})
	}
	api.OK(c, out)
}

func metodeKas(m string) error {
	if m != "cash" && m != "transfer" {
		return api.BadRequest("Pilih metode Cash atau Transfer")
	}
	return nil
}

// tambahPengeluaranKaryawan: popup Tambah Bon Karyawan / Ambil Gaji Bulanan Karyawan.
func (h *Handler) tambahPengeluaranKaryawan(c *gin.Context) {
	var b struct {
		KaryawanID string `json:"karyawan_id"`
		Jenis      string `json:"jenis"`
		Jumlah     int64  `json:"jumlah"`
		Metode     string `json:"metode"`
	}
	if !api.Bind(c, &b) {
		return
	}
	if b.Jenis != "bon" && b.Jenis != "gaji" {
		api.Error(c, api.BadRequest("Jenis pengeluaran tidak valid"))
		return
	}
	if b.Jumlah < 1 {
		api.Error(c, api.BadRequest("Isi jumlah"))
		return
	}
	if err := metodeKas(b.Metode); err != nil {
		api.Error(c, err)
		return
	}
	id, err := h.catatPengeluaranKaryawan(c, b.KaryawanID, b.Jenis, b.Jumlah, b.Metode)
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{"id": id})
}

// catatPengeluaranKaryawan: bon / ambil gaji (dari Pembukuan atau tombol Bayar Gaji di Daftar Karyawan).
func (h *Handler) catatPengeluaranKaryawan(c *gin.Context, karyawanID, jenis string, jumlah int64, metode string) (string, error) {
	storeID := api.StoreID(c)
	id := uuid.NewString()
	b := struct {
		KaryawanID, Jenis, Metode string
		Jumlah                    int64
	}{karyawanID, jenis, metode, jumlah}
	err := h.tx(c, func(tx *sql.Tx) error {
		var nama string
		var gaji, sisa int64
		// Kunci baris karyawan supaya dua kasir tidak sama-sama lolos cek sisa gaji.
		awal := awalBulan(time.Now())
		err := tx.QueryRowContext(c, `SELECT u.nama, `+gajiBulanSQL(awal)+`, `+sisaGajiSQL(awal)+` FROM users u
			WHERE u.id = ? AND u.store_id = ? AND u.deleted_at IS NULL FOR UPDATE`,
			b.KaryawanID, storeID).Scan(&nama, &gaji, &sisa)
		if err == sql.ErrNoRows {
			return api.NotFound("Karyawan tidak ditemukan")
		}
		if err != nil {
			return err
		}
		if b.Jenis == "gaji" && gaji <= 0 {
			return api.BadRequest("Gaji bulanan " + nama + " belum diatur di Daftar Karyawan")
		}
		if gaji > 0 && b.Jumlah > sisa {
			return api.BadRequest(fmt.Sprintf("Melebihi sisa gaji %s bulan ini (Rp %d)", nama, max(sisa, 0)))
		}
		_, err = tx.ExecContext(c, `INSERT INTO pengeluaran_karyawan (id, store_id, karyawan_id, jenis, jumlah, metode, user_id)
			VALUES (?, ?, ?, ?, ?, ?, ?)`, id, storeID, b.KaryawanID, b.Jenis, b.Jumlah, b.Metode, api.UserID(c))
		return err
	})
	return id, err
}

// uangHarian: popup Uang Gaji Harian Karyawan. Mencatat daftar hadir hari ini dan membayar uang harian
// karyawan yang hadir. Karyawan yang sudah diabsen hari ini ditolak supaya tidak dibayar dua kali.
func (h *Handler) uangHarian(c *gin.Context) {
	var b struct {
		Metode string `json:"metode"`
		Hadir  []struct {
			KaryawanID string `json:"karyawan_id"`
			Jumlah     int64  `json:"jumlah"`
		} `json:"hadir"`
		TidakHadir []struct {
			KaryawanID string `json:"karyawan_id"`
			Ijin       string `json:"ijin"`
		} `json:"tidak_hadir"`
	}
	if !api.Bind(c, &b) {
		return
	}
	if err := metodeKas(b.Metode); err != nil {
		api.Error(c, err)
		return
	}
	if len(b.Hadir)+len(b.TidakHadir) == 0 {
		api.Error(c, api.BadRequest("Pilih karyawan yang hadir"))
		return
	}
	storeID, userID := api.StoreID(c), api.UserID(c)
	hari := time.Now().Format("2006-01-02")
	var total int64
	err := h.tx(c, func(tx *sql.Tx) error {
		absen := func(karyawanID string, hadir bool, ijin any) error {
			var nama string
			var sudah bool
			err := tx.QueryRowContext(c, `SELECT u.nama, EXISTS (SELECT 1 FROM kehadiran k WHERE k.karyawan_id = u.id AND k.tanggal = ?)
				FROM users u WHERE u.id = ? AND u.store_id = ? AND u.deleted_at IS NULL FOR UPDATE`,
				hari, karyawanID, storeID).Scan(&nama, &sudah)
			if err == sql.ErrNoRows {
				return api.NotFound("Karyawan tidak ditemukan")
			}
			if err != nil {
				return err
			}
			if sudah {
				return api.Conflict(nama + " sudah diabsen hari ini")
			}
			_, err = tx.ExecContext(c, `INSERT INTO kehadiran (id, store_id, karyawan_id, tanggal, hadir, ijin, user_id)
				VALUES (?, ?, ?, ?, ?, ?, ?)`, uuid.NewString(), storeID, karyawanID, hari, hadir, ijin, userID)
			return err
		}
		for _, k := range b.Hadir {
			if k.Jumlah < 0 {
				return api.BadRequest("Uang harian tidak boleh minus")
			}
			if err := absen(k.KaryawanID, true, nil); err != nil {
				return err
			}
			if k.Jumlah == 0 {
				continue
			}
			if _, err := tx.ExecContext(c, `INSERT INTO pengeluaran_karyawan (id, store_id, karyawan_id, jenis, jumlah, metode, user_id)
				VALUES (?, ?, ?, 'harian', ?, ?, ?)`, uuid.NewString(), storeID, k.KaryawanID, k.Jumlah, b.Metode, userID); err != nil {
				return err
			}
			total += k.Jumlah
		}
		for _, k := range b.TidakHadir {
			ijin := strings.TrimSpace(k.Ijin)
			if ijin == "" {
				ijin = "Tidak hadir"
			}
			if err := absen(k.KaryawanID, false, ijin); err != nil {
				return err
			}
		}
		return nil
	})
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{"total": total})
}

// hapusPengeluaranKaryawan: menghapus uang harian juga menghapus absen hari itu supaya bisa diabsen ulang.
func (h *Handler) hapusPengeluaranKaryawan(c *gin.Context) {
	err := h.tx(c, func(tx *sql.Tx) error {
		var karyawanID, jenis string
		var waktu time.Time
		err := tx.QueryRowContext(c, `SELECT karyawan_id, jenis, created_at FROM pengeluaran_karyawan
			WHERE id = ? AND store_id = ? FOR UPDATE`, c.Param("id"), api.StoreID(c)).Scan(&karyawanID, &jenis, &waktu)
		if err == sql.ErrNoRows {
			return api.NotFound("Pengeluaran karyawan tidak ditemukan")
		}
		if err != nil {
			return err
		}
		if _, err := tx.ExecContext(c, `DELETE FROM pengeluaran_karyawan WHERE id = ?`, c.Param("id")); err != nil {
			return err
		}
		if jenis == "harian" {
			_, err = tx.ExecContext(c, `DELETE FROM kehadiran WHERE karyawan_id = ? AND tanggal = ?`,
				karyawanID, waktu.Format("2006-01-02"))
		}
		return err
	})
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, nil)
}

func (h *Handler) tx(ctx context.Context, fn func(*sql.Tx) error) error {
	tx, err := h.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if err := fn(tx); err != nil {
		return err
	}
	return tx.Commit()
}

// ---- Penarikan saldo: Pembukuan mengirim, Laporan mengonfirmasi penerimaan ----

// ke_store_id NULL = ke pemilik (dikonfirmasi toko pengirim); terisi = ke toko pusat (dikonfirmasi toko pusat,
// lalu jumlahnya masuk kas toko pusat).
const penarikanSQL = `
	SELECT p.id, p.jumlah, p.metode, p.rekening, p.atas_nama, p.status, u.nama, p.created_at, t.nama, p.diterima_at,
	       p.ke_store_id, ke.nama, asal.nama
	FROM penarikan_saldo p
	JOIN users u ON u.id = p.user_id
	JOIN stores asal ON asal.id = p.store_id
	LEFT JOIN stores ke ON ke.id = p.ke_store_id
	LEFT JOIN users t ON t.id = p.diterima_oleh
	WHERE `

// Penarikan yang dikirim toko ini (parameter: store).
const penarikanKeluar = `p.store_id = ? `

func (h *Handler) scanPenarikan(ctx context.Context, where string, args ...any) ([]gin.H, error) {
	rows, err := h.db.QueryContext(ctx, penarikanSQL+where, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []gin.H{}
	for rows.Next() {
		var id, metode, atasNama, status, kasir string
		var jumlah int64
		var rekening, penerima, keID, keNama sql.NullString
		var asalNama string
		var waktu time.Time
		var diterima sql.NullTime
		if err := rows.Scan(&id, &jumlah, &metode, &rekening, &atasNama, &status, &kasir, &waktu, &penerima, &diterima,
			&keID, &keNama, &asalNama); err != nil {
			return nil, err
		}
		tujuan := "pemilik"
		if keID.Valid {
			tujuan = "toko"
		}
		var diterimaAt any
		if diterima.Valid {
			diterimaAt = diterima.Time.Format(time.RFC3339)
		}
		out = append(out, gin.H{"id": id, "jumlah": jumlah, "metode": metode, "rekening": ns(rekening), "atas_nama": atasNama,
			"status": status, "kasir": kasir, "waktu": waktu.Format(time.RFC3339), "penerima": ns(penerima),
			"diterima_at": diterimaAt, "tujuan": tujuan, "ke_store_id": ns(keID), "ke_toko": ns(keNama),
			"asal_toko": asalNama})
	}
	return out, rows.Err()
}

// penarikanMenunggu: yang harus dikonfirmasi toko ini — kiriman ke pemilik dari toko ini sendiri, atau kiriman
// saldo dari toko lain ke toko ini.
func (h *Handler) penarikanMenunggu(ctx context.Context, storeID string) ([]gin.H, error) {
	return h.scanPenarikan(ctx, `p.status = 'menunggu' AND ((p.store_id = ? AND p.ke_store_id IS NULL) OR p.ke_store_id = ?)
		ORDER BY p.created_at`, storeID, storeID)
}

func (h *Handler) riwayatPenarikan(c *gin.Context) {
	list, err := h.scanPenarikan(c, penarikanKeluar+`ORDER BY p.created_at DESC LIMIT 200`, api.StoreID(c))
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, list)
}

// kirimSaldo: "Kirim Saldo ke Toko Pusat / Pemilik". Tidak boleh melebihi saldo kanal yang dipakai.
func (h *Handler) kirimSaldo(c *gin.Context) {
	var b struct {
		Jumlah   int64  `json:"jumlah"`
		Metode   string `json:"metode"`
		Rekening string `json:"rekening"`
		AtasNama string `json:"atas_nama"`
		Tujuan   string `json:"tujuan"` // "pemilik" (bawaan) atau "pusat"
	}
	if !api.Bind(c, &b) {
		return
	}
	// Ke toko pusat: hanya dari toko cabang, tujuan = pusat regionalnya; nama penerima bawaan = nama toko pusat.
	var keToko any
	if b.Tujuan == "pusat" {
		if api.TipeToko(c) != "cabang" {
			api.Error(c, api.BadRequest("Kirim saldo ke toko pusat hanya dari toko cabang"))
			return
		}
		var pusatID, pusatNama string
		err := h.db.QueryRowContext(c, `SELECT id, nama FROM stores WHERE tipe = 'pusat' AND id IN (`+api.TokoKelompokSQL+`)
			ORDER BY created_at LIMIT 1`, api.KatalogID(c)).Scan(&pusatID, &pusatNama)
		if errors.Is(err, sql.ErrNoRows) {
			api.Error(c, api.BadRequest("Toko pusat regional ini tidak ditemukan"))
			return
		} else if err != nil {
			api.Error(c, err)
			return
		}
		keToko = pusatID
		if strings.TrimSpace(b.AtasNama) == "" {
			b.AtasNama = pusatNama
		}
	} else if b.Tujuan != "" && b.Tujuan != "pemilik" {
		api.Error(c, api.BadRequest("Tujuan harus pemilik atau pusat"))
		return
	}
	if err := metodeKas(b.Metode); err != nil {
		api.Error(c, err)
		return
	}
	atasNama, rekening := strings.TrimSpace(b.AtasNama), strings.TrimSpace(b.Rekening)
	switch {
	case b.Jumlah < 1:
		api.Error(c, api.BadRequest("Isi jumlah saldo yang dikirim"))
		return
	case atasNama == "":
		api.Error(c, api.BadRequest("Isi nama penerima"))
		return
	case b.Metode == "transfer" && rekening == "":
		api.Error(c, api.BadRequest("Isi bank dan nomor rekening tujuan"))
		return
	}
	if b.Metode == "cash" {
		rekening = ""
	}
	storeID := api.StoreID(c)
	id := uuid.NewString()
	err := h.tx(c, func(tx *sql.Tx) error {
		// Kunci baris toko: dua kiriman bersamaan tidak boleh sama-sama lolos cek saldo.
		var kunci string
		if err := tx.QueryRowContext(c, `SELECT id FROM stores WHERE id = ? FOR UPDATE`, storeID).Scan(&kunci); err != nil {
			return err
		}
		saldo, err := h.saldoKas(c, storeID)
		if err != nil {
			return err
		}
		ada, label := saldo.Cash, "cash"
		if b.Metode == "transfer" {
			ada, label = saldo.Transfer, "rekening"
		}
		if b.Jumlah > ada {
			return api.BadRequest(fmt.Sprintf("Saldo %s tidak cukup (tersedia Rp %d)", label, max(ada, 0)))
		}
		var rek any
		if rekening != "" {
			rek = rekening
		}
		_, err = tx.ExecContext(c, `INSERT INTO penarikan_saldo (id, store_id, jumlah, metode, rekening, atas_nama, ke_store_id, user_id)
			VALUES (?, ?, ?, ?, ?, ?, ?, ?)`, id, storeID, b.Jumlah, b.Metode, rek, atasNama, keToko, api.UserID(c))
		return err
	})
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{"id": id})
}

func (h *Handler) terimaPenarikan(c *gin.Context) {
	res, err := h.db.ExecContext(c, `UPDATE penarikan_saldo SET status = 'diterima', diterima_oleh = ?, diterima_at = NOW()
		WHERE id = ? AND status = 'menunggu' AND ((store_id = ? AND ke_store_id IS NULL) OR ke_store_id = ?)`,
		api.UserID(c), c.Param("id"), api.StoreID(c), api.StoreID(c))
	if err != nil {
		api.Error(c, err)
		return
	}
	if n, _ := res.RowsAffected(); n == 0 {
		api.Error(c, api.NotFound("Penarikan tidak ditemukan atau sudah dikonfirmasi"))
		return
	}
	api.OK(c, nil)
}

// hapusPenarikan: membatalkan catatan penarikan; saldo kas kembali seperti sebelum dikirim.
// Kiriman ke toko pusat yang sudah diterima tidak bisa dihapus (sudah masuk kas toko pusat).
func (h *Handler) hapusPenarikan(c *gin.Context) {
	var keToko sql.NullString
	var status string
	err := h.db.QueryRowContext(c, `SELECT ke_store_id, status FROM penarikan_saldo WHERE id = ? AND store_id = ?`,
		c.Param("id"), api.StoreID(c)).Scan(&keToko, &status)
	if err == nil && keToko.Valid && status == "diterima" {
		api.Error(c, api.BadRequest("Kiriman saldo ini sudah diterima toko pusat, tidak bisa dihapus"))
		return
	}
	res, err := h.db.ExecContext(c, `DELETE FROM penarikan_saldo WHERE id = ? AND store_id = ?`, c.Param("id"), api.StoreID(c))
	if err != nil {
		api.Error(c, err)
		return
	}
	if n, _ := res.RowsAffected(); n == 0 {
		api.Error(c, api.NotFound("Penarikan tidak ditemukan"))
		return
	}
	api.OK(c, nil)
}
