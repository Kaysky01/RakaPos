package laporan

import (
	"context"
	"time"

	"github.com/gin-gonic/gin"
)

// Laporan KAS (PDF LAPORAN hal. 1 bawah): saldo awal → pemasukan → pengeluaran → saldo akhir per Cash / Rekening,
// plus rincian per kategori. Sumbernya sama persis dengan saldoKas (seluruh riwayat), hanya dipotong per tanggal:
// saldo awal = semua gerakan sebelum "dari", saldo akhir = saldo awal + pemasukan − pengeluaran dalam rentang.

// Urutan kategori tampil; tanda menentukan pemasukan (+) atau pengeluaran (−).
var kategoriMasuk = []string{"Pendapatan Toko", "Pembayaran Bon", "Uang Retur dari Sales", kategoriKiriman}

// Kiriman saldo dari toko cabang (masuk saat dikonfirmasi); di tabel ditampilkan per kiriman.
const kategoriKiriman = "Kiriman Saldo Toko"

var kategoriKeluar = []string{"Retur Customer", "Pengeluaran Harian", "Pengeluaran Karyawan", "Pembayaran Nota Sales",
	"Penarikan Saldo"}

const arusKasSQL = `
	SELECT IF(t < ?, '_awal', kategori), metode, SUM(n) FROM (
		SELECT 'Pendapatan Toko' AS kategori, IF(metode = 'transfer' OR (metode = 'bon' AND metode_dp = 'transfer'), 'transfer', 'cash') AS metode,
		       IF(metode = 'bon', LEAST(bayar, total), total) AS n, created_at AS t
		FROM penjualan WHERE store_id = ? AND deleted_at IS NULL AND status IN ('lunas', 'bon')
		UNION ALL SELECT 'Pembayaran Bon', CAST(metode AS CHAR), jumlah, created_at FROM bayar_bon WHERE store_id = ?
		UNION ALL SELECT 'Uang Retur dari Sales', CAST(metode AS CHAR), total, created_at FROM retur_sales
		          WHERE store_id = ? AND metode <> 'bon'
		UNION ALL SELECT 'Retur Customer', CAST(metode AS CHAR), -total, created_at FROM retur_customer
		          WHERE store_id = ? AND metode <> 'bon'
		UNION ALL SELECT 'Pengeluaran Harian', CAST(metode AS CHAR), -jumlah, created_at FROM pengeluaran WHERE store_id = ?
		UNION ALL SELECT 'Pengeluaran Karyawan', CAST(metode AS CHAR), -jumlah, created_at FROM pengeluaran_karyawan
		          WHERE store_id = ?
		UNION ALL SELECT 'Pembayaran Nota Sales', CAST(b.metode AS CHAR), -b.jumlah, b.created_at FROM nota_sales_bayar b
		          JOIN nota_sales n ON n.id = b.nota_sales_id WHERE n.store_id = ?
		UNION ALL SELECT 'Penarikan Saldo', CAST(metode AS CHAR), -jumlah, created_at FROM penarikan_saldo WHERE store_id = ?
		UNION ALL SELECT 'Kiriman Saldo Toko', CAST(metode AS CHAR), jumlah, diterima_at FROM penarikan_saldo
		          WHERE ke_store_id = ? AND status = 'diterima'
	) x WHERE t < ? GROUP BY 1, 2`

type barisKas struct {
	Kategori string `json:"kategori"`
	Kanal
	Waktu *string `json:"waktu,omitempty"` // hanya untuk baris per kiriman saldo
}

type laporanKas struct {
	SaldoAwal   Kanal      `json:"saldo_awal"`
	Pemasukan   Kanal      `json:"pemasukan"`
	Pengeluaran Kanal      `json:"pengeluaran"` // positif (jumlah uang keluar)
	SaldoAkhir  Kanal      `json:"saldo_akhir"`
	Masuk       []barisKas `json:"masuk"`  // hanya kategori yang ada nilainya
	Keluar      []barisKas `json:"keluar"` // positif
	Penarikan   []gin.H    `json:"penarikan"`
}

func (h *Handler) arusKas(ctx context.Context, storeID string, dari, sampai time.Time) (laporanKas, error) {
	var out laporanKas
	rows, err := h.db.QueryContext(ctx, arusKasSQL, dari,
		storeID, storeID, storeID, storeID, storeID, storeID, storeID, storeID, storeID, sampai)
	if err != nil {
		return out, err
	}
	defer rows.Close()
	per := map[string]*Kanal{}
	for rows.Next() {
		var kat, metode string
		var n int64
		if err := rows.Scan(&kat, &metode, &n); err != nil {
			return out, err
		}
		k := per[kat]
		if k == nil {
			k = &Kanal{}
			per[kat] = k
		}
		if metode == "transfer" {
			k.Transfer += n
		} else {
			k.Cash += n
		}
	}
	if err := rows.Err(); err != nil {
		return out, err
	}
	ambil := func(kat string, tanda int64) Kanal {
		if k := per[kat]; k != nil {
			return kanal(k.Cash*tanda, k.Transfer*tanda, 0)
		}
		return Kanal{}
	}
	out.SaldoAwal = ambil("_awal", 1)
	out.Masuk, out.Keluar = []barisKas{}, []barisKas{}
	for _, kat := range kategoriMasuk {
		if k := ambil(kat, 1); k.Cash != 0 || k.Transfer != 0 {
			out.Pemasukan = out.Pemasukan.tambah(k)
			if kat == kategoriKiriman {
				rinci, err := h.kirimanMasuk(ctx, storeID, dari, sampai)
				if err != nil {
					return out, err
				}
				out.Masuk = append(out.Masuk, rinci...)
				continue
			}
			out.Masuk = append(out.Masuk, barisKas{Kategori: kat, Kanal: k})
		}
	}
	for _, kat := range kategoriKeluar {
		if k := ambil(kat, -1); k.Cash != 0 || k.Transfer != 0 {
			out.Keluar = append(out.Keluar, barisKas{Kategori: kat, Kanal: k})
			out.Pengeluaran = out.Pengeluaran.tambah(k)
		}
	}
	out.SaldoAkhir = out.SaldoAwal.tambah(out.Pemasukan).kurang(out.Pengeluaran)
	out.Penarikan, err = h.scanPenarikan(ctx, penarikanKeluar+`AND p.created_at >= ? AND p.created_at < ? ORDER BY p.created_at`,
		storeID, dari, sampai)
	return out, err
}

// kirimanMasuk: satu baris per kiriman saldo dari toko lain yang dikonfirmasi toko ini dalam rentang.
func (h *Handler) kirimanMasuk(ctx context.Context, storeID string, dari, sampai time.Time) ([]barisKas, error) {
	rows, err := h.db.QueryContext(ctx, `
		SELECT s.nama, p.metode, p.jumlah, p.diterima_at FROM penarikan_saldo p JOIN stores s ON s.id = p.store_id
		WHERE p.ke_store_id = ? AND p.status = 'diterima' AND p.diterima_at >= ? AND p.diterima_at < ?
		ORDER BY p.diterima_at`, storeID, dari, sampai)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []barisKas
	for rows.Next() {
		var asal, metode string
		var n int64
		var t time.Time
		if err := rows.Scan(&asal, &metode, &n, &t); err != nil {
			return nil, err
		}
		k := kanal(n, 0, 0)
		if metode == "transfer" {
			k = kanal(0, n, 0)
		}
		w := t.Format(time.RFC3339)
		out = append(out, barisKas{Kategori: "Kiriman Saldo " + asal, Kanal: k, Waktu: &w})
	}
	return out, rows.Err()
}
