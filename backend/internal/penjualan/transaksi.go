package penjualan

import (
	"context"
	"database/sql"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/rakapos/backend/internal/api"
)

type notaJSON struct {
	ID       string `json:"id"`
	NoNota   string `json:"no_nota"`
	Waktu    string `json:"waktu"`
	Customer string `json:"customer"`
	Metode   string `json:"metode"`
	// Penjualan: staf yang membuat nota (komputer penjualan); Kasir: yang mengesahkan pembayaran.
	Penjualan string     `json:"penjualan"`
	Kasir     string     `json:"kasir"`
	Subtotal  int64      `json:"subtotal"`
	Jasa      int64      `json:"jasa"`
	Total     int64      `json:"total"`
	Items     []itemJSON `json:"items"`
}

type itemJSON struct {
	ID          string `json:"id"`
	Nama        string `json:"nama"`
	Mobil       string `json:"mobil"`
	Merk        string `json:"merk"`
	Qty         int    `json:"qty"`
	HargaSatuan int64  `json:"harga_satuan"`
	Total       int64  `json:"total"`
}

func (h *Handler) listTransaksi(c *gin.Context) {
	storeID := api.StoreID(c)
	hari := time.Now().Format("2006-01-02")
	dari, sampai := c.DefaultQuery("dari", hari), c.DefaultQuery("sampai", hari)
	dDari, err1 := time.ParseInLocation("2006-01-02", dari, time.Local)
	dSampai, err2 := time.ParseInLocation("2006-01-02", sampai, time.Local)
	if err1 != nil || err2 != nil {
		api.Error(c, api.BadRequest("Format tanggal harus YYYY-MM-DD"))
		return
	}

	query := `
		SELECT pj.id, pj.no_nota, pj.created_at, COALESCE(cu.nama, 'Reguler'), pj.metode, u.nama, COALESCE(kb.nama, u.nama),
		       pj.subtotal, pj.jasa, pj.total
		FROM penjualan pj
		JOIN users u ON u.id = pj.kasir_id
		LEFT JOIN users kb ON kb.id = pj.kasir_bayar_id
		LEFT JOIN customer cu ON cu.id = pj.customer_id
		WHERE pj.store_id = ? AND pj.deleted_at IS NULL AND pj.status IN ('lunas', 'bon') AND pj.created_at >= ? AND pj.created_at < ?`
	args := []any{storeID, dDari, dSampai.AddDate(0, 0, 1)}
	if q := strings.TrimSpace(c.Query("q")); q != "" {
		like := "%" + q + "%"
		query += ` AND (pj.no_nota LIKE ? OR cu.nama LIKE ? OR EXISTS (
			SELECT 1 FROM penjualan_item pi WHERE pi.penjualan_id = pj.id AND pi.deleted_at IS NULL
			AND (pi.nama_produk LIKE ? OR pi.mobil LIKE ? OR pi.merk LIKE ? OR pi.barcode LIKE ?)))`
		args = append(args, like, like, like, like, like, like)
	}
	if c.Query("urut") == "terlama" {
		query += ` ORDER BY pj.created_at ASC`
	} else {
		query += ` ORDER BY pj.created_at DESC`
	}

	rows, err := h.db.QueryContext(c, query, args...)
	if err != nil {
		api.Error(c, err)
		return
	}
	nota := []*notaJSON{}
	idx := map[string]*notaJSON{}
	var ids []any
	var totalTransaksi, totalJasa int64
	for rows.Next() {
		n := &notaJSON{Items: []itemJSON{}}
		var waktu time.Time
		if err := rows.Scan(&n.ID, &n.NoNota, &waktu, &n.Customer, &n.Metode, &n.Penjualan, &n.Kasir, &n.Subtotal, &n.Jasa, &n.Total); err != nil {
			rows.Close()
			api.Error(c, err)
			return
		}
		n.Waktu = waktu.Format(time.RFC3339)
		nota = append(nota, n)
		idx[n.ID] = n
		ids = append(ids, n.ID)
		totalTransaksi += n.Total
		totalJasa += n.Jasa
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		api.Error(c, err)
		return
	}

	var laba int64
	var jumlahBarang int
	if len(ids) > 0 {
		rows, err := h.db.QueryContext(c, `
			SELECT id, penjualan_id, nama_produk, mobil, merk, qty, harga_satuan, total, modal_total
			FROM penjualan_item
			WHERE deleted_at IS NULL AND penjualan_id IN (?`+strings.Repeat(", ?", len(ids)-1)+`)
			ORDER BY nama_produk`, ids...)
		if err != nil {
			api.Error(c, err)
			return
		}
		defer rows.Close()
		for rows.Next() {
			var it itemJSON
			var notaID string
			var modal int64
			if err := rows.Scan(&it.ID, &notaID, &it.Nama, &it.Mobil, &it.Merk, &it.Qty, &it.HargaSatuan, &it.Total, &modal); err != nil {
				api.Error(c, err)
				return
			}
			idx[notaID].Items = append(idx[notaID].Items, it)
			jumlahBarang += it.Qty
			laba += it.Total - modal
		}
		if err := rows.Err(); err != nil {
			api.Error(c, err)
			return
		}
	}

	api.OK(c, gin.H{
		"nota": nota,
		"ringkasan": gin.H{
			"jumlah_nota":      len(nota),
			"jumlah_barang":    jumlahBarang,
			"total_transaksi":  totalTransaksi,
			"total_keuntungan": laba + totalJasa,
		},
	})
}

// Hapus nota/item hanya mengurangi omset; stok sengaja tidak dikembalikan (PDF hal. 12, beda dengan retur).
// Nota/item yang sudah diretur tidak boleh dihapus: retur sudah mengurangi omset, hapus akan menguranginya dua kali.
const errSudahDiretur = "Barang di transaksi ini sudah diretur customer, tidak bisa dihapus"

func (h *Handler) hapusNota(c *gin.Context) {
	var diretur bool
	if err := h.db.QueryRowContext(c, `SELECT EXISTS (SELECT 1 FROM retur_customer WHERE penjualan_id = ?)`,
		c.Param("id")).Scan(&diretur); err != nil {
		api.Error(c, err)
		return
	}
	if diretur {
		api.Error(c, api.Conflict(errSudahDiretur))
		return
	}
	res, err := h.db.ExecContext(c, `
		UPDATE penjualan SET deleted_at = NOW(), deleted_by = ?
		WHERE id = ? AND store_id = ? AND deleted_at IS NULL`, api.UserID(c), c.Param("id"), api.StoreID(c))
	if err != nil {
		api.Error(c, err)
		return
	}
	if n, _ := res.RowsAffected(); n == 0 {
		api.Error(c, api.NotFound("Transaksi tidak ditemukan"))
		return
	}
	api.OK(c, nil)
}

func (h *Handler) hapusItem(c *gin.Context) {
	storeID, userID := api.StoreID(c), api.UserID(c)
	tx, err := h.db.BeginTx(c, nil)
	if err != nil {
		api.Error(c, err)
		return
	}
	defer tx.Rollback()

	var notaID string
	err = tx.QueryRowContext(c, `
		SELECT pj.id FROM penjualan_item pi JOIN penjualan pj ON pj.id = pi.penjualan_id
		WHERE pi.id = ? AND pj.store_id = ? AND pj.deleted_at IS NULL AND pi.deleted_at IS NULL
		FOR UPDATE`, c.Param("id"), storeID).Scan(&notaID)
	if err == sql.ErrNoRows {
		api.Error(c, api.NotFound("Barang transaksi tidak ditemukan"))
		return
	}
	if err != nil {
		api.Error(c, err)
		return
	}
	var diretur bool
	if err := tx.QueryRowContext(c, `SELECT EXISTS (SELECT 1 FROM retur_customer WHERE penjualan_item_id = ?)`,
		c.Param("id")).Scan(&diretur); err != nil {
		api.Error(c, err)
		return
	}
	if diretur {
		api.Error(c, api.Conflict(errSudahDiretur))
		return
	}
	if _, err := tx.ExecContext(c, `UPDATE penjualan_item SET deleted_at = NOW() WHERE id = ?`, c.Param("id")); err != nil {
		api.Error(c, err)
		return
	}

	var sisaItem int
	var subtotal int64
	if err := tx.QueryRowContext(c, `
		SELECT COUNT(*), COALESCE(SUM(total), 0) FROM penjualan_item WHERE penjualan_id = ? AND deleted_at IS NULL`,
		notaID).Scan(&sisaItem, &subtotal); err != nil {
		api.Error(c, err)
		return
	}
	if sisaItem == 0 {
		_, err = tx.ExecContext(c, `UPDATE penjualan SET deleted_at = NOW(), deleted_by = ? WHERE id = ?`, userID, notaID)
	} else {
		err = hitungUlangNota(c, tx, notaID)
	}
	if err != nil {
		api.Error(c, err)
		return
	}
	if err := tx.Commit(); err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{"nota_terhapus": sisaItem == 0})
}

// hitungUlangNota: subtotal/total dari item yang tidak dihapus; sisa hutang = total baru - uang muka -
// pembayaran bon - retur yang memotong bon.
func hitungUlangNota(ctx context.Context, tx *sql.Tx, notaID string) error {
	_, err := tx.ExecContext(ctx, `
		UPDATE penjualan pj JOIN (SELECT COALESCE(SUM(total), 0) AS sub FROM penjualan_item
		                          WHERE penjualan_id = ? AND deleted_at IS NULL) x
		SET pj.subtotal = x.sub, pj.total = x.sub + pj.jasa,
		    pj.sisa_hutang = IF(pj.metode = 'bon', GREATEST(x.sub + pj.jasa - pj.bayar
		        - (SELECT COALESCE(SUM(jumlah), 0) FROM bayar_bon WHERE penjualan_id = pj.id)
		        - (SELECT COALESCE(SUM(total), 0) FROM retur_customer WHERE penjualan_id = pj.id AND metode = 'bon'), 0), 0)
		WHERE pj.id = ?`, notaID, notaID)
	return err
}
