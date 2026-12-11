package laporan

import (
	"database/sql"
	"strconv"
	"time"

	"github.com/gin-gonic/gin"

	"github.com/rakapos/backend/internal/api"
)

// notifKasir: GET /kasir/notifikasi?hari=3 — strip "Notifikasi Bayar Sales / Hutang Customer" di layar kasir
// (PDF hal. 4-5). sales = nota sales belum lunas yang jatuh tempo dalam `hari` hari (termasuk yang sudah lewat);
// customer = bon customer toko ini yang sudah jatuh tempo, digabung per customer.
func (h *Handler) notifKasir(c *gin.Context) {
	hari, err := strconv.Atoi(c.DefaultQuery("hari", "3"))
	if err != nil || hari < 0 || hari > 60 {
		hari = 3
	}
	toko := api.StoreID(c)
	rows, err := h.db.QueryContext(c, `
		SELECT n.id, sa.nama, n.no_nota, n.tanggal_masuk, n.jatuh_tempo, n.total, n.sisa, DATEDIFF(n.jatuh_tempo, CURDATE())
		FROM nota_sales n JOIN sales sa ON sa.id = n.sales_id
		WHERE n.store_id = ? AND n.sisa > 0 AND n.jatuh_tempo IS NOT NULL AND n.jatuh_tempo <= CURDATE() + INTERVAL ? DAY
		ORDER BY n.jatuh_tempo, sa.nama LIMIT 200`, toko, hari)
	if err != nil {
		api.Error(c, err)
		return
	}
	defer rows.Close()
	sales := []gin.H{}
	var totalSales int64
	for rows.Next() {
		var id, nama, no string
		var masuk, tempo time.Time
		var total, sisa int64
		var selisih int
		if err := rows.Scan(&id, &nama, &no, &masuk, &tempo, &total, &sisa, &selisih); err != nil {
			api.Error(c, err)
			return
		}
		totalSales += sisa
		sales = append(sales, gin.H{"id": id, "sales": nama, "no_nota": no, "tanggal_masuk": masuk.Format("2006-01-02"),
			"jatuh_tempo": tempo.Format("2006-01-02"), "total": total, "sisa": sisa, "sisa_hari": selisih})
	}
	if err := rows.Err(); err != nil {
		api.Error(c, err)
		return
	}

	rows2, err := h.db.QueryContext(c, `
		SELECT COALESCE(cu.id, ''), COALESCE(cu.nama, 'Reguler'), COALESCE(cu.telp, ''), COUNT(*), SUM(pj.sisa_hutang),
		       MIN(pj.jatuh_tempo)
		FROM penjualan pj LEFT JOIN customer cu ON cu.id = pj.customer_id
		WHERE pj.store_id = ? AND pj.deleted_at IS NULL AND pj.status = 'bon' AND pj.sisa_hutang > 0
		  AND pj.jatuh_tempo IS NOT NULL AND pj.jatuh_tempo <= CURDATE()
		GROUP BY cu.id, cu.nama, cu.telp
		ORDER BY MIN(pj.jatuh_tempo) LIMIT 200`, toko)
	if err != nil {
		api.Error(c, err)
		return
	}
	defer rows2.Close()
	customer := []gin.H{}
	var totalCustomer int64
	for rows2.Next() {
		var id, nama, telp string
		var nota int
		var sisa int64
		var tempo sql.NullTime
		if err := rows2.Scan(&id, &nama, &telp, &nota, &sisa, &tempo); err != nil {
			api.Error(c, err)
			return
		}
		totalCustomer += sisa
		t := ""
		if tempo.Valid {
			t = tempo.Time.Format("2006-01-02")
		}
		customer = append(customer, gin.H{"id": id, "customer": nama, "telp": telp, "jumlah_nota": nota, "sisa": sisa,
			"jatuh_tempo": t})
	}
	if err := rows2.Err(); err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{"hari": hari, "sales": sales, "total_sales": totalSales, "customer": customer,
		"total_customer": totalCustomer})
}
