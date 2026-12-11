// Package laporan: menu Laporan (rentang tanggal, ada keuntungan) dan Pembukuan (harian, tanpa keuntungan),
// plus pengeluaran karyawan dan penarikan saldo ke pusat/pemilik (PDF "LAPORAN terbaru raka").
//
// Aturan uang yang dipakai di semua perhitungan:
//   - Penjualan cash/transfer masuk kanalnya; nota bon: uang muka masuk cash, sisanya kanal bon.
//   - Retur customer mengurangi kanal metodenya (bon = memotong hutang customer).
//   - Saldo kas = semua uang masuk - semua uang keluar sejak awal, per kanal cash dan rekening (transfer).
package laporan

import (
	"context"
	"database/sql"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/rakapos/backend/internal/api"
)

type Handler struct {
	db *sql.DB
}

func NewHandler(db *sql.DB) *Handler { return &Handler{db: db} }

func (h *Handler) Register(r gin.IRouter) {
	r.GET("/laporan", h.laporan)
	r.GET("/laporan/kinerja", h.kinerja)
	r.GET("/laporan/keseluruhan", h.keseluruhan)
	r.GET("/laporan/per-toko", h.perToko)
	r.GET("/semua-toko/ringkasan", h.semuaToko)

	r.GET("/pembukuan", h.pembukuan)
	r.DELETE("/pengeluaran/:id", h.hapusPengeluaran)

	r.GET("/pengeluaran-karyawan/karyawan", h.daftarKaryawan)
	r.POST("/pengeluaran-karyawan", h.tambahPengeluaranKaryawan)
	r.POST("/pengeluaran-karyawan/harian", h.uangHarian)
	r.DELETE("/pengeluaran-karyawan/:id", h.hapusPengeluaranKaryawan)
	r.POST("/karyawan", h.tambahKaryawan)
	r.GET("/karyawan/:id", h.detailKaryawan)
	r.PUT("/karyawan/:id", h.ubahKaryawan)
	r.DELETE("/karyawan/:id", h.hapusKaryawan)
	r.POST("/karyawan/:id/bayar-gaji", h.bayarGaji)
	r.PUT("/kehadiran/:id/potong", h.potongGaji)
	r.GET("/penjualan-bersihkan", h.previewBersihkan)
	r.POST("/penjualan-bersihkan", h.bersihkanPenjualan)

	r.GET("/penarikan-saldo", h.riwayatPenarikan)
	r.POST("/penarikan-saldo", h.kirimSaldo)
	r.POST("/penarikan-saldo/:id/terima", h.terimaPenarikan)
	r.DELETE("/penarikan-saldo/:id", h.hapusPenarikan)

	r.GET("/retur-customer", h.cariReturCustomer)
	r.POST("/retur-customer", h.returCustomer)
	r.POST("/retur-customer/minta", h.mintaRetur)
	r.GET("/retur-customer/minta/:id", h.statusMintaRetur)
	r.GET("/kasir/retur", h.listReturKasir)
	r.POST("/kasir/retur/:id/setujui", h.setujuiRetur)
	r.POST("/kasir/retur/:id/tolak", h.tolakRetur)
	r.GET("/hutang-customer", h.listHutang)
	r.GET("/hutang-customer/:id", h.detailHutang)
	r.POST("/hutang-customer/:id/bayar", h.bayarHutang)
	r.GET("/kasir/cetak-bon", h.cetakBon)
	r.GET("/kasir/notifikasi", h.notifKasir)
}

// Kanal: nominal per cara bayar. Total dihitung ulang setiap kali dibuat lewat kanal().
type Kanal struct {
	Cash     int64 `json:"cash"`
	Transfer int64 `json:"transfer"`
	Bon      int64 `json:"bon"`
	Total    int64 `json:"total"`
}

func kanal(cash, transfer, bon int64) Kanal {
	return Kanal{cash, transfer, bon, cash + transfer + bon}
}

func (a Kanal) kurang(b Kanal) Kanal { return kanal(a.Cash-b.Cash, a.Transfer-b.Transfer, a.Bon-b.Bon) }
func (a Kanal) tambah(b Kanal) Kanal { return kanal(a.Cash+b.Cash, a.Transfer+b.Transfer, a.Bon+b.Bon) }

// periode membaca ?dari=&sampai= (YYYY-MM-DD, inklusif). Kembalian sampai sudah +1 hari (batas eksklusif).
func periode(c *gin.Context) (dari, sampai time.Time, err error) {
	hari := time.Now().Format("2006-01-02")
	dari, err = time.ParseInLocation("2006-01-02", c.DefaultQuery("dari", hari), time.Local)
	if err != nil {
		return dari, sampai, api.BadRequest("Format tanggal harus YYYY-MM-DD")
	}
	s, err := time.ParseInLocation("2006-01-02", c.DefaultQuery("sampai", hari), time.Local)
	if err != nil {
		return dari, sampai, api.BadRequest("Format tanggal harus YYYY-MM-DD")
	}
	if s.Before(dari) {
		return dari, sampai, api.BadRequest("Tanggal akhir sebelum tanggal awal")
	}
	return dari, s.AddDate(0, 0, 1), nil
}

// sumPerMetode menjumlah query "SELECT metode, SUM(..)" ke dalam Kanal.
func (h *Handler) sumPerMetode(ctx context.Context, query string, args ...any) (Kanal, error) {
	rows, err := h.db.QueryContext(ctx, query, args...)
	if err != nil {
		return Kanal{}, err
	}
	defer rows.Close()
	var cash, tf, bon int64
	for rows.Next() {
		var metode string
		var n int64
		if err := rows.Scan(&metode, &n); err != nil {
			return Kanal{}, err
		}
		switch metode {
		case "cash":
			cash += n
		case "transfer":
			tf += n
		case "bon":
			bon += n
		}
	}
	return kanal(cash, tf, bon), rows.Err()
}

// Rincian: isi popup "Tampilkan Secara Detail" (Laporan Pembukuan per Cash / TF / Bon).
type Rincian struct {
	Penjualan  Kanal `json:"penjualan"`
	Retur      Kanal `json:"retur"`
	Pendapatan Kanal `json:"pendapatan"`
	Modal      int64 `json:"modal"`
	ModalRetur int64 `json:"modal_retur"`
	// Bagian dari Retur/ModalRetur yang penjualannya di hari lain (bukan hari yang sama dengan returnya):
	// di popup ditampilkan sebagai baris "Laba Barang Retur" = −(nilai − modal).
	ReturBedaHari       Kanal `json:"retur_beda_hari"`
	ModalReturBedaHari  int64 `json:"modal_retur_beda_hari"`
	LabaKotor           int64 `json:"laba_kotor"`
	PengeluaranHarian   Kanal `json:"pengeluaran_harian"`
	PengeluaranKaryawan Kanal `json:"pengeluaran_karyawan"`
	Pengeluaran         Kanal `json:"pengeluaran"`
	LabaBersih          int64 `json:"laba_bersih"`
	BayarBon            Kanal `json:"bayar_bon"`
	PemasukanKas        Kanal `json:"pemasukan_kas"`

	JumlahNota    int   `json:"jumlah_nota"`
	JumlahNotaBon int   `json:"jumlah_nota_bon"`
	JenisBarang   int   `json:"jenis_barang"`
	JumlahItem    int64 `json:"jumlah_item"`
}

// filterNota: nota sah (sudah dibayar/bon, tidak dihapus) dalam rentang waktu. Parameter: store, dari, sampai.
const filterNota = `pj.store_id = ? AND pj.deleted_at IS NULL AND pj.status IN ('lunas', 'bon')
	AND pj.created_at >= ? AND pj.created_at < ?`

func (h *Handler) rincian(ctx context.Context, storeID string, dari, sampai time.Time) (Rincian, error) {
	var r Rincian
	var cash, tf, bon int64
	if err := h.db.QueryRowContext(ctx, `
		SELECT COALESCE(SUM(CASE pj.metode WHEN 'cash' THEN pj.total WHEN 'bon' THEN LEAST(pj.bayar, pj.total) ELSE 0 END), 0),
		       COALESCE(SUM(IF(pj.metode = 'transfer', pj.total, 0)), 0),
		       COALESCE(SUM(IF(pj.metode = 'bon', pj.total - LEAST(pj.bayar, pj.total), 0)), 0),
		       COUNT(*), COALESCE(SUM(pj.metode = 'bon'), 0)
		FROM penjualan pj WHERE `+filterNota, storeID, dari, sampai).
		Scan(&cash, &tf, &bon, &r.JumlahNota, &r.JumlahNotaBon); err != nil {
		return r, err
	}
	r.Penjualan = kanal(cash, tf, bon)

	if err := h.db.QueryRowContext(ctx, `
		SELECT COALESCE(SUM(pi.modal_total), 0), COALESCE(SUM(pi.qty), 0),
		       COUNT(DISTINCT COALESCE(pi.produk_merk_id, CONCAT(pi.nama_produk, '|', pi.mobil, '|', pi.merk)))
		FROM penjualan_item pi JOIN penjualan pj ON pj.id = pi.penjualan_id
		WHERE pi.deleted_at IS NULL AND `+filterNota, storeID, dari, sampai).
		Scan(&r.Modal, &r.JumlahItem, &r.JenisBarang); err != nil {
		return r, err
	}

	var err error
	if r.Retur, err = h.sumPerMetode(ctx, `SELECT metode, SUM(total) FROM retur_customer
		WHERE store_id = ? AND created_at >= ? AND created_at < ? GROUP BY metode`, storeID, dari, sampai); err != nil {
		return r, err
	}
	if err := h.db.QueryRowContext(ctx, `SELECT COALESCE(SUM(modal_total), 0) FROM retur_customer
		WHERE store_id = ? AND created_at >= ? AND created_at < ?`, storeID, dari, sampai).Scan(&r.ModalRetur); err != nil {
		return r, err
	}
	const bedaHari = `FROM retur_customer rc JOIN penjualan pj ON pj.id = rc.penjualan_id
		WHERE rc.store_id = ? AND rc.created_at >= ? AND rc.created_at < ? AND DATE(pj.created_at) <> DATE(rc.created_at)`
	if r.ReturBedaHari, err = h.sumPerMetode(ctx, `SELECT rc.metode, SUM(rc.total) `+bedaHari+` GROUP BY rc.metode`,
		storeID, dari, sampai); err != nil {
		return r, err
	}
	if err := h.db.QueryRowContext(ctx, `SELECT COALESCE(SUM(rc.modal_total), 0) `+bedaHari, storeID, dari, sampai).
		Scan(&r.ModalReturBedaHari); err != nil {
		return r, err
	}
	if r.PengeluaranHarian, err = h.sumPerMetode(ctx, `SELECT metode, SUM(jumlah) FROM pengeluaran
		WHERE store_id = ? AND created_at >= ? AND created_at < ? GROUP BY metode`, storeID, dari, sampai); err != nil {
		return r, err
	}
	if r.PengeluaranKaryawan, err = h.sumPerMetode(ctx, `SELECT metode, SUM(jumlah) FROM pengeluaran_karyawan
		WHERE store_id = ? AND created_at >= ? AND created_at < ? GROUP BY metode`, storeID, dari, sampai); err != nil {
		return r, err
	}
	if r.BayarBon, err = h.sumPerMetode(ctx, `SELECT metode, SUM(jumlah) FROM bayar_bon
		WHERE store_id = ? AND created_at >= ? AND created_at < ? GROUP BY metode`, storeID, dari, sampai); err != nil {
		return r, err
	}

	r.Pendapatan = r.Penjualan.kurang(r.Retur)
	// Laba Kotor = Omset (sesudah retur) − Modal Barang, dengan Modal Barang = modal barang terjual − modal barang retur
	// (barang retur selalu masuk stok lagi; modalnya dari batch asal). Retur dicatat di tanggal retur.
	r.LabaKotor = r.Pendapatan.Total - (r.Modal - r.ModalRetur)
	r.Pengeluaran = r.PengeluaranHarian.tambah(r.PengeluaranKaryawan)
	r.LabaBersih = r.LabaKotor - r.Pengeluaran.Total
	// Pemasukan kas hanya uang yang benar-benar masuk: kanal bon tidak dihitung.
	r.PemasukanKas = kanal(
		r.Pendapatan.Cash+r.BayarBon.Cash-r.Pengeluaran.Cash,
		r.Pendapatan.Transfer+r.BayarBon.Transfer-r.Pengeluaran.Transfer, 0)
	return r, nil
}

// saldoKas: uang toko saat ini per kanal (cash = laci, transfer = rekening), dihitung dari seluruh riwayat.
// Masuk: penjualan, uang muka bon, bayar bon, uang retur dari sales.
// Keluar: retur customer, pengeluaran harian & karyawan, bayar nota sales, penarikan saldo.
// Masuk juga: kiriman saldo dari toko cabang yang sudah dikonfirmasi toko ini.
func (h *Handler) saldoKas(ctx context.Context, storeID string) (Kanal, error) {
	k, err := h.sumPerMetode(ctx, `
		SELECT metode, SUM(n) FROM (
			SELECT IF(metode = 'transfer', 'transfer', 'cash') AS metode, IF(metode = 'bon', LEAST(bayar, total), total) AS n
			FROM penjualan WHERE store_id = ? AND deleted_at IS NULL AND status IN ('lunas', 'bon')
			UNION ALL SELECT CAST(metode AS CHAR), jumlah FROM bayar_bon WHERE store_id = ?
			UNION ALL SELECT CAST(metode AS CHAR), total FROM retur_sales WHERE store_id = ? AND metode <> 'bon'
			UNION ALL SELECT CAST(metode AS CHAR), -total FROM retur_customer WHERE store_id = ? AND metode <> 'bon'
			UNION ALL SELECT CAST(metode AS CHAR), -jumlah FROM pengeluaran WHERE store_id = ?
			UNION ALL SELECT CAST(metode AS CHAR), -jumlah FROM pengeluaran_karyawan WHERE store_id = ?
			UNION ALL SELECT CAST(b.metode AS CHAR), -b.jumlah FROM nota_sales_bayar b
			          JOIN nota_sales n ON n.id = b.nota_sales_id WHERE n.store_id = ?
			UNION ALL SELECT CAST(metode AS CHAR), -jumlah FROM penarikan_saldo WHERE store_id = ?
			UNION ALL SELECT CAST(metode AS CHAR), jumlah FROM penarikan_saldo WHERE ke_store_id = ? AND status = 'diterima'
		) x GROUP BY metode`, storeID, storeID, storeID, storeID, storeID, storeID, storeID, storeID, storeID)
	k.Bon, k.Total = 0, k.Cash+k.Transfer
	return k, err
}

func ns(v sql.NullString) any {
	if !v.Valid {
		return nil
	}
	return v.String
}

func tglNull(v sql.NullTime) any {
	if !v.Valid {
		return nil
	}
	return v.Time.Format("2006-01-02")
}

var labelPeran = map[string]string{"admin": "Admin", "kasir": "Kasir", "penjualan": "Penjualan"}

// pekerjaanLabel: pekerjaan yang diisi di Daftar Karyawan, kalau kosong peran akunnya.
func pekerjaanLabel(pekerjaan sql.NullString, role string) string {
	if pekerjaan.Valid && strings.TrimSpace(pekerjaan.String) != "" {
		return pekerjaan.String
	}
	return labelPeran[role]
}

// persen: keuntungan terhadap penjualan, 1 angka desimal.
func persen(untung, jual int64) float64 {
	if jual == 0 {
		return 0
	}
	return float64(untung*1000/jual) / 10
}
