package laporan

import (
	"database/sql"
	"net/http"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/rakapos/backend/internal/api"
	"github.com/rakapos/backend/internal/auth"
)

// ---- Hapus Data Penjualan (Pengaturan Umum, PDF hal. 61) ----
// Membersihkan data uji coba: semua nota (termasuk yang dibatalkan/dihapus) dalam rentang tanggal, beserta barang,
// pembayaran bon, retur, dan permintaan retur-nya dihapus permanen, dan stok barang dikembalikan seperti sebelum
// dijual. Saldo kas, laporan, hutang customer, dan point periode itu ikut hilang.

func rentangBersihkan(dari, sampai string) (time.Time, time.Time, error) {
	d, err1 := time.ParseInLocation("2006-01-02", strings.TrimSpace(dari), time.Local)
	s, err2 := time.ParseInLocation("2006-01-02", strings.TrimSpace(sampai), time.Local)
	if err1 != nil || err2 != nil {
		return d, s, api.BadRequest("Pilih tanggal dari dan sampai")
	}
	if s.Before(d) {
		return d, s, api.BadRequest("Tanggal sampai sebelum tanggal dari")
	}
	return d, s.AddDate(0, 0, 1), nil
}

const notaBersihkan = `SELECT id FROM penjualan WHERE store_id = ? AND created_at >= ? AND created_at < ?`

// previewBersihkan: jumlah data yang akan terhapus, untuk konfirmasi.
func (h *Handler) previewBersihkan(c *gin.Context) {
	dari, sampai, err := rentangBersihkan(c.Query("dari"), c.Query("sampai"))
	if err != nil {
		api.Error(c, err)
		return
	}
	args := []any{api.StoreID(c), dari, sampai}
	var nota, item, retur, bayar int
	var total int64
	err = h.db.QueryRowContext(c, `SELECT COUNT(*), COALESCE(SUM(IF(deleted_at IS NULL AND status IN ('lunas', 'bon'), total, 0)), 0)
		FROM penjualan WHERE store_id = ? AND created_at >= ? AND created_at < ?`, args...).Scan(&nota, &total)
	if err == nil {
		err = h.db.QueryRowContext(c, `SELECT COUNT(*) FROM penjualan_item WHERE penjualan_id IN (`+notaBersihkan+`)`, args...).Scan(&item)
	}
	if err == nil {
		err = h.db.QueryRowContext(c, `SELECT COUNT(*) FROM retur_customer WHERE penjualan_id IN (`+notaBersihkan+`)`, args...).Scan(&retur)
	}
	if err == nil {
		err = h.db.QueryRowContext(c, `SELECT COUNT(*) FROM bayar_bon WHERE penjualan_id IN (`+notaBersihkan+`)`, args...).Scan(&bayar)
	}
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{"jumlah_nota": nota, "jumlah_barang": item, "total_penjualan": total, "jumlah_retur": retur, "jumlah_bayar_bon": bayar})
}

func (h *Handler) bersihkanPenjualan(c *gin.Context) {
	var b struct {
		Dari     string `json:"dari"`
		Sampai   string `json:"sampai"`
		Password string `json:"password"`
	}
	if !api.Bind(c, &b) {
		return
	}
	dari, sampai, err := rentangBersihkan(b.Dari, b.Sampai)
	if err != nil {
		api.Error(c, err)
		return
	}
	var hash sql.NullString
	if err := h.db.QueryRowContext(c, `SELECT password FROM users WHERE id = ?`, api.UserID(c)).Scan(&hash); err != nil {
		api.Error(c, err)
		return
	}
	if !hash.Valid || auth.VerifyPassword(hash.String, b.Password) != nil {
		api.Fail(c, http.StatusForbidden, "Password salah")
		return
	}
	storeID := api.StoreID(c)
	args := []any{storeID, dari, sampai}
	var jumlahNota int64
	var unit int
	err = h.tx(c, func(tx *sql.Tx) error {
		// Stok dikembalikan per barang: unit yang sudah kembali lewat retur atau nota batal tidak dihitung dua kali.
		rows, err := tx.QueryContext(c, `
			SELECT pi.id, pi.qty, pj.status = 'batal' AND pi.deleted_at IS NULL,
			       (SELECT COALESCE(SUM(rc.qty), 0) FROM retur_customer rc WHERE rc.penjualan_item_id = pi.id)
			FROM penjualan_item pi JOIN penjualan pj ON pj.id = pi.penjualan_id
			WHERE pj.store_id = ? AND pj.created_at >= ? AND pj.created_at < ?
			FOR UPDATE`, args...)
		if err != nil {
			return err
		}
		type barang struct {
			id                string
			qty, sudah        int
			sudahKembaliBatal bool
		}
		var daftar []barang
		for rows.Next() {
			var x barang
			if err := rows.Scan(&x.id, &x.qty, &x.sudahKembaliBatal, &x.sudah); err != nil {
				rows.Close()
				return err
			}
			daftar = append(daftar, x)
		}
		rows.Close()
		if err := rows.Err(); err != nil {
			return err
		}
		for _, x := range daftar {
			if x.sudahKembaliBatal || x.qty-x.sudah <= 0 {
				continue
			}
			if _, err := kembalikanStok(c, tx, x.id, x.sudah, x.qty-x.sudah); err != nil {
				return err
			}
			unit += x.qty - x.sudah
		}
		for _, q := range []string{
			`DELETE rp FROM retur_permintaan rp WHERE rp.store_id = ? AND EXISTS (
				SELECT 1 FROM retur_permintaan_item ri JOIN penjualan_item pi ON pi.id = ri.penjualan_item_id
				JOIN penjualan pj ON pj.id = pi.penjualan_id
				WHERE ri.permintaan_id = rp.id AND pj.store_id = ? AND pj.created_at >= ? AND pj.created_at < ?)`,
			`DELETE FROM retur_customer WHERE penjualan_id IN (SELECT id FROM (` + notaBersihkan + `) x)`,
			`DELETE FROM bayar_bon WHERE penjualan_id IN (SELECT id FROM (` + notaBersihkan + `) x)`,
			`DELETE FROM stok_minus WHERE penjualan_id IN (SELECT id FROM (` + notaBersihkan + `) x)`,
		} {
			a := args
			if strings.HasPrefix(q, "DELETE rp") {
				a = append([]any{storeID}, args...)
			}
			if _, err := tx.ExecContext(c, q, a...); err != nil {
				return err
			}
		}
		res, err := tx.ExecContext(c, `DELETE FROM penjualan WHERE store_id = ? AND created_at >= ? AND created_at < ?`, args...)
		if err != nil {
			return err
		}
		jumlahNota, _ = res.RowsAffected()
		return nil
	})
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{"jumlah_nota": jumlahNota, "stok_kembali": unit})
}
