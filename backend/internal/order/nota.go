package order

import (
	"database/sql"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/rakapos/backend/internal/api"
	"github.com/rakapos/backend/internal/katalog"
)

type notaJSON struct {
	ID           string  `json:"id"`
	SalesID      string  `json:"sales_id"`
	Sales        string  `json:"sales"`
	NoNota       string  `json:"no_nota"`
	TanggalOrder *string `json:"tanggal_order"`
	TanggalMasuk string  `json:"tanggal_masuk"`
	JatuhTempo   *string `json:"jatuh_tempo"`
	Total        int64   `json:"total"`
	Sisa         int64   `json:"sisa"`
	LunasAt      *string `json:"lunas_at"`
}

const notaSQL = `
	SELECT n.id, n.sales_id, sa.nama, n.no_nota, n.tanggal_order, n.tanggal_masuk, n.jatuh_tempo, n.total, n.sisa, n.lunas_at
	FROM nota_sales n JOIN sales sa ON sa.id = n.sales_id
	WHERE n.store_id = ? `

func scanNota(s interface{ Scan(...any) error }) (notaJSON, error) {
	var n notaJSON
	var tglOrder, jt sql.NullTime
	var masuk time.Time
	var lunas sql.NullTime
	err := s.Scan(&n.ID, &n.SalesID, &n.Sales, &n.NoNota, &tglOrder, &masuk, &jt, &n.Total, &n.Sisa, &lunas)
	n.TanggalMasuk = masuk.Format("2006-01-02")
	n.TanggalOrder, n.JatuhTempo = tgl(tglOrder), tgl(jt)
	if lunas.Valid {
		s := lunas.Time.Format(time.RFC3339)
		n.LunasAt = &s
	}
	return n, err
}

func tgl(v sql.NullTime) *string {
	if !v.Valid {
		return nil
	}
	s := v.Time.Format("2006-01-02")
	return &s
}

// listNota: Nota Sales dengan pilihan tampil hutang / lunas (PDF hal. 44-45).
func (h *Handler) listNota(c *gin.Context) {
	query := notaSQL
	args := []any{api.StoreID(c)}
	if c.DefaultQuery("status", "hutang") == "lunas" {
		query += `AND n.sisa = 0 ORDER BY n.lunas_at DESC`
	} else {
		query += `AND n.sisa > 0 ORDER BY n.jatuh_tempo IS NULL, n.jatuh_tempo, n.tanggal_masuk`
	}
	if q := strings.TrimSpace(c.Query("q")); q != "" {
		like := "%" + q + "%"
		query = strings.Replace(query, "WHERE n.store_id = ? ", `WHERE n.store_id = ? AND (sa.nama LIKE ? OR n.no_nota LIKE ? OR EXISTS (
			SELECT 1 FROM stok_masuk s JOIN produk_merk pm ON pm.id = s.produk_merk_id JOIN produk p ON p.id = pm.produk_id
			JOIN nama_produk np ON np.id = p.nama_produk_id JOIN merk m ON m.id = pm.merk_id
			WHERE s.nota_sales_id = n.id AND (np.nama LIKE ? OR m.nama LIKE ? OR s.barcode LIKE ?))) `, 1)
		args = append(args, like, like, like, like, like)
	}
	rows, err := h.db.QueryContext(c, query, args...)
	if err != nil {
		api.Error(c, err)
		return
	}
	defer rows.Close()
	out := []notaJSON{}
	var totalSisa int64
	for rows.Next() {
		n, err := scanNota(rows)
		if err != nil {
			api.Error(c, err)
			return
		}
		totalSisa += n.Sisa
		out = append(out, n)
	}
	api.OK(c, gin.H{"nota": out, "total_sisa": totalSisa})
}

func (h *Handler) detailNota(c *gin.Context) {
	storeID := api.StoreID(c)
	n, err := scanNota(h.db.QueryRowContext(c, notaSQL+`AND n.id = ?`, storeID, c.Param("id")))
	if err != nil {
		api.Error(c, err)
		return
	}
	mobil, err := katalog.MobilTeksMap(c, h.db, api.KatalogID(c))
	if err != nil {
		api.Error(c, err)
		return
	}
	mobilLabel, err := katalog.MobilLabelMap(c, h.db, api.KatalogID(c))
	if err != nil {
		api.Error(c, err)
		return
	}
	rows, err := h.db.QueryContext(c, `
		SELECT p.id, np.nama, m.nama, s.jumlah, s.harga_modal, s.barcode, COALESCE(s.rak, '')
		FROM stok_masuk s
		JOIN produk_merk pm ON pm.id = s.produk_merk_id
		JOIN produk p ON p.id = pm.produk_id
		JOIN nama_produk np ON np.id = p.nama_produk_id
		JOIN merk m ON m.id = pm.merk_id
		WHERE s.nota_sales_id = ? ORDER BY np.nama, m.nama`, n.ID)
	if err != nil {
		api.Error(c, err)
		return
	}
	defer rows.Close()
	items := []gin.H{}
	for rows.Next() {
		var produkID, nama, merk, barcode, rak string
		var jumlah int
		var harga int64
		if err := rows.Scan(&produkID, &nama, &merk, &jumlah, &harga, &barcode, &rak); err != nil {
			api.Error(c, err)
			return
		}
		items = append(items, gin.H{"nama": nama, "mobil": mobil[produkID], "mobil_label": mobilLabel[produkID], "merk": merk, "jumlah": jumlah,
			"harga_satuan": harga, "barcode": barcode, "rak": rak})
	}

	bayarRows, err := h.db.QueryContext(c, `
		SELECT b.jumlah, b.metode, u.nama, b.created_at FROM nota_sales_bayar b JOIN users u ON u.id = b.user_id
		WHERE b.nota_sales_id = ? ORDER BY b.created_at`, n.ID)
	if err != nil {
		api.Error(c, err)
		return
	}
	defer bayarRows.Close()
	bayar := []gin.H{}
	for bayarRows.Next() {
		var jumlah int64
		var metode, user string
		var waktu time.Time
		if err := bayarRows.Scan(&jumlah, &metode, &user, &waktu); err != nil {
			api.Error(c, err)
			return
		}
		bayar = append(bayar, gin.H{"jumlah": jumlah, "metode": metode, "user": user, "waktu": waktu.Format(time.RFC3339)})
	}
	api.OK(c, gin.H{"nota": n, "items": items, "pembayaran": bayar})
}

// bayarNota: pelunasan sebagian/penuh hutang ke sales; dicatat per pembayaran (PDF hal. 44-45).
func (h *Handler) bayarNota(c *gin.Context) {
	var b struct {
		Jumlah int64  `json:"jumlah"`
		Metode string `json:"metode"`
	}
	if !api.Bind(c, &b) {
		return
	}
	if b.Metode != "cash" && b.Metode != "transfer" {
		api.Error(c, api.BadRequest("Pilih metode Cash atau Transfer"))
		return
	}
	if b.Jumlah < 1 {
		api.Error(c, api.BadRequest("Isi jumlah bayar"))
		return
	}
	id := c.Param("id")
	err := h.tx(c, func(tx *sql.Tx) error {
		var sisa int64
		err := tx.QueryRowContext(c, `SELECT sisa FROM nota_sales WHERE id = ? AND store_id = ? FOR UPDATE`, id, api.StoreID(c)).Scan(&sisa)
		if err == sql.ErrNoRows {
			return api.NotFound("Nota sales tidak ditemukan")
		}
		if err != nil {
			return err
		}
		if sisa == 0 {
			return api.Conflict("Nota ini sudah lunas")
		}
		if b.Jumlah > sisa {
			return api.BadRequest("Jumlah bayar melebihi sisa bon")
		}
		if _, err := tx.ExecContext(c, `INSERT INTO nota_sales_bayar (id, nota_sales_id, jumlah, metode, user_id) VALUES (?, ?, ?, ?, ?)`,
			uuid.NewString(), id, b.Jumlah, b.Metode, api.UserID(c)); err != nil {
			return err
		}
		_, err = tx.ExecContext(c, `UPDATE nota_sales SET sisa = sisa - ?, lunas_at = IF(sisa = 0, NOW(), NULL) WHERE id = ?`, b.Jumlah, id)
		return err
	})
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{"ok": true})
}
