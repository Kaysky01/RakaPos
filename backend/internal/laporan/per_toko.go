package laporan

import (
	"time"

	"github.com/gin-gonic/gin"

	"github.com/rakapos/backend/internal/api"
	"github.com/rakapos/backend/internal/auth"
)

// barisToko: ringkasan satu toko untuk laporan perbandingan / gabungan.
type barisToko struct {
	ID           string `json:"id"`
	Nama         string `json:"nama"`
	Tipe         string `json:"tipe"`
	Kelompok     string `json:"kelompok"`
	Pendapatan   int64  `json:"pendapatan"`
	LabaKotor    int64  `json:"laba_kotor"`
	Pengeluaran  int64  `json:"pengeluaran"`
	LabaBersih   int64  `json:"laba_bersih"`
	PemasukanKas int64  `json:"pemasukan_kas"`
	JumlahNota   int    `json:"jumlah_nota"`
	JumlahItem   int64  `json:"jumlah_item"`
	PiutangBon   int64  `json:"piutang_bon"`  // penjualan bon (belum dibayar) dalam periode
	SaldoKas     int64  `json:"saldo_kas"`    // uang toko sekarang (cash + rekening)
	NilaiStok    int64  `json:"nilai_stok"`   // stok tersisa × modal, sekarang
	StokPcs      int64  `json:"stok_pcs"`     // jumlah barang tersisa, sekarang
	HutangSales  int64  `json:"hutang_sales"` // sisa nota sales belum lunas, sekarang
	KirimMasuk   int    `json:"kirim_masuk"`  // kiriman antar toko yang belum diterima toko ini
	KelompokID   string `json:"kelompok_id"`
}

func (b *barisToko) tambah(x barisToko) {
	b.Pendapatan += x.Pendapatan
	b.LabaKotor += x.LabaKotor
	b.Pengeluaran += x.Pengeluaran
	b.LabaBersih += x.LabaBersih
	b.PemasukanKas += x.PemasukanKas
	b.JumlahNota += x.JumlahNota
	b.JumlahItem += x.JumlahItem
	b.PiutangBon += x.PiutangBon
	b.SaldoKas += x.SaldoKas
	b.NilaiStok += x.NilaiStok
	b.StokPcs += x.StokPcs
	b.HutangSales += x.HutangSales
	b.KirimMasuk += x.KirimMasuk
}

// perToko: perbandingan antar toko + total gabungan untuk rentang tanggal.
// lingkup=regional (default): toko satu regional dengan toko aktif; lingkup=semua: seluruh toko (pemilik).
// Selain pemilik hanya toko yang ia punya panel Laporan-nya yang ikut dihitung.
// Angka tiap toko memakai perhitungan yang sama dengan Menu Laporan satu toko (rincian & saldoKas).
func (h *Handler) perToko(c *gin.Context) {
	dari, sampai, err := periode(c)
	if err != nil {
		api.Error(c, err)
		return
	}
	lingkup := c.DefaultQuery("lingkup", "regional")
	if lingkup == "semua" && !api.Pemilik(c) {
		lingkup = "regional"
	}
	query := `SELECT s.id, s.nama, s.tipe, COALESCE(k.nama, ''), COALESCE(k.id, '') FROM stores s
		LEFT JOIN kelompok_toko k ON k.id = s.kelompok_id WHERE s.aktif = 1`
	var args []any
	if lingkup != "semua" {
		query += ` AND s.id IN (` + api.TokoKelompokSQL + `)`
		args = append(args, api.KatalogID(c))
	}
	if !api.Pemilik(c) {
		query += ` AND EXISTS (SELECT 1 FROM akses_panel ap WHERE ap.store_id = s.id AND ap.user_id = ? AND ap.panel = ?)`
		args = append(args, api.UserID(c), auth.PanelLaporan)
	}
	query += ` ORDER BY COALESCE(k.nama, s.nama), s.tipe = 'cabang', s.nama`

	daftar, total, err := h.hitungToko(c, query, args, dari, sampai)
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{"lingkup": lingkup, "toko": daftar, "total": total})
}

// hitungToko menjalankan query daftar toko (kolom: id, nama, tipe, nama regional, id regional) lalu menghitung
// ringkasan tiap toko dengan perhitungan yang sama seperti Menu Laporan satu toko.
func (h *Handler) hitungToko(c *gin.Context, query string, args []any, dari, sampai time.Time) ([]barisToko, barisToko, error) {
	var total barisToko
	rows, err := h.db.QueryContext(c, query, args...)
	if err != nil {
		return nil, total, err
	}
	daftar := []barisToko{}
	for rows.Next() {
		var b barisToko
		if err := rows.Scan(&b.ID, &b.Nama, &b.Tipe, &b.Kelompok, &b.KelompokID); err != nil {
			rows.Close()
			return nil, total, err
		}
		daftar = append(daftar, b)
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return nil, total, err
	}

	for i := range daftar {
		b := &daftar[i]
		r, err := h.rincian(c, b.ID, dari, sampai)
		if err != nil {
			return nil, total, err
		}
		saldo, err := h.saldoKas(c, b.ID)
		if err != nil {
			return nil, total, err
		}
		if err := h.db.QueryRowContext(c, `
			SELECT COALESCE(SUM(sisa * harga_modal), 0), COALESCE(SUM(sisa), 0) FROM stok_masuk WHERE store_id = ? AND sisa > 0`,
			b.ID).Scan(&b.NilaiStok, &b.StokPcs); err != nil {
			return nil, total, err
		}
		if err := h.db.QueryRowContext(c, `
			SELECT COALESCE((SELECT SUM(sisa) FROM nota_sales WHERE store_id = ? AND lunas_at IS NULL), 0),
			       (SELECT COUNT(*) FROM kirim_toko WHERE ke_store_id = ? AND status = 'dikirim')`,
			b.ID, b.ID).Scan(&b.HutangSales, &b.KirimMasuk); err != nil {
			return nil, total, err
		}
		b.Pendapatan = r.Pendapatan.Total
		b.LabaKotor = r.LabaKotor
		b.Pengeluaran = r.Pengeluaran.Total
		b.LabaBersih = r.LabaBersih
		b.PemasukanKas = r.PemasukanKas.Total
		b.JumlahNota = r.JumlahNota
		b.JumlahItem = r.JumlahItem
		b.PiutangBon = r.Pendapatan.Bon
		b.SaldoKas = saldo.Total
		total.tambah(*b)
	}
	return daftar, total, nil
}

// semuaToko: halaman Semua Toko (pemilik): ringkasan seluruh toko aktif, bisa disaring satu regional
// (?regional=<id kelompok>), plus daftar regional untuk pilihan filter.
func (h *Handler) semuaToko(c *gin.Context) {
	dari, sampai, err := periode(c)
	if err != nil {
		api.Error(c, err)
		return
	}
	query := `SELECT s.id, s.nama, s.tipe, COALESCE(k.nama, ''), COALESCE(k.id, '') FROM stores s
		LEFT JOIN kelompok_toko k ON k.id = s.kelompok_id WHERE s.aktif = 1`
	var args []any
	if r := c.Query("regional"); r != "" {
		query += ` AND s.kelompok_id = ?`
		args = append(args, r)
	}
	query += ` ORDER BY COALESCE(k.nama, s.nama), s.tipe = 'cabang', s.nama`
	daftar, total, err := h.hitungToko(c, query, args, dari, sampai)
	if err != nil {
		api.Error(c, err)
		return
	}

	rows, err := h.db.QueryContext(c, `
		SELECT k.id, k.nama,
		       COALESCE((SELECT p.id FROM stores p WHERE p.kelompok_id = k.id AND p.tipe = 'pusat' AND p.aktif = 1
		                 ORDER BY p.created_at LIMIT 1), '')
		FROM kelompok_toko k WHERE EXISTS (SELECT 1 FROM stores s WHERE s.kelompok_id = k.id AND s.aktif = 1)
		ORDER BY k.nama`)
	if err != nil {
		api.Error(c, err)
		return
	}
	defer rows.Close()
	regional := []gin.H{}
	for rows.Next() {
		var id, nama, pusat string
		if err := rows.Scan(&id, &nama, &pusat); err != nil {
			api.Error(c, err)
			return
		}
		regional = append(regional, gin.H{"id": id, "nama": nama, "pusat_id": pusat})
	}
	if err := rows.Err(); err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{"toko": daftar, "total": total, "regional": regional})
}
