package penjualan

import (
	"database/sql"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/rakapos/backend/internal/api"
)

// daftarCustomer: popup Daftar Customer (Laporan & Pembukuan). Berbeda dengan GET /customer (pencarian di
// layar penjualan, maks 50), ini memuat semua customer toko beserta toko & tanggal terdaftar dan sisa hutangnya.
func (h *Handler) daftarCustomer(c *gin.Context) {
	query := `
		SELECT cu.id, cu.nama, cu.no_member, cu.alamat, cu.telp, cu.catatan, cu.kategori, s.nama, cu.created_at,
		       (SELECT COALESCE(SUM(pj.sisa_hutang), 0) FROM penjualan pj
		        WHERE pj.customer_id = cu.id AND pj.deleted_at IS NULL AND pj.status = 'bon')
		FROM customer cu JOIN stores s ON s.id = cu.store_id
		WHERE cu.store_id IN (` + api.TokoPelangganSQL + `) AND cu.deleted_at IS NULL`
	args := []any{api.StoreID(c)}
	if q := strings.TrimSpace(c.Query("q")); q != "" {
		like := "%" + q + "%"
		query += ` AND (cu.nama LIKE ? OR cu.no_member LIKE ? OR cu.telp LIKE ? OR cu.alamat LIKE ?)`
		args = append(args, like, like, like, like)
	}
	rows, err := h.db.QueryContext(c, query+` ORDER BY cu.nama`, args...)
	if err != nil {
		api.Error(c, err)
		return
	}
	defer rows.Close()
	out := []gin.H{}
	for rows.Next() {
		var id, nama, member, kategori, toko string
		var alamat, telp, catatan sql.NullString
		var dibuat time.Time
		var hutang int64
		if err := rows.Scan(&id, &nama, &member, &alamat, &telp, &catatan, &kategori, &toko, &dibuat, &hutang); err != nil {
			api.Error(c, err)
			return
		}
		out = append(out, gin.H{"id": id, "nama": nama, "no_member": member,
			"alamat": nullStr(alamat), "telp": nullStr(telp), "catatan": nullStr(catatan), "kategori": kategori,
			"toko": toko, "terdaftar": dibuat.Format("2006-01-02"), "sisa_hutang": hutang})
	}
	if err := rows.Err(); err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, out)
}

func (h *Handler) editCustomer(c *gin.Context) {
	var b customerBody
	if !api.Bind(c, &b) {
		return
	}
	nama := strings.TrimSpace(b.Nama)
	if nama == "" {
		api.Error(c, api.BadRequest("Nama customer wajib diisi"))
		return
	}
	// Kategori kosong (aplikasi versi lama) = tidak diubah.
	var kategori any
	if strings.TrimSpace(b.Kategori) != "" {
		k, err := kategoriCustomer(b.Kategori)
		if err != nil {
			api.Error(c, err)
			return
		}
		kategori = k
	}
	res, err := h.db.ExecContext(c, `
		UPDATE customer SET nama = ?, alamat = ?, telp = ?, catatan = ?, kategori = COALESCE(?, kategori)
		WHERE id = ? AND store_id IN (`+api.TokoPelangganSQL+`) AND deleted_at IS NULL`,
		nama, trimOrNil(b.Alamat), trimOrNil(b.Telp), trimOrNil(b.Catatan), kategori, c.Param("id"), api.StoreID(c))
	if err != nil {
		api.Error(c, err)
		return
	}
	if n, _ := res.RowsAffected(); n == 0 {
		// RowsAffected 0 juga terjadi kalau isinya tidak berubah; cek apakah customernya memang ada.
		var ada bool
		if err := h.db.QueryRowContext(c, `SELECT EXISTS (SELECT 1 FROM customer WHERE id = ? AND store_id IN `+
			`(`+api.TokoPelangganSQL+`) AND deleted_at IS NULL)`,
			c.Param("id"), api.StoreID(c)).Scan(&ada); err != nil {
			api.Error(c, err)
			return
		}
		if !ada {
			api.Error(c, api.NotFound("Customer tidak ditemukan"))
			return
		}
	}
	api.OK(c, nil)
}

// hapusCustomer: soft delete supaya nota lama tetap menampilkan namanya. Customer yang masih punya
// hutang tidak boleh dihapus, karena hutangnya akan hilang dari menu Hutang Customer.
func (h *Handler) hapusCustomer(c *gin.Context) {
	var hutang int64
	if err := h.db.QueryRowContext(c, `
		SELECT COALESCE(SUM(sisa_hutang), 0) FROM penjualan
		WHERE customer_id = ? AND deleted_at IS NULL AND status = 'bon'`,
		c.Param("id")).Scan(&hutang); err != nil {
		api.Error(c, err)
		return
	}
	if hutang > 0 {
		api.Error(c, api.Conflict("Customer masih punya hutang, lunasi dulu di menu Hutang Customer"))
		return
	}
	res, err := h.db.ExecContext(c, `UPDATE customer SET deleted_at = NOW() WHERE id = ? AND store_id IN `+
		`(`+api.TokoPelangganSQL+`) AND deleted_at IS NULL`,
		c.Param("id"), api.StoreID(c))
	if err != nil {
		api.Error(c, err)
		return
	}
	if n, _ := res.RowsAffected(); n == 0 {
		api.Error(c, api.NotFound("Customer tidak ditemukan"))
		return
	}
	api.OK(c, nil)
}

// hargaTerakhirCustomer: harga satuan barang yang sama yang pernah dibeli customer ini (maks. 3 terbaru per barang),
// untuk popup Harga Satuan di layar penjualan. Query ?pm=id1,id2,... (produk_merk_id).
func (h *Handler) hargaTerakhirCustomer(c *gin.Context) {
	out := map[string][]gin.H{}
	var ids []any
	for _, id := range strings.Split(c.Query("pm"), ",") {
		if id = strings.TrimSpace(id); id != "" && len(ids) < 200 {
			ids = append(ids, id)
		}
	}
	if len(ids) == 0 {
		api.OK(c, out)
		return
	}
	args := append([]any{c.Param("id")}, ids...)
	rows, err := h.db.QueryContext(c, `
		SELECT pi.produk_merk_id, pi.harga_satuan, pi.qty, pj.created_at
		FROM penjualan_item pi
		JOIN penjualan pj ON pj.id = pi.penjualan_id
		WHERE pj.customer_id = ? AND pj.deleted_at IS NULL AND pj.status IN ('lunas', 'bon') AND pi.deleted_at IS NULL
		  AND pi.produk_merk_id IN (?`+strings.Repeat(", ?", len(ids)-1)+`)
		ORDER BY pj.created_at DESC`, args...)
	if err != nil {
		api.Error(c, err)
		return
	}
	defer rows.Close()
	for rows.Next() {
		var pm string
		var harga int64
		var qty int
		var waktu time.Time
		if err := rows.Scan(&pm, &harga, &qty, &waktu); err != nil {
			api.Error(c, err)
			return
		}
		if len(out[pm]) < 3 {
			out[pm] = append(out[pm], gin.H{"harga": harga, "qty": qty, "tanggal": waktu.Format("2006-01-02")})
		}
	}
	if err := rows.Err(); err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, out)
}
