package order

import (
	"database/sql"
	"fmt"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/rakapos/backend/internal/api"
	"github.com/rakapos/backend/internal/katalog"
)

// cariRetur: batch stok yang masih ada sisanya untuk dipilih di popup Retur Barang Sales.
// q mencocokkan barcode, sales, nama barang, mobil, merk, no nota.
func (h *Handler) cariRetur(c *gin.Context) {
	storeID := api.StoreID(c)
	query := `
		SELECT s.id, p.id, np.nama, m.nama, s.harga_modal, s.barcode, COALESCE(sa.nama, '-'), s.tanggal_masuk, s.sisa,
		       n.id, n.no_nota, COALESCE(n.sisa, 0)
		FROM stok_masuk s
		JOIN produk_merk pm ON pm.id = s.produk_merk_id
		JOIN produk p ON p.id = pm.produk_id
		JOIN nama_produk np ON np.id = p.nama_produk_id
		JOIN merk m ON m.id = pm.merk_id
		LEFT JOIN sales sa ON sa.id = s.sales_id
		LEFT JOIN nota_sales n ON n.id = s.nota_sales_id
		WHERE s.store_id = ? AND s.sisa > 0`
	args := []any{storeID}
	if q := strings.TrimSpace(c.Query("q")); q != "" {
		like := "%" + q + "%"
		query += ` AND (s.barcode LIKE ? OR sa.nama LIKE ? OR np.nama LIKE ? OR m.nama LIKE ? OR n.no_nota LIKE ?
			OR EXISTS (SELECT 1 FROM produk_mobil pmo JOIN mobil mo ON mo.id = pmo.mobil_id
			           WHERE pmo.produk_id = p.id AND (mo.nama LIKE ? OR mo.nama_layar LIKE ?)))`
		args = append(args, like, like, like, like, like, like, like)
	}
	rows, err := h.db.QueryContext(c, query+` ORDER BY s.tanggal_masuk DESC LIMIT 100`, args...)
	if err != nil {
		api.Error(c, err)
		return
	}
	defer rows.Close()
	out := []gin.H{}
	var produkIDs []string
	for rows.Next() {
		var id, produkID, nama, merk, barcode, sales string
		var harga, notaSisa int64
		var tgl time.Time
		var sisa int
		var notaID, noNota sql.NullString
		if err := rows.Scan(&id, &produkID, &nama, &merk, &harga, &barcode, &sales, &tgl, &sisa, &notaID, &noNota, &notaSisa); err != nil {
			api.Error(c, err)
			return
		}
		out = append(out, gin.H{
			"stok_masuk_id": id, "nama": nama, "merk": merk, "harga_satuan": harga,
			"barcode": barcode, "sales": sales, "tanggal_masuk": tgl.Format("2006-01-02"), "sisa": sisa,
			"nota_sales_id": nullS(notaID), "no_nota": nullS(noNota), "nota_sisa": notaSisa,
		})
		produkIDs = append(produkIDs, produkID)
	}
	if err := rows.Err(); err != nil {
		api.Error(c, err)
		return
	}
	rows.Close()
	mobil, err := katalog.MobilTeksByProduk(c, h.db, produkIDs)
	if err != nil {
		api.Error(c, err)
		return
	}
	for i, pid := range produkIDs {
		out[i]["mobil"] = mobil[pid]
	}
	api.OK(c, out)
}

func nullS(v sql.NullString) any {
	if !v.Valid {
		return nil
	}
	return v.String
}

// retur mengurangi stok batch. Metode bon memotong sisa hutang nota sales asal batch;
// cash/transfer dicatat sebagai uang kembali dari sales.
func (h *Handler) retur(c *gin.Context) {
	var b struct {
		Metode string `json:"metode"`
		Items  []struct {
			StokMasukID string `json:"stok_masuk_id"`
			Qty         int    `json:"qty"`
		} `json:"items"`
	}
	if !api.Bind(c, &b) {
		return
	}
	if b.Metode != "cash" && b.Metode != "transfer" && b.Metode != "bon" {
		api.Error(c, api.BadRequest("Pilih metode: Cash, Transfer, atau Barang masih hutang (bon)"))
		return
	}
	if len(b.Items) == 0 {
		api.Error(c, api.BadRequest("Ceklis barang yang diretur"))
		return
	}
	storeID := api.StoreID(c)
	var total int64
	err := h.tx(c, func(tx *sql.Tx) error {
		for _, it := range b.Items {
			if it.Qty < 1 {
				return api.BadRequest("Jumlah retur minimal 1")
			}
			var pmID, nama, merk string
			var salesID, notaID sql.NullString
			var sisa int
			var harga int64
			err := tx.QueryRowContext(c, `
				SELECT s.produk_merk_id, np.nama, m.nama, s.sales_id, s.nota_sales_id, s.sisa, s.harga_modal
				FROM stok_masuk s
				JOIN produk_merk pm ON pm.id = s.produk_merk_id
				JOIN produk p ON p.id = pm.produk_id
				JOIN nama_produk np ON np.id = p.nama_produk_id
				JOIN merk m ON m.id = pm.merk_id
				WHERE s.id = ? AND s.store_id = ? FOR UPDATE`, it.StokMasukID, storeID).
				Scan(&pmID, &nama, &merk, &salesID, &notaID, &sisa, &harga)
			if err == sql.ErrNoRows {
				return api.NotFound("Stok yang diretur tidak ditemukan")
			}
			if err != nil {
				return err
			}
			if it.Qty > sisa {
				return api.BadRequest(fmt.Sprintf("Retur %s %s melebihi stok batch (sisa %d)", nama, merk, sisa))
			}
			nilai := int64(it.Qty) * harga
			if b.Metode == "bon" {
				var notaSisa int64
				if !notaID.Valid {
					return api.BadRequest(fmt.Sprintf("%s %s tidak tercatat di nota sales; pilih Cash atau Transfer", nama, merk))
				}
				if err := tx.QueryRowContext(c, `SELECT sisa FROM nota_sales WHERE id = ? FOR UPDATE`, notaID.String).Scan(&notaSisa); err != nil {
					return err
				}
				if notaSisa == 0 {
					return api.BadRequest(fmt.Sprintf("Nota %s %s sudah lunas; pilih Cash atau Transfer", nama, merk))
				}
				if nilai > notaSisa {
					return api.BadRequest(fmt.Sprintf("Nilai retur %s %s melebihi sisa hutang nota (%d)", nama, merk, notaSisa))
				}
				if _, err := tx.ExecContext(c, `UPDATE nota_sales SET sisa = sisa - ?, lunas_at = IF(sisa = 0, NOW(), lunas_at) WHERE id = ?`,
					nilai, notaID.String); err != nil {
					return err
				}
			}
			if _, err := tx.ExecContext(c, `UPDATE stok_masuk SET sisa = sisa - ? WHERE id = ?`, it.Qty, it.StokMasukID); err != nil {
				return err
			}
			if _, err := tx.ExecContext(c, `
				INSERT INTO retur_sales (id, store_id, stok_masuk_id, nota_sales_id, sales_id, produk_merk_id, qty, harga_satuan, total, metode, user_id)
				VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
				uuid.NewString(), storeID, it.StokMasukID, nullS(notaID), nullS(salesID), pmID, it.Qty, harga, nilai, b.Metode, api.UserID(c)); err != nil {
				return err
			}
			total += nilai
		}
		return nil
	})
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{"total": total})
}
