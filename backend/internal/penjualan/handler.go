package penjualan

import (
	"context"
	"crypto/rand"
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"math/big"
	"strings"
	"sync"

	"github.com/gin-gonic/gin"
	"github.com/go-sql-driver/mysql"
	"github.com/google/uuid"
	"github.com/rakapos/backend/internal/api"
	"github.com/rakapos/backend/internal/katalog"
)

type Handler struct {
	db       *sql.DB
	mu       sync.Mutex
	tampilan map[string]json.RawMessage
}

func NewHandler(db *sql.DB) *Handler {
	return &Handler{db: db, tampilan: map[string]json.RawMessage{}}
}

func (h *Handler) Register(r gin.IRouter) {
	r.GET("/customer", h.listCustomer)
	r.POST("/customer", h.tambahCustomer)
	r.GET("/customer/daftar", h.daftarCustomer)
	r.PUT("/customer/:id", h.editCustomer)
	r.DELETE("/customer/:id", h.hapusCustomer)

	r.GET("/penjualan/cari", h.cariItem)
	r.GET("/penjualan/barcode/:kode", h.barcodeItem)
	r.POST("/penjualan", h.simpanPenjualan)
	r.POST("/penjualan/kirim", h.kirimKeKasir)
	r.GET("/penjualan/:id", h.getNota)

	r.GET("/kasir/antrian", h.antrian)
	r.POST("/kasir/:id/bayar", h.bayarKasir)
	r.POST("/kasir/:id/batal", h.batalKasir)

	r.GET("/tampilan/:terminal", h.getTampilan)
	r.PUT("/tampilan/:terminal", h.putTampilan)
	r.GET("/toko", h.getToko)
	r.PUT("/toko", h.putToko)
	r.PUT("/toko/komputer", h.putKomputer)
	r.PUT("/toko/penjualan", h.putSettingPenjualan)
	r.GET("/toko/logo", h.getLogo)
	r.PUT("/toko/logo", h.putLogo)
	r.DELETE("/toko/logo", h.hapusLogo)
	r.GET("/iklan", h.listIklan)
	r.GET("/iklan/:id", h.getIklan)
	r.POST("/iklan", h.tambahIklan)
	r.DELETE("/iklan/:id", h.hapusIklan)
	r.GET("/pengeluaran", h.listPengeluaran)
	r.POST("/pengeluaran", h.tambahPengeluaran)

	r.GET("/karyawan/poin", h.poinKaryawan)
	r.PUT("/karyawan/poin", h.putPoinSetting)
	r.GET("/karyawan/poin/saya", h.poinSaya)
	r.GET("/poin/setting", h.getPoinSistem)
	r.PUT("/poin/setting", h.putPoinSistem)
	r.POST("/poin/perhitungan", h.simpanPerhitungan)
	r.DELETE("/poin/perhitungan/:id", h.hapusPerhitungan)
	r.PUT("/karyawan/:id/gaji", h.putGaji)

	r.GET("/transaksi", h.listTransaksi)
	r.DELETE("/transaksi/:id", h.hapusNota)
	r.DELETE("/transaksi/item/:id", h.hapusItem)
	r.GET("/recycle-bin", h.listSampah)
	r.POST("/recycle-bin/:id/pulihkan", h.pulihkanSampah)
	r.DELETE("/recycle-bin/:id", h.hapusSampah)
}

func (h *Handler) listCustomer(c *gin.Context) {
	query := `SELECT id, nama, no_member, alamat, telp, catatan, kategori FROM customer WHERE store_id IN (` + api.TokoPelangganSQL + `) AND deleted_at IS NULL`
	args := []any{api.StoreID(c)}
	if q := strings.TrimSpace(c.Query("q")); q != "" {
		like := "%" + q + "%"
		query += ` AND (nama LIKE ? OR no_member LIKE ? OR telp LIKE ?)`
		args = append(args, like, like, like)
	}
	rows, err := h.db.QueryContext(c, query+` ORDER BY nama LIMIT 50`, args...)
	if err != nil {
		api.Error(c, err)
		return
	}
	defer rows.Close()
	out := []gin.H{}
	for rows.Next() {
		var id, nama, member, kategori string
		var alamat, telp, catatan sql.NullString
		if err := rows.Scan(&id, &nama, &member, &alamat, &telp, &catatan, &kategori); err != nil {
			api.Error(c, err)
			return
		}
		out = append(out, gin.H{"id": id, "nama": nama, "no_member": member,
			"alamat": nullStr(alamat), "telp": nullStr(telp), "catatan": nullStr(catatan), "kategori": kategori})
	}
	if err := rows.Err(); err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, out)
}

type customerBody struct {
	Nama     string  `json:"nama"`
	Alamat   *string `json:"alamat"`
	Telp     *string `json:"telp"`
	Catatan  *string `json:"catatan"`
	Kategori string  `json:"kategori"`
}

// kategoriCustomer: umum (bawaan), bengkel, atau toko.
func kategoriCustomer(k string) (string, error) {
	switch k = strings.ToLower(strings.TrimSpace(k)); k {
	case "":
		return "umum", nil
	case "umum", "bengkel", "toko":
		return k, nil
	}
	return "", api.BadRequest("Kategori customer harus umum, bengkel, atau toko")
}

func (h *Handler) tambahCustomer(c *gin.Context) {
	var b customerBody
	if !api.Bind(c, &b) {
		return
	}
	nama := strings.TrimSpace(b.Nama)
	if nama == "" {
		api.Error(c, api.BadRequest("Nama customer wajib diisi"))
		return
	}
	kategori, err := kategoriCustomer(b.Kategori)
	if err != nil {
		api.Error(c, err)
		return
	}
	id := uuid.NewString()
	for coba := 0; ; coba++ {
		n, _ := rand.Int(rand.Reader, big.NewInt(900000))
		member := fmt.Sprintf("%06d", n.Int64()+100000)
		// Pelanggan gabung regional: no member juga harus unik di toko lain se-regional.
		var dipakai bool
		if err := h.db.QueryRowContext(c, `SELECT EXISTS (SELECT 1 FROM customer WHERE no_member = ? AND store_id IN `+
			`(`+api.TokoPelangganSQL+`))`, member, api.StoreID(c)).Scan(&dipakai); err != nil {
			api.Error(c, err)
			return
		}
		if dipakai && coba < 20 {
			continue
		}
		_, err := h.db.ExecContext(c, `
			INSERT INTO customer (id, store_id, nama, no_member, alamat, telp, catatan, kategori) VALUES (?, ?, ?, ?, ?, ?, ?, ?)`,
			id, api.StoreID(c), nama, member, trimOrNil(b.Alamat), trimOrNil(b.Telp), trimOrNil(b.Catatan), kategori)
		var me *mysql.MySQLError
		if errors.As(err, &me) && me.Number == 1062 && coba < 5 {
			continue
		}
		if err != nil {
			api.Error(c, err)
			return
		}
		api.OK(c, gin.H{"id": id, "nama": nama, "no_member": member,
			"alamat": trimOrNil(b.Alamat), "telp": trimOrNil(b.Telp), "catatan": trimOrNil(b.Catatan), "kategori": kategori})
		return
	}
}

// itemJualSQL: satu baris per produk_merk dari katalog bersama; stok dan batch acuan hanya milik toko ini.
// Batch acuan (barcode) = FIFO berikutnya yang masih ada sisa, kalau habis pakai batch terakhir.
// Modal yang ditampilkan = modal acuan menurut Setting Harga Modal (katalog/modal.go), sama dengan di Setting Harga.
// Barang dipilih & dibatasi (LIMIT) dulu di subquery x, baru stok/batch dihitung untuk barang yang tampil saja;
// kalau dibalik, stok seluruh katalog ikut dihitung di setiap ketikan pencarian.
const itemJualSQL = `
	SELECT y.id, y.produk_id, y.nama, y.merk, y.kode, y.stok, y.harga_pasaran, y.harga_pasaran_tanggal,
	       y.harga_bengkel, y.rak, y.note,
	       b.barcode, %[3]s, mb.tanggal_masuk
	FROM (
		SELECT x.*,
		       (SELECT COALESCE(SUM(s.sisa), 0) FROM stok_masuk s WHERE s.produk_merk_id = x.id AND s.store_id = ?) AS stok,
		       COALESCE(
		         (SELECT s.id FROM stok_masuk s WHERE s.produk_merk_id = x.id AND s.store_id = ? AND s.sisa > 0
		          ORDER BY s.tanggal_masuk, s.created_at LIMIT 1),
		         (SELECT s.id FROM stok_masuk s WHERE s.produk_merk_id = x.id AND s.store_id = ?
		          ORDER BY s.tanggal_masuk DESC, s.created_at DESC LIMIT 1)) AS batch_id,
		       (SELECT s.id FROM stok_masuk s WHERE s.produk_merk_id = x.id AND s.store_id = ?
		        ORDER BY %[4]s LIMIT 1) AS modal_batch_id,
		       (SELECT MAX(s.created_at) FROM stok_masuk s WHERE s.produk_merk_id = x.id AND s.store_id = ?) AS terakhir
		FROM (
			SELECT pm.id, p.id AS produk_id, np.nama, m.nama AS merk, CONCAT(np.kode_barcode, m.kode_barcode) AS kode,
			       pm.harga_pasaran, pm.harga_pasaran_tanggal, pm.harga_bengkel, pm.rak, p.note,
			       pm.modal_naik_persen, pm.modal_naik_at
			FROM produk_merk pm
			JOIN produk p ON p.id = pm.produk_id
			JOIN nama_produk np ON np.id = p.nama_produk_id
			JOIN merk m ON m.id = pm.merk_id
			WHERE p.store_id = ? %[1]s
			ORDER BY np.nama, m.nama
			LIMIT %[2]d
		) x
	) y
	LEFT JOIN stok_masuk b ON b.id = y.batch_id
	LEFT JOIN stok_masuk mb ON mb.id = y.modal_batch_id
	ORDER BY y.nama, y.merk`

func (h *Handler) itemJual(ctx context.Context, storeID, tokoID, where string, limit int, args ...any) ([]gin.H, error) {
	setModal, err := katalog.LoadSettingModal(ctx, h.db, storeID)
	if err != nil {
		return nil, err
	}
	modal := katalog.ModalNaik("mb.harga_modal", "y.terakhir", "y")
	rows, err := h.db.QueryContext(ctx, fmt.Sprintf(itemJualSQL, where, limit, modal, setModal.ModalUrutan()),
		append([]any{tokoID, tokoID, tokoID, tokoID, tokoID, storeID}, args...)...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	kode, err := katalog.LoadKodeModal(ctx, h.db, storeID)
	if err != nil {
		return nil, err
	}
	aturan, err := katalog.LoadAturan(ctx, h.db, storeID)
	if err != nil {
		return nil, err
	}

	out := []gin.H{}
	var ids, produkIDs []string
	for rows.Next() {
		var id, produkID, nama, merk, kodeBarang string
		var stok int
		var harga, bengkel int64
		var hargaTgl, modalTgl sql.NullTime
		var barcode, rak, note sql.NullString
		var modal sql.NullInt64
		if err := rows.Scan(&id, &produkID, &nama, &merk, &kodeBarang, &stok, &harga, &hargaTgl,
			&bengkel, &rak, &note, &barcode, &modal, &modalTgl); err != nil {
			return nil, err
		}
		bc := kodeBarang
		if barcode.Valid {
			bc = barcode.String
		}
		var modalKode any
		if modal.Valid {
			modalKode = kode.Encode(modal.Int64, id)
		}
		out = append(out, gin.H{
			"produk_merk_id": id, "nama": nama, "barcode": bc, "barcode_nota": katalog.BarcodeNota(bc, aturan), "merk": merk,
			"stok": stok, "harga_pasaran": harga, "harga_pasaran_tanggal": tanggalOrNil(hargaTgl),
			"modal_kode": modalKode, "modal_tanggal": tanggalOrNil(modalTgl),
			"harga_bengkel": bengkel, "rak": nullStr(rak), "note": nullStr(note),
		})
		ids = append(ids, id)
		produkIDs = append(produkIDs, produkID)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	rows.Close()
	mobil, err := katalog.MobilTeksByProduk(ctx, h.db, produkIDs)
	if err != nil {
		return nil, err
	}
	for i, pid := range produkIDs {
		out[i]["mobil"] = mobil[pid]
	}
	// Harga per mobil: acuan harga jual kasir selain harga pasaran.
	hargaMobil, err := katalog.HargaMobilByIDs(ctx, h.db, ids)
	if err != nil {
		return nil, err
	}
	for i, id := range ids {
		hm := hargaMobil[id]
		if hm == nil {
			hm = []katalog.HargaMobil{}
		}
		out[i]["harga_mobil"] = hm
	}
	// Harga tambahan bernama (Bengkel / Grosir / Oper toko ...).
	hargaLain, err := katalog.HargaLainByIDs(ctx, h.db, ids)
	if err != nil {
		return nil, err
	}
	for i, id := range ids {
		hl := hargaLain[id]
		if hl == nil {
			hl = []katalog.HargaLain{}
		}
		out[i]["harga_lain"] = hl
	}
	return out, nil
}

func (h *Handler) cariItem(c *gin.Context) {
	where, args := "", []any{}
	if q := strings.TrimSpace(c.Query("q")); q != "" {
		like := "%" + q + "%"
		where = `AND (np.nama LIKE ? OR np.kata_kunci LIKE ? OR m.nama LIKE ? OR pm.sku LIKE ?
			OR CONCAT(np.kode_barcode, m.kode_barcode) LIKE ?
			OR EXISTS (SELECT 1 FROM produk_mobil pmo JOIN mobil mo ON mo.id = pmo.mobil_id
			           WHERE pmo.produk_id = p.id AND (mo.nama LIKE ? OR mo.nama_layar LIKE ?))
			OR EXISTS (SELECT 1 FROM stok_masuk s WHERE s.produk_merk_id = pm.id AND s.barcode LIKE ?))`
		args = []any{like, like, like, like, like, like, like, like}
	}
	items, err := h.itemJual(c, api.KatalogID(c), api.StoreID(c), where, 50, args...)
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, items)
}

func (h *Handler) barcodeItem(c *gin.Context) {
	kode := strings.TrimSpace(c.Param("kode"))
	// Barcode label lengkap (11) atau bagian yang tercetak di nota (produk+mobil+merk) sama-sama dikenali.
	awalan := strings.NewReplacer(`\`, `\\`, `%`, `\%`, `_`, `\_`).Replace(kode) + "%"
	items, err := h.itemJual(c, api.KatalogID(c), api.StoreID(c), `AND (pm.sku = ? OR CONCAT(np.kode_barcode, m.kode_barcode) = ?
		OR EXISTS (SELECT 1 FROM stok_masuk s WHERE s.produk_merk_id = pm.id AND s.barcode = ?)
		OR (CHAR_LENGTH(?) >= 5 AND EXISTS (SELECT 1 FROM stok_masuk s WHERE s.produk_merk_id = pm.id AND s.barcode LIKE ?)))`,
		1, kode, kode, kode, kode, awalan)
	if err != nil {
		api.Error(c, err)
		return
	}
	if len(items) == 0 {
		api.Error(c, api.NotFound("Barang tidak ditemukan"))
		return
	}
	api.OK(c, items[0])
}

func nullStr(v sql.NullString) *string {
	if !v.Valid {
		return nil
	}
	return &v.String
}

func tanggalOrNil(v sql.NullTime) any {
	if !v.Valid {
		return nil
	}
	return v.Time.Format("2006-01-02")
}

func trimOrNil(s *string) any {
	if s == nil || strings.TrimSpace(*s) == "" {
		return nil
	}
	return strings.TrimSpace(*s)
}
