package order

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"net/http"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/go-sql-driver/mysql"
	"github.com/google/uuid"

	"github.com/rakapos/backend/internal/api"
	"github.com/rakapos/backend/internal/katalog"
)

// Antar Toko: surat kirim stok dari toko pusat ke cabang satu regional (cabang ke cabang tidak boleh).
// Kirim: stok pusat langsung berkurang per batch (FIFO). Terima: cabang dapat batch baru dengan modal,
// barcode, dan sales yang sama, jadi laba & FIFO di cabang tetap benar. Batal: stok kembali ke batch asal.

func (h *Handler) RegisterAntarToko(r gin.IRouter) {
	r.GET("/antar-toko/tujuan", h.tujuanKirim)
	r.GET("/antar-toko", h.listKirim)
	r.GET("/antar-toko/:id", h.detailKirim)
	r.POST("/antar-toko", h.kirim)
	r.POST("/antar-toko/:id/terima", h.terimaKirim)
	r.POST("/antar-toko/:id/batal", h.batalKirim)
	r.GET("/semua-toko/kiriman", h.semuaKiriman)
}

// semuaKiriman: halaman Semua Toko (pemilik) — kiriman antar toko di seluruh toko, yang belum diterima dulu.
func (h *Handler) semuaKiriman(c *gin.Context) {
	rows, err := h.db.QueryContext(c, kolomKirim+` ORDER BY k.status <> 'dikirim', k.created_at DESC LIMIT 100`)
	if err != nil {
		api.Error(c, err)
		return
	}
	defer rows.Close()
	out := []kirimJSON{}
	for rows.Next() {
		k, err := scanKirim(c, rows)
		if err != nil {
			api.Error(c, err)
			return
		}
		out = append(out, k)
	}
	if err := rows.Err(); err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, out)
}

type queryRower interface {
	QueryRowContext(ctx context.Context, query string, args ...any) *sql.Row
}

// CabangTujuan memastikan toko aktif adalah pusat dan id adalah cabang aktif di regional yang sama.
func CabangTujuan(c *gin.Context, db queryRower, id string) error {
	if api.TipeToko(c) != "pusat" {
		return &api.Err{Status: http.StatusForbidden, Pesan: "Hanya toko pusat yang bisa mengirim / mengorder untuk cabang"}
	}
	var n int
	if err := db.QueryRowContext(c, `
		SELECT COUNT(*) FROM stores WHERE id = ? AND tipe = 'cabang' AND aktif = 1 AND id IN (`+api.TokoKelompokSQL+`)`,
		id, api.KatalogID(c)).Scan(&n); err != nil {
		return err
	}
	if n == 0 {
		return api.BadRequest("Toko tujuan harus cabang aktif dari pusat ini")
	}
	return nil
}

// tujuanKirim: cabang aktif satu regional (kosong kalau toko ini bukan pusat). Dipakai Antar Toko & Order Produk.
func (h *Handler) tujuanKirim(c *gin.Context) {
	out := []gin.H{}
	if api.TipeToko(c) != "pusat" {
		api.OK(c, out)
		return
	}
	rows, err := h.db.QueryContext(c, `
		SELECT id, nama FROM stores WHERE tipe = 'cabang' AND aktif = 1 AND id IN (`+api.TokoKelompokSQL+`) ORDER BY nama`,
		api.KatalogID(c))
	if err != nil {
		api.Error(c, err)
		return
	}
	defer rows.Close()
	for rows.Next() {
		var id, nama string
		if err := rows.Scan(&id, &nama); err != nil {
			api.Error(c, err)
			return
		}
		out = append(out, gin.H{"id": id, "nama": nama})
	}
	if err := rows.Err(); err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, out)
}

type kirimJSON struct {
	ID          string  `json:"id"`
	NoKirim     string  `json:"no_kirim"`
	Status      string  `json:"status"`
	Catatan     string  `json:"catatan"`
	DariID      string  `json:"dari_id"`
	Dari        string  `json:"dari"`
	KeID        string  `json:"ke_id"`
	Ke          string  `json:"ke"`
	Arah        string  `json:"arah"` // keluar | masuk (dilihat dari toko aktif)
	Tanggal     string  `json:"tanggal"`
	Selesai     *string `json:"selesai"`
	Dibuat      string  `json:"dibuat_oleh"`
	Penerima    string  `json:"diterima_oleh"`
	JumlahJenis int     `json:"jumlah_jenis"`
	JumlahKirim int     `json:"jumlah_kirim"`
	JumlahTerim int     `json:"jumlah_terima"`
	NilaiModal  int64   `json:"nilai_modal"`
}

const kolomKirim = `
	SELECT k.id, k.no_kirim, k.status, COALESCE(k.catatan, ''), k.dari_store_id, d.nama, k.ke_store_id, ke.nama,
	       k.created_at, k.selesai_at, COALESCE(ub.nama, ''), COALESCE(ut.nama, ''),
	       (SELECT COUNT(DISTINCT i.produk_merk_id) FROM kirim_toko_item i WHERE i.kirim_id = k.id),
	       (SELECT COALESCE(SUM(i.qty), 0) FROM kirim_toko_item i WHERE i.kirim_id = k.id),
	       (SELECT COALESCE(SUM(i.qty_terima), 0) FROM kirim_toko_item i WHERE i.kirim_id = k.id),
	       (SELECT COALESCE(SUM(i.qty * i.harga_modal), 0) FROM kirim_toko_item i WHERE i.kirim_id = k.id)
	FROM kirim_toko k
	JOIN stores d ON d.id = k.dari_store_id
	JOIN stores ke ON ke.id = k.ke_store_id
	LEFT JOIN users ub ON ub.id = k.dibuat_oleh
	LEFT JOIN users ut ON ut.id = k.diterima_oleh`

func scanKirim(c *gin.Context, sc interface{ Scan(...any) error }) (kirimJSON, error) {
	var k kirimJSON
	var dibuat time.Time
	var selesai sql.NullTime
	err := sc.Scan(&k.ID, &k.NoKirim, &k.Status, &k.Catatan, &k.DariID, &k.Dari, &k.KeID, &k.Ke, &dibuat, &selesai,
		&k.Dibuat, &k.Penerima, &k.JumlahJenis, &k.JumlahKirim, &k.JumlahTerim, &k.NilaiModal)
	if err != nil {
		return k, err
	}
	k.Tanggal = dibuat.Format("2006-01-02 15:04")
	if selesai.Valid {
		s := selesai.Time.Format("2006-01-02 15:04")
		k.Selesai = &s
	}
	k.Arah = "masuk"
	if k.DariID == api.StoreID(c) {
		k.Arah = "keluar"
	}
	return k, nil
}

// listKirim: surat kirim yang melibatkan toko aktif. ?arah=keluar|masuk, ?status=dikirim|diterima|batal.
func (h *Handler) listKirim(c *gin.Context) {
	toko := api.StoreID(c)
	where, args := ` WHERE (k.dari_store_id = ? OR k.ke_store_id = ?)`, []any{toko, toko}
	switch c.Query("arah") {
	case "keluar":
		where, args = ` WHERE k.dari_store_id = ?`, []any{toko}
	case "masuk":
		where, args = ` WHERE k.ke_store_id = ?`, []any{toko}
	}
	if s := c.Query("status"); s == "dikirim" || s == "diterima" || s == "batal" {
		where += ` AND k.status = ?`
		args = append(args, s)
	}
	rows, err := h.db.QueryContext(c, kolomKirim+where+` ORDER BY k.status <> 'dikirim', k.created_at DESC LIMIT 300`, args...)
	if err != nil {
		api.Error(c, err)
		return
	}
	defer rows.Close()
	out := []kirimJSON{}
	for rows.Next() {
		k, err := scanKirim(c, rows)
		if err != nil {
			api.Error(c, err)
			return
		}
		out = append(out, k)
	}
	if err := rows.Err(); err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, out)
}

type kirimItemJSON struct {
	ID          string `json:"id"`
	ProdukMerk  string `json:"produk_merk_id"`
	Nama        string `json:"nama"`
	Mobil       string `json:"mobil"`
	Merk        string `json:"merk"`
	Barcode     string `json:"barcode"`
	HargaModal  int64  `json:"harga_modal"`
	Qty         int    `json:"qty"`
	QtyTerima   *int   `json:"qty_terima"`
	TanggalAsal string `json:"tanggal_masuk"`
}

func (h *Handler) detailKirim(c *gin.Context) {
	toko := api.StoreID(c)
	k, err := scanKirim(c, h.db.QueryRowContext(c, kolomKirim+` WHERE k.id = ? AND (k.dari_store_id = ? OR k.ke_store_id = ?)`,
		c.Param("id"), toko, toko))
	if err != nil {
		api.Error(c, err)
		return
	}
	rows, err := h.db.QueryContext(c, `
		SELECT i.id, i.produk_merk_id, np.nama, m.nama, i.barcode, i.harga_modal, i.qty, i.qty_terima, i.tanggal_masuk
		FROM kirim_toko_item i
		JOIN produk_merk pm ON pm.id = i.produk_merk_id
		JOIN produk p ON p.id = pm.produk_id
		JOIN nama_produk np ON np.id = p.nama_produk_id
		JOIN merk m ON m.id = pm.merk_id
		WHERE i.kirim_id = ? ORDER BY np.nama, m.nama, i.tanggal_masuk`, k.ID)
	if err != nil {
		api.Error(c, err)
		return
	}
	defer rows.Close()
	items := []kirimItemJSON{}
	var pmIDs []string
	for rows.Next() {
		var it kirimItemJSON
		var terima sql.NullInt64
		var tgl time.Time
		if err := rows.Scan(&it.ID, &it.ProdukMerk, &it.Nama, &it.Merk, &it.Barcode, &it.HargaModal, &it.Qty, &terima, &tgl); err != nil {
			api.Error(c, err)
			return
		}
		if terima.Valid {
			v := int(terima.Int64)
			it.QtyTerima = &v
		}
		it.TanggalAsal = tgl.Format("2006-01-02")
		items = append(items, it)
		pmIDs = append(pmIDs, it.ProdukMerk)
	}
	if err := rows.Err(); err != nil {
		api.Error(c, err)
		return
	}
	mobil, err := katalog.MobilTeksByProdukMerk(c, h.db, pmIDs)
	if err != nil {
		api.Error(c, err)
		return
	}
	for i := range items {
		items[i].Mobil = mobil[items[i].ProdukMerk]
	}
	api.OK(c, gin.H{"kirim": k, "items": items})
}

// kirim: buat surat kirim dari toko aktif (pusat) ke cabang; stok diambil FIFO per batch.
func (h *Handler) kirim(c *gin.Context) {
	var b struct {
		KeStoreID string `json:"ke_store_id"`
		Catatan   string `json:"catatan"`
		Items     []struct {
			ProdukMerkID string `json:"produk_merk_id"`
			Qty          int    `json:"qty"`
		} `json:"items"`
	}
	if !api.Bind(c, &b) {
		return
	}
	if len(b.Items) == 0 {
		api.Error(c, api.BadRequest("Belum ada barang yang dikirim"))
		return
	}
	if err := CabangTujuan(c, h.db, b.KeStoreID); err != nil {
		api.Error(c, err)
		return
	}
	dari, id := api.StoreID(c), uuid.NewString()
	var no string
	err := h.tx(c, func(tx *sql.Tx) error {
		var err error
		if no, err = nomorKirim(c, tx); err != nil {
			return err
		}
		catatan := strings.TrimSpace(b.Catatan)
		var catatanVal any
		if catatan != "" {
			catatanVal = catatan
		}
		if _, err := tx.ExecContext(c, `
			INSERT INTO kirim_toko (id, no_kirim, dari_store_id, ke_store_id, catatan, dibuat_oleh) VALUES (?, ?, ?, ?, ?, ?)`,
			id, no, dari, b.KeStoreID, catatanVal, api.UserID(c)); err != nil {
			return err
		}
		sudah := map[string]bool{}
		for _, it := range b.Items {
			if it.Qty < 1 {
				return api.BadRequest("Jumlah kirim minimal 1")
			}
			if sudah[it.ProdukMerkID] {
				return api.BadRequest("Barang yang sama tercantum dua kali, gabungkan jumlahnya")
			}
			sudah[it.ProdukMerkID] = true
			if err := ambilFIFO(c, tx, dari, id, it.ProdukMerkID, it.Qty, api.KatalogID(c)); err != nil {
				return err
			}
		}
		return nil
	})
	if err != nil {
		var me *mysql.MySQLError
		if errors.As(err, &me) && me.Number == 1062 {
			err = api.Conflict("Nomor surat kirim bentrok (dua kiriman bersamaan), coba kirim lagi")
		}
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{"id": id, "no_kirim": no})
}

// ambilFIFO mengurangi stok batch tertua dulu dan mencatat satu baris surat kirim per batch.
func ambilFIFO(c *gin.Context, tx *sql.Tx, toko, kirimID, pmID string, qty int, katalogID string) error {
	var nama string
	err := tx.QueryRowContext(c, `
		SELECT CONCAT(np.nama, ' ', m.nama) FROM produk_merk pm
		JOIN produk p ON p.id = pm.produk_id JOIN nama_produk np ON np.id = p.nama_produk_id JOIN merk m ON m.id = pm.merk_id
		WHERE pm.id = ? AND p.store_id = ?`, pmID, katalogID).Scan(&nama)
	if errors.Is(err, sql.ErrNoRows) {
		return api.BadRequest("Barang tidak ditemukan di katalog")
	}
	if err != nil {
		return err
	}
	rows, err := tx.QueryContext(c, `
		SELECT id, sisa, harga_modal, barcode, sales_id, tanggal_masuk FROM stok_masuk
		WHERE store_id = ? AND produk_merk_id = ? AND sisa > 0
		ORDER BY tanggal_masuk, created_at FOR UPDATE`, toko, pmID)
	if err != nil {
		return err
	}
	type batch struct {
		id, barcode string
		sisa        int
		modal       int64
		sales       sql.NullString
		tgl         time.Time
	}
	var bs []batch
	total := 0
	for rows.Next() {
		var b batch
		if err := rows.Scan(&b.id, &b.sisa, &b.modal, &b.barcode, &b.sales, &b.tgl); err != nil {
			rows.Close()
			return err
		}
		bs = append(bs, b)
		total += b.sisa
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return err
	}
	if total < qty {
		return api.BadRequest(fmt.Sprintf("Stok %s di toko ini tinggal %d, tidak cukup untuk dikirim %d", nama, total, qty))
	}
	sisa := qty
	for _, b := range bs {
		if sisa == 0 {
			break
		}
		ambil := min(sisa, b.sisa)
		sisa -= ambil
		if _, err := tx.ExecContext(c, `UPDATE stok_masuk SET sisa = sisa - ? WHERE id = ?`, ambil, b.id); err != nil {
			return err
		}
		var sales any
		if b.sales.Valid {
			sales = b.sales.String
		}
		if _, err := tx.ExecContext(c, `
			INSERT INTO kirim_toko_item (id, kirim_id, produk_merk_id, stok_asal_id, sales_id, harga_modal, barcode, tanggal_masuk, qty)
			VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)`,
			uuid.NewString(), kirimID, pmID, b.id, sales, b.modal, b.barcode, b.tgl.Format("2006-01-02"), ambil); err != nil {
			return err
		}
	}
	return nil
}

// nomorKirim: KT-YYMMDD-NNN, urut per hari.
func nomorKirim(c *gin.Context, tx *sql.Tx) (string, error) {
	hari := time.Now().Format("060102")
	var n int
	if err := tx.QueryRowContext(c, `SELECT COUNT(*) FROM kirim_toko WHERE no_kirim LIKE ?`, "KT-"+hari+"-%").Scan(&n); err != nil {
		return "", err
	}
	for i := n + 1; i < n+50; i++ {
		no := fmt.Sprintf("KT-%s-%03d", hari, i)
		var ada int
		if err := tx.QueryRowContext(c, `SELECT COUNT(*) FROM kirim_toko WHERE no_kirim = ?`, no).Scan(&ada); err != nil {
			return "", err
		}
		if ada == 0 {
			return no, nil
		}
	}
	return "KT-" + hari + "-" + strings.ToUpper(uuid.NewString()[:6]), nil
}

// terimaKirim: cabang tujuan menerima barang. items opsional [{id, qty_terima}]; yang tidak disebut = diterima penuh.
func (h *Handler) terimaKirim(c *gin.Context) {
	var b struct {
		Items []struct {
			ID        string `json:"id"`
			QtyTerima int    `json:"qty_terima"`
		} `json:"items"`
	}
	if c.Request.ContentLength != 0 && !api.Bind(c, &b) {
		return
	}
	terima := map[string]int{}
	for _, it := range b.Items {
		terima[it.ID] = it.QtyTerima
	}
	toko, id := api.StoreID(c), c.Param("id")
	err := h.tx(c, func(tx *sql.Tx) error {
		var status string
		err := tx.QueryRowContext(c, `SELECT status FROM kirim_toko WHERE id = ? AND ke_store_id = ? FOR UPDATE`, id, toko).Scan(&status)
		if errors.Is(err, sql.ErrNoRows) {
			return api.NotFound("Surat kirim untuk toko ini tidak ditemukan")
		}
		if err != nil {
			return err
		}
		if status != "dikirim" {
			return api.Conflict("Surat kirim ini sudah " + status)
		}
		rows, err := tx.QueryContext(c, `
			SELECT i.id, i.produk_merk_id, i.sales_id, i.harga_modal, i.barcode, i.qty, pm.rak
			FROM kirim_toko_item i JOIN produk_merk pm ON pm.id = i.produk_merk_id WHERE i.kirim_id = ?`, id)
		if err != nil {
			return err
		}
		type baris struct {
			id, pm, barcode string
			sales, rak      sql.NullString
			modal           int64
			qty             int
		}
		var semua []baris
		for rows.Next() {
			var r baris
			if err := rows.Scan(&r.id, &r.pm, &r.sales, &r.modal, &r.barcode, &r.qty, &r.rak); err != nil {
				rows.Close()
				return err
			}
			semua = append(semua, r)
		}
		rows.Close()
		if err := rows.Err(); err != nil {
			return err
		}
		hari := time.Now().Format("2006-01-02")
		for _, r := range semua {
			q := r.qty
			if v, ok := terima[r.id]; ok {
				q = max(0, min(v, r.qty))
			}
			var stokBaru any
			if q > 0 {
				sid := uuid.NewString()
				var sales, rak any
				if r.sales.Valid {
					sales = r.sales.String
				}
				if r.rak.Valid {
					rak = r.rak.String
				}
				if _, err := tx.ExecContext(c, `
					INSERT INTO stok_masuk (id, store_id, produk_merk_id, sales_id, harga_modal, jumlah, sisa, tanggal_masuk, barcode, rak)
					VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`, sid, toko, r.pm, sales, r.modal, q, q, hari, r.barcode, rak); err != nil {
					return err
				}
				stokBaru = sid
			}
			if _, err := tx.ExecContext(c, `UPDATE kirim_toko_item SET qty_terima = ?, stok_baru_id = ? WHERE id = ?`,
				q, stokBaru, r.id); err != nil {
				return err
			}
		}
		_, err = tx.ExecContext(c, `UPDATE kirim_toko SET status = 'diterima', diterima_oleh = ?, selesai_at = NOW() WHERE id = ?`,
			api.UserID(c), id)
		return err
	})
	if err != nil {
		api.Error(c, err)
		return
	}
	h.detailKirim(c)
}

// batalKirim: pusat membatalkan surat yang belum diterima; stok kembali ke batch asalnya
// (batch yang sudah dihapus dibuat ulang dengan modal & barcode yang sama).
func (h *Handler) batalKirim(c *gin.Context) {
	toko, id := api.StoreID(c), c.Param("id")
	err := h.tx(c, func(tx *sql.Tx) error {
		var status string
		err := tx.QueryRowContext(c, `SELECT status FROM kirim_toko WHERE id = ? AND dari_store_id = ? FOR UPDATE`, id, toko).Scan(&status)
		if errors.Is(err, sql.ErrNoRows) {
			return api.NotFound("Surat kirim dari toko ini tidak ditemukan")
		}
		if err != nil {
			return err
		}
		if status != "dikirim" {
			return api.Conflict("Surat kirim ini sudah " + status + ", tidak bisa dibatalkan")
		}
		rows, err := tx.QueryContext(c, `
			SELECT produk_merk_id, stok_asal_id, sales_id, harga_modal, barcode, tanggal_masuk, qty FROM kirim_toko_item WHERE kirim_id = ?`, id)
		if err != nil {
			return err
		}
		type baris struct {
			pm, barcode string
			asal, sales sql.NullString
			modal       int64
			tgl         time.Time
			qty         int
		}
		var semua []baris
		for rows.Next() {
			var r baris
			if err := rows.Scan(&r.pm, &r.asal, &r.sales, &r.modal, &r.barcode, &r.tgl, &r.qty); err != nil {
				rows.Close()
				return err
			}
			semua = append(semua, r)
		}
		rows.Close()
		if err := rows.Err(); err != nil {
			return err
		}
		for _, r := range semua {
			if r.asal.Valid {
				res, err := tx.ExecContext(c, `UPDATE stok_masuk SET sisa = sisa + ? WHERE id = ?`, r.qty, r.asal.String)
				if err != nil {
					return err
				}
				if n, _ := res.RowsAffected(); n > 0 {
					continue
				}
			}
			var sales any
			if r.sales.Valid {
				sales = r.sales.String
			}
			if _, err := tx.ExecContext(c, `
				INSERT INTO stok_masuk (id, store_id, produk_merk_id, sales_id, harga_modal, jumlah, sisa, tanggal_masuk, barcode)
				VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)`, uuid.NewString(), toko, r.pm, sales, r.modal, r.qty, r.qty,
				r.tgl.Format("2006-01-02"), r.barcode); err != nil {
				return err
			}
		}
		_, err = tx.ExecContext(c, `UPDATE kirim_toko SET status = 'batal', selesai_at = NOW() WHERE id = ?`, id)
		return err
	})
	if err != nil {
		api.Error(c, err)
		return
	}
	h.detailKirim(c)
}
