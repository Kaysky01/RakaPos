package penjualan

import (
	"database/sql"
	"encoding/json"
	"errors"
	"net/http"
	"sort"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/go-sql-driver/mysql"
	"github.com/rakapos/backend/internal/api"
	"github.com/rakapos/backend/internal/sampah"
)

// ---- Recycle bin (Pengaturan Umum, PDF hal. 61) ----
// Isinya: data katalog yang dihapus (potret di tabel recycle_bin) + data yang dihapus lunak: nota & barang di nota,
// customer, dan karyawan tanpa akun. ID entri = "<jenis>:<id>".

type isiSampah struct {
	ID    string `json:"id"`
	Jenis string `json:"jenis"`
	Judul string `json:"judul"`
	Oleh  string `json:"oleh"`
	Waktu string `json:"waktu"`
	// BisaHapus: boleh dihapus permanen dari Recycle bin.
	BisaHapus bool `json:"bisa_hapus"`
	waktu     time.Time
}

func (h *Handler) listSampah(c *gin.Context) {
	storeID, katalogID := api.StoreID(c), api.KatalogID(c)
	out := []isiSampah{}
	tambah := func(prefix, jenis string, bisaHapus bool, query string, args ...any) error {
		rows, err := h.db.QueryContext(c, query, args...)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var id, judul, oleh string
			var jenisBaris sql.NullString
			var waktu time.Time
			if err := rows.Scan(&id, &jenisBaris, &judul, &oleh, &waktu); err != nil {
				return err
			}
			j := jenis
			if jenisBaris.Valid {
				j = jenisBaris.String
			}
			out = append(out, isiSampah{ID: prefix + ":" + id, Jenis: j, Judul: judul, Oleh: oleh,
				Waktu: waktu.Format("2006-01-02 15:04:05"), BisaHapus: bisaHapus, waktu: waktu})
		}
		return rows.Err()
	}
	err := tambah("arsip", "", true, `SELECT id, jenis, judul, user_nama, created_at FROM recycle_bin
		WHERE store_id IN (?, ?) ORDER BY created_at DESC LIMIT 500`, storeID, katalogID)
	if err == nil {
		err = tambah("nota", "Nota penjualan", true, `
			SELECT pj.id, NULL, CONCAT('Nota ', pj.no_nota, ' · ', COALESCE(cu.nama, 'Reguler'), ' · Rp ', FORMAT(pj.total, 0, 'id_ID')),
			       COALESCE(u.nama, ''), pj.deleted_at
			FROM penjualan pj LEFT JOIN customer cu ON cu.id = pj.customer_id LEFT JOIN users u ON u.id = pj.deleted_by
			WHERE pj.store_id = ? AND pj.deleted_at IS NOT NULL ORDER BY pj.deleted_at DESC LIMIT 500`, storeID)
	}
	if err == nil {
		err = tambah("item", "Barang di nota", true, `
			SELECT pi.id, NULL, CONCAT(pi.nama_produk, ' ', pi.merk, ' × ', pi.qty, ' · nota ', pj.no_nota), '', pi.deleted_at
			FROM penjualan_item pi JOIN penjualan pj ON pj.id = pi.penjualan_id
			WHERE pj.store_id = ? AND pj.deleted_at IS NULL AND pi.deleted_at IS NOT NULL
			ORDER BY pi.deleted_at DESC LIMIT 500`, storeID)
	}
	if err == nil {
		err = tambah("customer", "Customer", true, `SELECT id, NULL, nama, '', deleted_at FROM customer
			WHERE store_id IN (`+api.TokoPelangganSQL+`) AND deleted_at IS NOT NULL ORDER BY deleted_at DESC LIMIT 500`, storeID)
	}
	if err == nil {
		err = tambah("karyawan", "Karyawan", false, `SELECT id, NULL, nama, '', deleted_at FROM users
			WHERE store_id = ? AND deleted_at IS NOT NULL AND username IS NULL ORDER BY deleted_at DESC LIMIT 500`, storeID)
	}
	if err != nil {
		api.Error(c, err)
		return
	}
	sort.SliceStable(out, func(i, j int) bool { return out[i].waktu.After(out[j].waktu) })
	api.OK(c, out)
}

func pisahID(c *gin.Context) (jenis, id string, ok bool) {
	jenis, id, ok = strings.Cut(c.Param("id"), ":")
	if !ok || id == "" {
		api.Error(c, api.NotFound("Data tidak ditemukan di Recycle bin"))
	}
	return
}

func cekSatu(res sql.Result, err error) error {
	if err != nil {
		return err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return api.NotFound("Data tidak ditemukan di Recycle bin")
	}
	return nil
}

func (h *Handler) pulihkanSampah(c *gin.Context) {
	jenis, id, ok := pisahID(c)
	if !ok {
		return
	}
	storeID := api.StoreID(c)
	err := h.dalamTx(c, func(tx *sql.Tx) error {
		switch jenis {
		case "arsip":
			var data string
			err := tx.QueryRowContext(c, `SELECT data FROM recycle_bin WHERE id = ? AND store_id IN (?, ?) FOR UPDATE`,
				id, storeID, api.KatalogID(c)).Scan(&data)
			if err == sql.ErrNoRows {
				return api.NotFound("Data tidak ditemukan di Recycle bin")
			}
			if err != nil {
				return err
			}
			var p sampah.Paket
			if err := json.Unmarshal([]byte(data), &p); err != nil {
				return err
			}
			if err := sampah.Pulihkan(c, tx, p); err != nil {
				var b *sampah.ErrBentrok
				if errors.As(err, &b) {
					return api.Conflict(b.Pesan)
				}
				return err
			}
			_, err = tx.ExecContext(c, `DELETE FROM recycle_bin WHERE id = ?`, id)
			return err
		case "nota":
			if err := cekSatu(tx.ExecContext(c, `UPDATE penjualan SET deleted_at = NULL, deleted_by = NULL
				WHERE id = ? AND store_id = ? AND deleted_at IS NOT NULL`, id, storeID)); err != nil {
				return err
			}
			// Nota yang terhapus karena semua barangnya dihapus: barangnya ikut dipulihkan.
			var aktif int
			if err := tx.QueryRowContext(c, `SELECT COUNT(*) FROM penjualan_item WHERE penjualan_id = ? AND deleted_at IS NULL`, id).
				Scan(&aktif); err != nil {
				return err
			}
			if aktif == 0 {
				if _, err := tx.ExecContext(c, `UPDATE penjualan_item SET deleted_at = NULL WHERE penjualan_id = ?`, id); err != nil {
					return err
				}
				return hitungUlangNota(c, tx, id)
			}
			return nil
		case "item":
			var notaID string
			err := tx.QueryRowContext(c, `SELECT pj.id FROM penjualan_item pi JOIN penjualan pj ON pj.id = pi.penjualan_id
				WHERE pi.id = ? AND pj.store_id = ? AND pj.deleted_at IS NULL AND pi.deleted_at IS NOT NULL FOR UPDATE`,
				id, storeID).Scan(&notaID)
			if err == sql.ErrNoRows {
				return api.NotFound("Data tidak ditemukan di Recycle bin")
			}
			if err != nil {
				return err
			}
			if _, err := tx.ExecContext(c, `UPDATE penjualan_item SET deleted_at = NULL WHERE id = ?`, id); err != nil {
				return err
			}
			return hitungUlangNota(c, tx, notaID)
		case "customer":
			return cekSatu(tx.ExecContext(c, `UPDATE customer SET deleted_at = NULL
				WHERE id = ? AND store_id IN (`+api.TokoPelangganSQL+`) AND deleted_at IS NOT NULL`, id, storeID))
		case "karyawan":
			return cekSatu(tx.ExecContext(c, `UPDATE users SET deleted_at = NULL, is_active = 1
				WHERE id = ? AND store_id = ? AND deleted_at IS NOT NULL AND username IS NULL`, id, storeID))
		}
		return api.NotFound("Data tidak ditemukan di Recycle bin")
	})
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, nil)
}

// hapusSampah: hapus permanen dari Recycle bin (tidak bisa dipulihkan lagi).
func (h *Handler) hapusSampah(c *gin.Context) {
	jenis, id, ok := pisahID(c)
	if !ok {
		return
	}
	storeID := api.StoreID(c)
	err := h.dalamTx(c, func(tx *sql.Tx) error {
		switch jenis {
		case "arsip":
			return cekSatu(tx.ExecContext(c, `DELETE FROM recycle_bin WHERE id = ? AND store_id IN (?, ?)`, id, storeID, api.KatalogID(c)))
		case "nota":
			if _, err := tx.ExecContext(c, `DELETE FROM stok_minus WHERE penjualan_id = ? AND store_id = ?`, id, storeID); err != nil {
				return err
			}
			return cekSatu(tx.ExecContext(c, `DELETE FROM penjualan WHERE id = ? AND store_id = ? AND deleted_at IS NOT NULL`, id, storeID))
		case "item":
			return cekSatu(tx.ExecContext(c, `DELETE pi FROM penjualan_item pi JOIN penjualan pj ON pj.id = pi.penjualan_id
				WHERE pi.id = ? AND pj.store_id = ? AND pi.deleted_at IS NOT NULL`, id, storeID))
		case "customer":
			return cekSatu(tx.ExecContext(c, `DELETE FROM customer WHERE id = ? AND store_id IN (`+api.TokoPelangganSQL+`) AND deleted_at IS NOT NULL`, id, storeID))
		case "karyawan":
			return api.BadRequest("Karyawan tidak bisa dihapus permanen karena riwayat gaji & kehadirannya tetap disimpan")
		}
		return api.NotFound("Data tidak ditemukan di Recycle bin")
	})
	var me *mysql.MySQLError
	if errors.As(err, &me) && me.Number == 1451 {
		api.Fail(c, http.StatusConflict, "Tidak bisa dihapus permanen: masih dipakai data lain (mis. nota, pembayaran bon, atau retur)")
		return
	}
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, nil)
}
