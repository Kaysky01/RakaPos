// Package order: Order Produk -> Sudah Diorder -> barang sampai (stok masuk + barcode) -> Nota Sales.
package order

import (
	"context"
	"database/sql"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/rakapos/backend/internal/api"
	"github.com/rakapos/backend/internal/katalog"
)

type Handler struct {
	db *sql.DB
}

func NewHandler(db *sql.DB) *Handler { return &Handler{db: db} }

func (h *Handler) Register(r gin.IRouter) {
	r.GET("/order/riwayat-modal/:pm", h.riwayatModal)
	r.GET("/order/pernah/:sales", h.pernahOrder)
	r.GET("/order", h.listOrder)
	r.POST("/order", h.buatOrder)
	r.DELETE("/order/:id", h.hapusOrder)
	r.PUT("/order-item/:id", h.ubahItem)
	r.DELETE("/order-item/:id", h.hapusItem)
	r.POST("/order/:id/terima", h.terima)

	r.GET("/nota-sales", h.listNota)
	r.GET("/nota-sales/:id", h.detailNota)
	r.POST("/nota-sales/:id/bayar", h.bayarNota)

	r.GET("/retur-sales", h.cariRetur)
	r.POST("/retur-sales", h.retur)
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

// pernahOrder: id produk_merk yang pernah diorder ke sales ini atau pernah masuk stok dari sales ini (toko ini),
// untuk filter "Pernah order di sales ini" di Order Produk.
func (h *Handler) pernahOrder(c *gin.Context) {
	salesID, tokoID := c.Param("sales"), api.StoreID(c)
	rows, err := h.db.QueryContext(c, `
		SELECT produk_merk_id FROM stok_masuk WHERE sales_id = ? AND store_id = ?
		UNION
		SELECT oi.produk_merk_id FROM order_item oi JOIN order_sales o ON o.id = oi.order_id
		WHERE o.sales_id = ? AND o.store_id = ?`, salesID, tokoID, salesID, tokoID)
	if err != nil {
		api.Error(c, err)
		return
	}
	defer rows.Close()
	out := []string{}
	for rows.Next() {
		var id string
		if err := rows.Scan(&id); err != nil {
			api.Error(c, err)
			return
		}
		out = append(out, id)
	}
	if err := rows.Err(); err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, out)
}

// riwayatModal: "History perbandingan harga" di popup Order Produk (PDF hal. 33).
func (h *Handler) riwayatModal(c *gin.Context) {
	storeID := api.KatalogID(c)
	kode, err := katalog.LoadKodeModal(c, h.db, storeID)
	if err != nil {
		api.Error(c, err)
		return
	}
	rows, err := h.db.QueryContext(c, `
		SELECT s.harga_modal, COALESCE(sa.nama, '-'), s.tanggal_masuk FROM stok_masuk s
		JOIN produk_merk pm ON pm.id = s.produk_merk_id
		JOIN produk p ON p.id = pm.produk_id
		LEFT JOIN sales sa ON sa.id = s.sales_id
		WHERE s.produk_merk_id = ? AND p.store_id = ?
		ORDER BY s.tanggal_masuk DESC, s.created_at DESC LIMIT 10`, c.Param("pm"), storeID)
	if err != nil {
		api.Error(c, err)
		return
	}
	defer rows.Close()
	out := []gin.H{}
	for rows.Next() {
		var modal int64
		var sales string
		var tgl time.Time
		if err := rows.Scan(&modal, &sales, &tgl); err != nil {
			api.Error(c, err)
			return
		}
		out = append(out, gin.H{"harga_modal": modal, "modal_kode": kode.Encode(modal, c.Param("pm")+tgl.Format("20060102")+sales), "sales": sales,
			"tanggal_masuk": tgl.Format("2006-01-02")})
	}
	api.OK(c, out)
}

type orderItemJSON struct {
	ID           string `json:"id"`
	ProdukMerkID string `json:"produk_merk_id"`
	Nama         string `json:"nama"`
	Mobil        string `json:"mobil"`
	Merk         string `json:"merk"`
	Barcode      string `json:"barcode"`
	Rak          string `json:"rak"`
	Qty          int    `json:"qty"`
	HargaSatuan  int64  `json:"harga_satuan"`
}

type orderJSON struct {
	ID           string          `json:"id"`
	SalesID      string          `json:"sales_id"`
	Sales        string          `json:"sales"`
	TanggalOrder string          `json:"tanggal_order"`
	Pembayaran   string          `json:"pembayaran"`
	TempoHari    *int            `json:"tempo_hari"`
	UntukTokoID  *string         `json:"untuk_toko_id"`
	UntukToko    *string         `json:"untuk_toko"` // cabang tujuan barang (order pusat untuk cabang)
	JumlahJenis  int             `json:"jumlah_jenis"`
	JumlahBarang int             `json:"jumlah_barang"`
	Total        int64           `json:"total"`
	Items        []orderItemJSON `json:"items"`
}

func (h *Handler) listOrder(c *gin.Context) {
	storeID := api.StoreID(c)
	rows, err := h.db.QueryContext(c, `
		SELECT o.id, o.sales_id, sa.nama, o.created_at, o.pembayaran, o.tempo_hari, o.untuk_store_id, ut.nama
		FROM order_sales o JOIN sales sa ON sa.id = o.sales_id
		LEFT JOIN stores ut ON ut.id = o.untuk_store_id
		WHERE o.store_id = ? AND o.status = 'order' ORDER BY o.created_at DESC`, storeID)
	if err != nil {
		api.Error(c, err)
		return
	}
	var list []*orderJSON
	byID := map[string]*orderJSON{}
	for rows.Next() {
		o := &orderJSON{Items: []orderItemJSON{}}
		var waktu time.Time
		var tempo sql.NullInt64
		var untukID, untuk sql.NullString
		if err := rows.Scan(&o.ID, &o.SalesID, &o.Sales, &waktu, &o.Pembayaran, &tempo, &untukID, &untuk); err != nil {
			rows.Close()
			api.Error(c, err)
			return
		}
		o.TanggalOrder = waktu.Format("2006-01-02")
		if untukID.Valid {
			o.UntukTokoID, o.UntukToko = &untukID.String, &untuk.String
		}
		if tempo.Valid {
			v := int(tempo.Int64)
			o.TempoHari = &v
		}
		list = append(list, o)
		byID[o.ID] = o
	}
	rows.Close()

	mobil, err := katalog.MobilTeksMap(c, h.db, api.KatalogID(c))
	if err != nil {
		api.Error(c, err)
		return
	}
	itemRows, err := h.db.QueryContext(c, `
		SELECT oi.id, oi.order_id, pm.id, p.id, np.nama, m.nama,
		       np.kode_barcode, `+katalog.SubqueryMobilPertama+`, m.kode_barcode, sa.kode_barcode,
		       COALESCE(pm.rak, ''), oi.qty, oi.harga_satuan
		FROM order_item oi
		JOIN order_sales o ON o.id = oi.order_id
		JOIN sales sa ON sa.id = o.sales_id
		JOIN produk_merk pm ON pm.id = oi.produk_merk_id
		JOIN produk p ON p.id = pm.produk_id
		JOIN nama_produk np ON np.id = p.nama_produk_id
		JOIN merk m ON m.id = pm.merk_id
		WHERE o.store_id = ? AND o.status = 'order' ORDER BY np.nama, m.nama`, storeID)
	if err != nil {
		api.Error(c, err)
		return
	}
	defer itemRows.Close()
	aturan, err := katalog.LoadAturan(c, h.db, api.KatalogID(c))
	if err != nil {
		api.Error(c, err)
		return
	}
	q := strings.ToLower(strings.TrimSpace(c.Query("q")))
	for itemRows.Next() {
		var it orderItemJSON
		var orderID, produkID, kProduk, kMobil, kMerk, kSales string
		if err := itemRows.Scan(&it.ID, &orderID, &it.ProdukMerkID, &produkID, &it.Nama, &it.Merk,
			&kProduk, &kMobil, &kMerk, &kSales, &it.Rak, &it.Qty, &it.HargaSatuan); err != nil {
			api.Error(c, err)
			return
		}
		it.Barcode = aturan.Pratinjau(kProduk, kMobil, kMerk, kSales)
		it.Mobil = mobil[produkID]
		o := byID[orderID]
		o.Items = append(o.Items, it)
		o.JumlahJenis++
		o.JumlahBarang += it.Qty
		o.Total += int64(it.Qty) * it.HargaSatuan
	}
	out := []*orderJSON{}
	for _, o := range list {
		if q == "" || strings.Contains(strings.ToLower(o.Sales), q) || cocokItem(o.Items, q) {
			out = append(out, o)
		}
	}
	api.OK(c, out)
}

func cocokItem(items []orderItemJSON, q string) bool {
	for _, it := range items {
		if strings.Contains(strings.ToLower(it.Nama+" "+it.Merk+" "+it.Mobil), q) {
			return true
		}
	}
	return false
}

type itemBody struct {
	ProdukMerkID string `json:"produk_merk_id"`
	Qty          int    `json:"qty"`
	HargaSatuan  int64  `json:"harga_satuan"`
}

func validPembayaran(p string, tempo *int) error {
	switch p {
	case "cash":
		return nil
	case "tempo":
		if tempo == nil || *tempo < 1 {
			return api.BadRequest("Isi lama tempo (hari)")
		}
		return nil
	}
	return api.BadRequest("Pilih pembayaran Tempo atau Cash")
}

func (h *Handler) buatOrder(c *gin.Context) {
	var b struct {
		SalesID    string     `json:"sales_id"`
		Pembayaran string     `json:"pembayaran"`
		TempoHari  *int       `json:"tempo_hari"`
		Items      []itemBody `json:"items"`
		// Cabang tujuan barang; kosong = untuk toko ini sendiri.
		UntukStoreID string `json:"untuk_store_id"`
	}
	if !api.Bind(c, &b) {
		return
	}
	if len(b.Items) == 0 {
		api.Error(c, api.BadRequest("Keranjang orderan masih kosong"))
		return
	}
	if err := validPembayaran(b.Pembayaran, b.TempoHari); err != nil {
		api.Error(c, err)
		return
	}
	storeID, id := api.StoreID(c), uuid.NewString()
	var untuk any
	if b.UntukStoreID != "" && b.UntukStoreID != storeID {
		if err := CabangTujuan(c, h.db, b.UntukStoreID); err != nil {
			api.Error(c, err)
			return
		}
		untuk = b.UntukStoreID
	}
	err := h.tx(c, func(tx *sql.Tx) error {
		var n int
		if err := tx.QueryRowContext(c, `SELECT COUNT(*) FROM sales WHERE id = ? AND store_id = ?`, b.SalesID, api.KatalogID(c)).Scan(&n); err != nil {
			return err
		}
		if n == 0 {
			return api.BadRequest("Pilih sales yang akan diorder")
		}
		var tempo any
		if b.Pembayaran == "tempo" {
			tempo = *b.TempoHari
		}
		if _, err := tx.ExecContext(c, `INSERT INTO order_sales (id, store_id, untuk_store_id, sales_id, pembayaran, tempo_hari, created_by)
			VALUES (?, ?, ?, ?, ?, ?, ?)`, id, storeID, untuk, b.SalesID, b.Pembayaran, tempo, api.UserID(c)); err != nil {
			return err
		}
		for _, it := range b.Items {
			if it.Qty < 1 || it.HargaSatuan < 0 {
				return api.BadRequest("Jumlah order minimal 1 dan harga tidak boleh negatif")
			}
			if err := tx.QueryRowContext(c, `SELECT COUNT(*) FROM produk_merk pm JOIN produk p ON p.id = pm.produk_id
				WHERE pm.id = ? AND p.store_id = ?`, it.ProdukMerkID, api.KatalogID(c)).Scan(&n); err != nil {
				return err
			}
			if n == 0 {
				return api.BadRequest("Barang di keranjang tidak ditemukan di katalog")
			}
			if _, err := tx.ExecContext(c, `INSERT INTO order_item (id, order_id, produk_merk_id, qty, harga_satuan) VALUES (?, ?, ?, ?, ?)`,
				uuid.NewString(), id, it.ProdukMerkID, it.Qty, it.HargaSatuan); err != nil {
				return err
			}
		}
		return nil
	})
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{"id": id})
}

func (h *Handler) hapusOrder(c *gin.Context) {
	res, err := h.db.ExecContext(c, `DELETE FROM order_sales WHERE id = ? AND store_id = ? AND status = 'order'`,
		c.Param("id"), api.StoreID(c))
	if err != nil {
		api.Error(c, err)
		return
	}
	if n, _ := res.RowsAffected(); n == 0 {
		api.Error(c, api.NotFound("Orderan tidak ditemukan atau sudah diterima"))
		return
	}
	api.OK(c, gin.H{"ok": true})
}

func (h *Handler) itemMilikToko(ctx context.Context, q interface {
	QueryRowContext(context.Context, string, ...any) *sql.Row
}, itemID, storeID string) (orderID string, err error) {
	err = q.QueryRowContext(ctx, `SELECT o.id FROM order_item oi JOIN order_sales o ON o.id = oi.order_id
		WHERE oi.id = ? AND o.store_id = ? AND o.status = 'order'`, itemID, storeID).Scan(&orderID)
	if err == sql.ErrNoRows {
		err = api.NotFound("Barang orderan tidak ditemukan")
	}
	return
}

func (h *Handler) ubahItem(c *gin.Context) {
	var b struct {
		Qty         int   `json:"qty"`
		HargaSatuan int64 `json:"harga_satuan"`
	}
	if !api.Bind(c, &b) {
		return
	}
	if b.Qty < 1 || b.HargaSatuan < 0 {
		api.Error(c, api.BadRequest("Jumlah minimal 1 dan harga tidak boleh negatif"))
		return
	}
	if _, err := h.itemMilikToko(c, h.db, c.Param("id"), api.StoreID(c)); err != nil {
		api.Error(c, err)
		return
	}
	if _, err := h.db.ExecContext(c, `UPDATE order_item SET qty = ?, harga_satuan = ? WHERE id = ?`, b.Qty, b.HargaSatuan, c.Param("id")); err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{"ok": true})
}

// hapusItem: kalau barang terakhir dihapus, orderannya ikut dihapus supaya tidak ada orderan kosong.
func (h *Handler) hapusItem(c *gin.Context) {
	err := h.tx(c, func(tx *sql.Tx) error {
		orderID, err := h.itemMilikToko(c, tx, c.Param("id"), api.StoreID(c))
		if err != nil {
			return err
		}
		if _, err := tx.ExecContext(c, `DELETE FROM order_item WHERE id = ?`, c.Param("id")); err != nil {
			return err
		}
		_, err = tx.ExecContext(c, `DELETE FROM order_sales WHERE id = ? AND NOT EXISTS (SELECT 1 FROM order_item WHERE order_id = ?)`,
			orderID, orderID)
		return err
	})
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{"ok": true})
}

type label struct {
	Nama    string `json:"nama"`
	Mobil   string `json:"mobil"`
	Merk    string `json:"merk"`
	Barcode string `json:"barcode"`
	Jumlah  int    `json:"jumlah"`
	Rak     string `json:"rak"`
}

// terima: "Produk Sudah Sampai" -> "Input stok & Print Barcode" (PDF hal. 39-40).
// Stok baru masuk ke toko di sini; sebelum ini orderan tidak menambah stok.
func (h *Handler) terima(c *gin.Context) {
	var b struct {
		NoNota     string `json:"no_nota"`
		Pembayaran string `json:"pembayaran"`
		TempoHari  *int   `json:"tempo_hari"`
		Items      []struct {
			OrderItemID string  `json:"order_item_id"`
			Qty         int     `json:"qty"`
			HargaSatuan int64   `json:"harga_satuan"`
			Barcode     *string `json:"barcode"`
			Rak         *string `json:"rak"`
		} `json:"items"`
	}
	if !api.Bind(c, &b) {
		return
	}
	if strings.TrimSpace(b.NoNota) == "" {
		api.Error(c, api.BadRequest("Masukkan nomor nota dari sales"))
		return
	}
	if err := validPembayaran(b.Pembayaran, b.TempoHari); err != nil {
		api.Error(c, err)
		return
	}
	storeID, katalogID, orderID := api.StoreID(c), api.KatalogID(c), c.Param("id")
	mobil, err := katalog.MobilLabelMap(c, h.db, katalogID)
	if err != nil {
		api.Error(c, err)
		return
	}
	notaID := uuid.NewString()
	var labels []label
	err = h.tx(c, func(tx *sql.Tx) error {
		var salesID, status, tokoStok string
		var tglOrder time.Time
		err := tx.QueryRowContext(c, `SELECT sales_id, status, created_at, COALESCE(untuk_store_id, store_id)
			FROM order_sales WHERE id = ? AND store_id = ? FOR UPDATE`,
			orderID, storeID).Scan(&salesID, &status, &tglOrder, &tokoStok)
		if err == sql.ErrNoRows {
			return api.NotFound("Orderan tidak ditemukan")
		}
		if err != nil {
			return err
		}
		if status != "order" {
			return api.Conflict("Orderan ini sudah diterima")
		}

		hari := time.Now().Format("2006-01-02")
		var total int64
		var jatuhTempo, lunasAt any
		if b.Pembayaran == "tempo" {
			jatuhTempo = time.Now().AddDate(0, 0, *b.TempoHari).Format("2006-01-02")
		} else {
			lunasAt = time.Now()
		}
		if _, err := tx.ExecContext(c, `INSERT INTO nota_sales (id, store_id, order_id, sales_id, no_nota, tanggal_order,
			tanggal_masuk, jatuh_tempo, total, sisa, lunas_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, 0, 0, ?)`,
			notaID, storeID, orderID, salesID, strings.TrimSpace(b.NoNota), tglOrder.Format("2006-01-02"), hari, jatuhTempo, lunasAt); err != nil {
			return err
		}

		for _, it := range b.Items {
			if it.Qty < 1 {
				continue
			}
			if it.HargaSatuan < 0 {
				return api.BadRequest("Harga satuan tidak boleh negatif")
			}
			var pmID, produkID, nama, merk string
			var rakMerk sql.NullString
			err := tx.QueryRowContext(c, `
				SELECT pm.id, p.id, np.nama, m.nama, pm.rak
				FROM order_item oi
				JOIN order_sales o ON o.id = oi.order_id
				JOIN sales sa ON sa.id = o.sales_id
				JOIN produk_merk pm ON pm.id = oi.produk_merk_id
				JOIN produk p ON p.id = pm.produk_id
				JOIN nama_produk np ON np.id = p.nama_produk_id
				JOIN merk m ON m.id = pm.merk_id
				WHERE oi.id = ? AND oi.order_id = ?`, it.OrderItemID, orderID).Scan(&pmID, &produkID, &nama, &merk, &rakMerk)
			if err == sql.ErrNoRows {
				return api.BadRequest("Barang tidak ada di orderan ini")
			}
			if err != nil {
				return err
			}
			barcode := strings.TrimSpace(deref(it.Barcode))
			if barcode == "" {
				if barcode, err = katalog.SusunBarcode(c, tx, katalogID, pmID, &salesID); err != nil {
					return err
				}
			}
			rak := strings.ToUpper(strings.TrimSpace(deref(it.Rak)))
			if rak == "" && rakMerk.Valid {
				rak = rakMerk.String
			}
			var rakVal any
			if rak != "" {
				rakVal = rak
			}
			if _, err := tx.ExecContext(c, `
				INSERT INTO stok_masuk (id, store_id, produk_merk_id, sales_id, harga_modal, jumlah, sisa, tanggal_masuk, barcode, rak, nota_sales_id)
				VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
				uuid.NewString(), tokoStok, pmID, salesID, it.HargaSatuan, it.Qty, it.Qty, hari, barcode, rakVal, notaID); err != nil {
				return err
			}
			if rak != "" && !rakMerk.Valid {
				if _, err := tx.ExecContext(c, `UPDATE produk_merk SET rak = ? WHERE id = ?`, rak, pmID); err != nil {
					return err
				}
			}
			total += int64(it.Qty) * it.HargaSatuan
			labels = append(labels, label{Nama: nama, Mobil: mobil[produkID], Merk: merk, Barcode: barcode, Jumlah: it.Qty, Rak: rak})
		}
		if len(labels) == 0 {
			return api.BadRequest("Belum ada barang yang ditandai sudah datang")
		}

		sisa := total
		if b.Pembayaran == "cash" {
			sisa = 0
			if total > 0 {
				if _, err := tx.ExecContext(c, `INSERT INTO nota_sales_bayar (id, nota_sales_id, jumlah, metode, user_id) VALUES (?, ?, ?, 'cash', ?)`,
					uuid.NewString(), notaID, total, api.UserID(c)); err != nil {
					return err
				}
			}
		}
		if _, err := tx.ExecContext(c, `UPDATE nota_sales SET total = ?, sisa = ? WHERE id = ?`, total, sisa, notaID); err != nil {
			return err
		}
		_, err = tx.ExecContext(c, `UPDATE order_sales SET status = 'sampai', sampai_at = NOW() WHERE id = ?`, orderID)
		return err
	})
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{"nota_sales_id": notaID, "label": labels})
}

func deref(s *string) string {
	if s == nil {
		return ""
	}
	return *s
}
