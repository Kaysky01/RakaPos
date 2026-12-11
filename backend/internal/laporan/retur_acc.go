package laporan

import (
	"database/sql"
	"errors"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/rakapos/backend/internal/api"
)

// ---- Retur dari layar penjualan: harus di-ACC kasir (PDF hal. 3–4) ----
//
// Layar penjualan mengirim permintaan retur; permintaan tampil di kartu komputer pengirim di layar kasir
// sebagai "RETUR BARANG". Enter = retur dijalankan (stok kembali, uang dikembalikan / potong bon),
// Cancel = ditolak. Retur dari Pembukuan (admin) tetap langsung tanpa ACC.

func kosongNil(s string) any {
	if s == "" {
		return nil
	}
	return s
}

var errBatalkanCek = errors.New("cek retur selesai")

type mintaReturBody struct {
	returCustomerBody
	Terminal string `json:"terminal"`
}

// mintaRetur menyimpan permintaan retur. Isi permintaan dicek dengan menjalankan retur di transaksi yang
// lalu dibatalkan, jadi aturan (jumlah, bon belum lunas) sama persis dengan saat kasir meng-ACC.
func (h *Handler) mintaRetur(c *gin.Context) {
	var b mintaReturBody
	if !api.Bind(c, &b) {
		return
	}
	if b.Metode != "cash" && b.Metode != "transfer" && b.Metode != "bon" {
		api.Error(c, api.BadRequest("Pilih metode: Cash, Transfer, atau Customer belum bayar (bon)"))
		return
	}
	if len(b.Items) == 0 {
		api.Error(c, api.BadRequest("Ceklis barang yang diretur"))
		return
	}
	storeID, userID := api.StoreID(c), api.UserID(c)
	var total int64
	err := h.tx(c, func(tx *sql.Tx) error {
		for _, it := range b.Items {
			if it.Qty < 1 {
				return api.BadRequest("Jumlah retur minimal 1")
			}
			nilai, err := returSatu(c, tx, storeID, returOleh{user: userID}, b.Metode, it.PenjualanItemID, it.Qty)
			if err != nil {
				return err
			}
			total += nilai
		}
		return errBatalkanCek
	})
	if err != nil && !errors.Is(err, errBatalkanCek) {
		api.Error(c, err)
		return
	}

	id := uuid.NewString()
	err = h.tx(c, func(tx *sql.Tx) error {
		if _, err := tx.ExecContext(c, `INSERT INTO retur_permintaan (id, store_id, terminal, metode, total, user_id)
			VALUES (?, ?, ?, ?, ?, ?)`, id, storeID, kosongNil(strings.TrimSpace(b.Terminal)), b.Metode, total, userID); err != nil {
			return err
		}
		for _, it := range b.Items {
			if _, err := tx.ExecContext(c, `INSERT INTO retur_permintaan_item (permintaan_id, penjualan_item_id, qty)
				VALUES (?, ?, ?) ON DUPLICATE KEY UPDATE qty = qty + VALUES(qty)`, id, it.PenjualanItemID, it.Qty); err != nil {
				return err
			}
		}
		return nil
	})
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{"id": id, "total": total, "status": "menunggu"})
}

// statusMintaRetur: layar penjualan menanyakan apakah permintaannya sudah di-ACC / ditolak kasir.
func (h *Handler) statusMintaRetur(c *gin.Context) {
	var status string
	var alasan sql.NullString
	var total int64
	err := h.db.QueryRowContext(c, `SELECT status, alasan, total FROM retur_permintaan WHERE id = ? AND store_id = ?`,
		c.Param("id"), api.StoreID(c)).Scan(&status, &alasan, &total)
	if err == sql.ErrNoRows {
		api.Error(c, api.NotFound("Permintaan retur tidak ditemukan"))
		return
	}
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{"id": c.Param("id"), "status": status, "alasan": ns(alasan), "total": total})
}

// listReturKasir: permintaan retur yang menunggu ACC, lengkap dengan barangnya.
func (h *Handler) listReturKasir(c *gin.Context) {
	rows, err := h.db.QueryContext(c, `
		SELECT rp.id, rp.terminal, rp.metode, rp.total, rp.created_at, u.nama
		FROM retur_permintaan rp JOIN users u ON u.id = rp.user_id
		WHERE rp.store_id = ? AND rp.status = 'menunggu' ORDER BY rp.created_at`, api.StoreID(c))
	if err != nil {
		api.Error(c, err)
		return
	}
	out := []gin.H{}
	byID := map[string]gin.H{}
	var ids []any
	for rows.Next() {
		var id, metode, karyawan string
		var terminal sql.NullString
		var total int64
		var waktu time.Time
		if err := rows.Scan(&id, &terminal, &metode, &total, &waktu, &karyawan); err != nil {
			rows.Close()
			api.Error(c, err)
			return
		}
		r := gin.H{"id": id, "jenis": "retur", "terminal": ns(terminal), "metode": metode, "total": total,
			"waktu": waktu.Format(time.RFC3339), "karyawan": karyawan, "customer": "", "no_nota": "", "items": []gin.H{}}
		out = append(out, r)
		byID[id] = r
		ids = append(ids, id)
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		api.Error(c, err)
		return
	}
	if len(ids) > 0 {
		items, err := h.db.QueryContext(c, `
			SELECT i.permintaan_id, pi.nama_produk, pi.mobil, pi.merk, i.qty, pi.harga_satuan, pj.no_nota, COALESCE(cu.nama, 'Reguler')
			FROM retur_permintaan_item i
			JOIN penjualan_item pi ON pi.id = i.penjualan_item_id
			JOIN penjualan pj ON pj.id = pi.penjualan_id
			LEFT JOIN customer cu ON cu.id = pj.customer_id
			WHERE i.permintaan_id IN (?`+strings.Repeat(", ?", len(ids)-1)+`) ORDER BY pi.nama_produk`, ids...)
		if err != nil {
			api.Error(c, err)
			return
		}
		defer items.Close()
		for items.Next() {
			var pid, nama, mobil, merk, nota, customer string
			var qty int
			var harga int64
			if err := items.Scan(&pid, &nama, &mobil, &merk, &qty, &harga, &nota, &customer); err != nil {
				api.Error(c, err)
				return
			}
			r := byID[pid]
			r["items"] = append(r["items"].([]gin.H), gin.H{"nama": nama, "mobil": mobil, "merk": merk, "qty": qty,
				"harga_satuan": harga, "total": int64(qty) * harga, "no_nota": nota})
			// Satu permintaan bisa dari beberapa nota / customer: tampilkan semuanya, dipisah koma.
			r["customer"] = gabungUnik(r["customer"].(string), customer)
			r["no_nota"] = gabungUnik(r["no_nota"].(string), nota)
		}
		if err := items.Err(); err != nil {
			api.Error(c, err)
			return
		}
	}
	api.OK(c, out)
}

func gabungUnik(daftar, baru string) string {
	if daftar == "" {
		return baru
	}
	for _, s := range strings.Split(daftar, ", ") {
		if s == baru {
			return daftar
		}
	}
	return daftar + ", " + baru
}

// ambilPermintaan mengunci permintaan yang masih menunggu.
func ambilPermintaan(c *gin.Context, tx *sql.Tx) (metode, user string, err error) {
	var status string
	err = tx.QueryRowContext(c, `SELECT status, metode, user_id FROM retur_permintaan WHERE id = ? AND store_id = ? FOR UPDATE`,
		c.Param("id"), api.StoreID(c)).Scan(&status, &metode, &user)
	if err == sql.ErrNoRows {
		return "", "", api.NotFound("Permintaan retur tidak ditemukan")
	}
	if err != nil {
		return "", "", err
	}
	if status != "menunggu" {
		return "", "", api.Conflict("Permintaan retur sudah " + status)
	}
	return metode, user, nil
}

// setujuiRetur (Enter di kasir): retur dijalankan atas nama staf penjualan yang memintanya, kasir tercatat.
func (h *Handler) setujuiRetur(c *gin.Context) {
	storeID, id := api.StoreID(c), c.Param("id")
	var total int64
	var metode string
	err := h.tx(c, func(tx *sql.Tx) error {
		m, user, err := ambilPermintaan(c, tx)
		if err != nil {
			return err
		}
		metode = m
		rows, err := tx.QueryContext(c, `SELECT penjualan_item_id, qty FROM retur_permintaan_item WHERE permintaan_id = ?`, id)
		if err != nil {
			return err
		}
		type baris struct {
			item string
			qty  int
		}
		var daftar []baris
		for rows.Next() {
			var b baris
			if err := rows.Scan(&b.item, &b.qty); err != nil {
				rows.Close()
				return err
			}
			daftar = append(daftar, b)
		}
		rows.Close()
		if err := rows.Err(); err != nil {
			return err
		}
		oleh := returOleh{user: user, kasir: api.UserID(c), permintaan: id}
		for _, b := range daftar {
			nilai, err := returSatu(c, tx, storeID, oleh, metode, b.item, b.qty)
			if err != nil {
				return err
			}
			total += nilai
		}
		_, err = tx.ExecContext(c, `UPDATE retur_permintaan SET status = 'disetujui', total = ?, kasir_id = ?, diputus_at = NOW()
			WHERE id = ?`, total, api.UserID(c), id)
		return err
	})
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{"id": id, "status": "disetujui", "total": total, "metode": metode})
}

// tolakRetur (Cancel di kasir): tidak ada yang berubah selain status permintaan.
func (h *Handler) tolakRetur(c *gin.Context) {
	var b struct {
		Alasan string `json:"alasan"`
	}
	if !api.Bind(c, &b) {
		return
	}
	id := c.Param("id")
	err := h.tx(c, func(tx *sql.Tx) error {
		if _, _, err := ambilPermintaan(c, tx); err != nil {
			return err
		}
		_, err := tx.ExecContext(c, `UPDATE retur_permintaan SET status = 'ditolak', alasan = ?, kasir_id = ?, diputus_at = NOW()
			WHERE id = ?`, kosongNil(strings.TrimSpace(b.Alasan)), api.UserID(c), id)
		return err
	})
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{"id": id, "status": "ditolak"})
}
