package laporan

import (
	"context"
	"database/sql"
	"fmt"
	"sort"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/rakapos/backend/internal/api"
)

// ---- Retur Barang Customer (popup di Pembukuan) ----
//
// Retur tidak mengubah nota asal: dicatat di retur_customer, lalu Laporan/Pembukuan mengurangkannya
// (pendapatan, saldo kas, produk terjual). Stok dikembalikan ke batch asal penjualan.

// returSudah: jumlah yang sudah pernah diretur per item penjualan.
const returSudah = `(SELECT COALESCE(SUM(r.qty), 0) FROM retur_customer r WHERE r.penjualan_item_id = pi.id)`

// cariReturCustomer: barang terjual yang masih bisa diretur. q mencocokkan barcode, nama barang, mobil, merk,
// no nota, atau nama customer.
func (h *Handler) cariReturCustomer(c *gin.Context) {
	query := `
		SELECT pi.id, pi.nama_produk, pi.mobil, pi.merk, pi.harga_satuan, COALESCE(pi.barcode, ''), pj.created_at,
		       pi.qty, ` + returSudah + `, pj.no_nota, COALESCE(cu.nama, 'Reguler'), pj.metode, pj.sisa_hutang
		FROM penjualan pj FORCE INDEX (idx_penjualan_waktu)
		STRAIGHT_JOIN penjualan_item pi ON pi.penjualan_id = pj.id
		LEFT JOIN customer cu ON cu.id = pj.customer_id
		WHERE pj.store_id = ? AND pj.deleted_at IS NULL AND pj.status IN ('lunas', 'bon') AND pi.deleted_at IS NULL
		  AND pi.qty > ` + returSudah
	args := []any{api.StoreID(c)}
	if q := strings.TrimSpace(c.Query("q")); q != "" {
		like := "%" + q + "%"
		query += ` AND (pi.barcode LIKE ? OR pi.nama_produk LIKE ? OR pi.mobil LIKE ? OR pi.merk LIKE ?
			OR pj.no_nota LIKE ? OR cu.nama LIKE ?)`
		args = append(args, like, like, like, like, like, like)
	}
	// Urut hanya per waktu supaya MySQL membaca nota dari yang terbaru lewat index dan berhenti di 100 baris
	// (dengan urutan kedua di SQL, seluruh riwayat penjualan dibaca & diurutkan dulu). Nama barang diurut di Go.
	rows, err := h.db.QueryContext(c, query+` ORDER BY pj.created_at DESC LIMIT 100`, args...)
	if err != nil {
		api.Error(c, err)
		return
	}
	defer rows.Close()
	out := []gin.H{}
	for rows.Next() {
		var id, nama, mobil, merk, barcode, noNota, customer, metode string
		var harga, sisaHutang int64
		var waktu time.Time
		var qty, sudah int
		if err := rows.Scan(&id, &nama, &mobil, &merk, &harga, &barcode, &waktu, &qty, &sudah,
			&noNota, &customer, &metode, &sisaHutang); err != nil {
			api.Error(c, err)
			return
		}
		out = append(out, gin.H{
			"penjualan_item_id": id, "nama": nama, "mobil": mobil, "merk": merk, "harga_satuan": harga,
			"barcode": barcode, "waktu": waktu.Format(time.RFC3339), "qty": qty, "sudah_retur": sudah,
			"bisa_retur": qty - sudah, "no_nota": noNota, "customer": customer, "metode_nota": metode,
			"sisa_hutang": sisaHutang,
		})
	}
	if err := rows.Err(); err != nil {
		api.Error(c, err)
		return
	}
	sort.SliceStable(out, func(i, j int) bool {
		wi, wj := out[i]["waktu"].(string), out[j]["waktu"].(string)
		if wi != wj {
			return wi > wj
		}
		return out[i]["nama"].(string) < out[j]["nama"].(string)
	})
	api.OK(c, out)
}

type returCustomerBody struct {
	Metode string `json:"metode"`
	Items  []struct {
		PenjualanItemID string `json:"penjualan_item_id"`
		Qty             int    `json:"qty"`
	} `json:"items"`
}

// returCustomer: cash/transfer = uang dikembalikan ke customer (saldo kas berkurang);
// bon = memotong sisa hutang nota asal, hanya untuk nota bon yang belum lunas.
func (h *Handler) returCustomer(c *gin.Context) {
	var b returCustomerBody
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
		return nil
	})
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{"total": total})
}

// returOleh: siapa yang meretur. user = staf yang melayani retur; kasir & permintaan diisi kalau retur
// berasal dari permintaan layar penjualan yang di-ACC kasir.
type returOleh struct {
	user, kasir, permintaan string
}

func returSatu(ctx context.Context, tx *sql.Tx, storeID string, oleh returOleh, metode, itemID string, qty int) (int64, error) {
	var notaID, nama, mobil, merk, metodeNota string
	var pmID sql.NullString
	var qtyJual int
	var harga, modalItem, sisaHutang int64
	// FOR UPDATE mengunci baris nota dan item: dua retur bersamaan untuk nota yang sama berjalan bergantian.
	err := tx.QueryRowContext(ctx, `
		SELECT pj.id, pj.metode, pj.sisa_hutang, pi.produk_merk_id, pi.nama_produk, pi.mobil, pi.merk,
		       pi.qty, pi.harga_satuan, pi.modal_total
		FROM penjualan_item pi JOIN penjualan pj ON pj.id = pi.penjualan_id
		WHERE pi.id = ? AND pj.store_id = ? AND pj.deleted_at IS NULL AND pj.status IN ('lunas', 'bon')
		  AND pi.deleted_at IS NULL
		FOR UPDATE`, itemID, storeID).
		Scan(&notaID, &metodeNota, &sisaHutang, &pmID, &nama, &mobil, &merk, &qtyJual, &harga, &modalItem)
	if err == sql.ErrNoRows {
		return 0, api.NotFound("Barang transaksi yang diretur tidak ditemukan")
	}
	if err != nil {
		return 0, err
	}
	var sudah int
	if err := tx.QueryRowContext(ctx, `SELECT COALESCE(SUM(qty), 0) FROM retur_customer WHERE penjualan_item_id = ?`,
		itemID).Scan(&sudah); err != nil {
		return 0, err
	}
	// Jumlah yang sedang menunggu ACC kasir (permintaan lain) ikut dihitung supaya tidak diretur dua kali.
	var tunggu int
	if err := tx.QueryRowContext(ctx, `SELECT COALESCE(SUM(i.qty), 0) FROM retur_permintaan_item i
		JOIN retur_permintaan p ON p.id = i.permintaan_id
		WHERE i.penjualan_item_id = ? AND p.status = 'menunggu' AND p.id <> ?`, itemID, oleh.permintaan).Scan(&tunggu); err != nil {
		return 0, err
	}
	if bisa := qtyJual - sudah - tunggu; qty > bisa {
		if tunggu > 0 {
			return 0, api.BadRequest(fmt.Sprintf("Retur %s %s melebihi jumlah yang bisa diretur (%d; %d menunggu ACC kasir)",
				nama, merk, max(bisa, 0), tunggu))
		}
		return 0, api.BadRequest(fmt.Sprintf("Retur %s %s melebihi jumlah yang bisa diretur (%d)", nama, merk, bisa))
	}
	nilai := int64(qty) * harga

	if metode == "bon" {
		if metodeNota != "bon" || sisaHutang == 0 {
			return 0, api.BadRequest(fmt.Sprintf("Nota %s %s bukan bon yang belum lunas; pilih Cash atau Transfer", nama, merk))
		}
		if nilai > sisaHutang {
			return 0, api.BadRequest(fmt.Sprintf("Nilai retur %s %s melebihi sisa hutang nota (%d)", nama, merk, sisaHutang))
		}
		if _, err := tx.ExecContext(ctx, `UPDATE penjualan SET sisa_hutang = sisa_hutang - ? WHERE id = ?`, nilai, notaID); err != nil {
			return 0, err
		}
	}

	modal, err := kembalikanStok(ctx, tx, itemID, sudah, qty)
	if err != nil {
		return 0, err
	}
	if modal < 0 && qtyJual > 0 { // item tanpa catatan batch: modal dibagi rata
		modal = modalItem * int64(qty) / int64(qtyJual)
	}
	_, err = tx.ExecContext(ctx, `
		INSERT INTO retur_customer (id, store_id, penjualan_id, penjualan_item_id, produk_merk_id, nama_produk, mobil, merk,
		                            qty, harga_satuan, total, modal_total, metode, user_id, kasir_id, permintaan_id)
		VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
		uuid.NewString(), storeID, notaID, itemID, ns(pmID), nama, mobil, merk, qty, harga, nilai, modal, metode, oleh.user,
		kosongNil(oleh.kasir), kosongNil(oleh.permintaan))
	return nilai, err
}

// kembalikanStok mengembalikan qty unit ke batch asal penjualan. Retur memakai urutan kebalikan FIFO
// (batch yang terakhir terpakai dikembalikan dulu); unit yang sudah diretur sebelumnya dilewati.
// Kembalian: modal unit yang diretur, atau -1 kalau item tidak punya catatan batch sama sekali.
func kembalikanStok(ctx context.Context, tx *sql.Tx, itemID string, sudah, qty int) (int64, error) {
	rows, err := tx.QueryContext(ctx, `
		SELECT pis.stok_masuk_id, pis.qty, pis.harga_modal
		FROM penjualan_item_stok pis LEFT JOIN stok_masuk s ON s.id = pis.stok_masuk_id
		WHERE pis.item_id = ?
		ORDER BY s.tanggal_masuk IS NULL, s.tanggal_masuk DESC, s.created_at DESC`, itemID)
	if err != nil {
		return 0, err
	}
	type pakai struct {
		batch sql.NullString
		qty   int
		modal int64
	}
	var daftar []pakai
	for rows.Next() {
		var p pakai
		if err := rows.Scan(&p.batch, &p.qty, &p.modal); err != nil {
			rows.Close()
			return 0, err
		}
		daftar = append(daftar, p)
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return 0, err
	}
	if len(daftar) == 0 {
		return -1, nil
	}

	lewati, butuh := sudah, qty
	var modal int64
	for _, p := range daftar {
		if butuh == 0 {
			break
		}
		ada := p.qty
		if lewati > 0 {
			l := min(lewati, ada)
			lewati -= l
			ada -= l
		}
		q := min(ada, butuh)
		if q == 0 {
			continue
		}
		modal += int64(q) * p.modal
		butuh -= q
		// Batch yang sudah dihapus (NULL) tidak bisa menampung stok kembali; modal tetap dihitung.
		if p.batch.Valid {
			if _, err := tx.ExecContext(ctx, `UPDATE stok_masuk SET sisa = sisa + ? WHERE id = ?`, q, p.batch.String); err != nil {
				return 0, err
			}
		}
	}
	return modal, nil
}

// ---- Hutang Customer ----

// hutangAwal: hutang saat nota dibuat (total dikurangi uang muka).
const hutangAwal = `(pj.total - LEAST(pj.bayar, pj.total))`

func (h *Handler) listHutang(c *gin.Context) {
	query := `
		SELECT pj.id, pj.no_nota, pj.jatuh_tempo, COALESCE(cu.nama, 'Reguler'), cu.telp, ` + hutangAwal + `, pj.sisa_hutang,
		       pj.created_at,
		       (SELECT COALESCE(SUM(pi.qty), 0) FROM penjualan_item pi WHERE pi.penjualan_id = pj.id AND pi.deleted_at IS NULL)
		FROM penjualan pj
		LEFT JOIN customer cu ON cu.id = pj.customer_id
		WHERE pj.store_id = ? AND pj.deleted_at IS NULL AND pj.status = 'bon' AND pj.sisa_hutang > 0`
	args := []any{api.StoreID(c)}
	if q := strings.TrimSpace(c.Query("q")); q != "" {
		like := "%" + q + "%"
		query += ` AND (cu.nama LIKE ? OR cu.no_member LIKE ? OR cu.telp LIKE ? OR pj.no_nota LIKE ?)`
		args = append(args, like, like, like, like)
	}
	rows, err := h.db.QueryContext(c, query+` ORDER BY pj.jatuh_tempo IS NULL, pj.jatuh_tempo, pj.created_at`, args...)
	if err != nil {
		api.Error(c, err)
		return
	}
	defer rows.Close()
	out := []gin.H{}
	var jumlah int64
	hariIni := time.Now().Format("2006-01-02")
	for rows.Next() {
		var id, noNota, customer string
		var telp sql.NullString
		var jt sql.NullTime
		var total, sisa int64
		var waktu time.Time
		var barang int
		if err := rows.Scan(&id, &noNota, &jt, &customer, &telp, &total, &sisa, &waktu, &barang); err != nil {
			api.Error(c, err)
			return
		}
		jumlah += sisa
		out = append(out, gin.H{
			"id": id, "no_nota": noNota, "jatuh_tempo": tglNull(jt), "customer": customer, "telp": ns(telp),
			"total_hutang": total, "sisa_hutang": sisa, "waktu": waktu.Format(time.RFC3339), "jumlah_barang": barang,
			"lewat_tempo": jt.Valid && jt.Time.Format("2006-01-02") < hariIni,
		})
	}
	if err := rows.Err(); err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{"nota": out, "jumlah_hutang": jumlah})
}

// detailHutang: isi popup Bayar Hutang — barang di nota, retur, dan riwayat pembayaran.
func (h *Handler) detailHutang(c *gin.Context) {
	storeID, id := api.StoreID(c), c.Param("id")
	var noNota, customer, metode string
	var jt sql.NullTime
	var total, sisa int64
	var waktu time.Time
	err := h.db.QueryRowContext(c, `
		SELECT pj.no_nota, COALESCE(cu.nama, 'Reguler'), pj.metode, pj.jatuh_tempo, `+hutangAwal+`, pj.sisa_hutang, pj.created_at
		FROM penjualan pj LEFT JOIN customer cu ON cu.id = pj.customer_id
		WHERE pj.id = ? AND pj.store_id = ? AND pj.deleted_at IS NULL AND pj.status = 'bon'`, id, storeID).
		Scan(&noNota, &customer, &metode, &jt, &total, &sisa, &waktu)
	if err == sql.ErrNoRows {
		api.Error(c, api.NotFound("Nota bon tidak ditemukan"))
		return
	}
	if err != nil {
		api.Error(c, err)
		return
	}

	items := []gin.H{}
	rows, err := h.db.QueryContext(c, `
		SELECT pi.nama_produk, pi.mobil, pi.merk, pi.harga_satuan, pi.qty, COALESCE(pi.barcode, ''),
		       (SELECT COALESCE(SUM(r.qty), 0) FROM retur_customer r WHERE r.penjualan_item_id = pi.id)
		FROM penjualan_item pi WHERE pi.penjualan_id = ? AND pi.deleted_at IS NULL ORDER BY pi.nama_produk`, id)
	if err != nil {
		api.Error(c, err)
		return
	}
	for rows.Next() {
		var nama, mobil, merk, barcode string
		var harga int64
		var qty, retur int
		if err := rows.Scan(&nama, &mobil, &merk, &harga, &qty, &barcode, &retur); err != nil {
			rows.Close()
			api.Error(c, err)
			return
		}
		items = append(items, gin.H{"nama": nama, "mobil": mobil, "merk": merk, "harga_satuan": harga,
			"qty": qty, "barcode": barcode, "retur": retur})
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		api.Error(c, err)
		return
	}

	riwayat := []gin.H{}
	rows, err = h.db.QueryContext(c, `
		SELECT b.jumlah, b.metode, u.nama, b.created_at FROM bayar_bon b JOIN users u ON u.id = b.user_id
		WHERE b.penjualan_id = ? ORDER BY b.created_at`, id)
	if err != nil {
		api.Error(c, err)
		return
	}
	defer rows.Close()
	for rows.Next() {
		var jumlah int64
		var m, kasir string
		var t time.Time
		if err := rows.Scan(&jumlah, &m, &kasir, &t); err != nil {
			api.Error(c, err)
			return
		}
		riwayat = append(riwayat, gin.H{"jumlah": jumlah, "metode": m, "kasir": kasir, "waktu": t.Format(time.RFC3339)})
	}
	if err := rows.Err(); err != nil {
		api.Error(c, err)
		return
	}

	api.OK(c, gin.H{
		"id": id, "no_nota": noNota, "customer": customer, "tanggal_bon": waktu.Format("2006-01-02"),
		"jatuh_tempo": tglNull(jt), "total_hutang": total, "sisa_hutang": sisa,
		"items": items, "pembayaran": riwayat,
	})
}

// bayarHutang: uang masuk ke saldo kas hari ini (cash/rekening) dan memotong sisa hutang nota.
func (h *Handler) bayarHutang(c *gin.Context) {
	var b struct {
		Jumlah int64  `json:"jumlah"`
		Metode string `json:"metode"`
		// Terminal: komputer penjualan yang mencatat; pembayaran masuk antrian kasir di kotak komputer itu.
		Terminal *string `json:"terminal"`
	}
	if !api.Bind(c, &b) {
		return
	}
	if err := metodeKas(b.Metode); err != nil {
		api.Error(c, err)
		return
	}
	if b.Jumlah <= 0 {
		api.Error(c, api.BadRequest("Jumlah bayar harus lebih dari 0"))
		return
	}
	storeID, id := api.StoreID(c), c.Param("id")
	var sisa int64
	err := h.tx(c, func(tx *sql.Tx) error {
		err := tx.QueryRowContext(c, `
			SELECT sisa_hutang FROM penjualan
			WHERE id = ? AND store_id = ? AND deleted_at IS NULL AND status = 'bon' FOR UPDATE`, id, storeID).Scan(&sisa)
		if err == sql.ErrNoRows {
			return api.NotFound("Nota bon tidak ditemukan")
		}
		if err != nil {
			return err
		}
		if sisa == 0 {
			return api.BadRequest("Hutang nota ini sudah lunas")
		}
		if b.Jumlah > sisa {
			return api.BadRequest(fmt.Sprintf("Jumlah bayar melebihi sisa hutang (%d)", sisa))
		}
		if _, err := tx.ExecContext(c, `UPDATE penjualan SET sisa_hutang = sisa_hutang - ? WHERE id = ?`, b.Jumlah, id); err != nil {
			return err
		}
		sisa -= b.Jumlah
		// dicetak_at NULL: menunggu Enter di kasir (GET /kasir/bayar-bon), lalu ditandai selesai.
		var terminal any
		if b.Terminal != nil && strings.TrimSpace(*b.Terminal) != "" {
			terminal = strings.TrimSpace(*b.Terminal)
		}
		_, err = tx.ExecContext(c, `
			INSERT INTO bayar_bon (id, store_id, penjualan_id, jumlah, metode, user_id, terminal, sisa_sesudah)
			VALUES (?, ?, ?, ?, ?, ?, ?, ?)`,
			uuid.NewString(), storeID, id, b.Jumlah, b.Metode, api.UserID(c), terminal, sisa)
		return err
	})
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{"sisa_hutang": sisa})
}

// listBayarBon: pembayaran hutang customer dalam rentang waktu (tabel di Pembukuan).
func (h *Handler) listBayarBon(ctx context.Context, storeID string, dari, sampai time.Time) ([]gin.H, error) {
	rows, err := h.db.QueryContext(ctx, `
		SELECT COALESCE(cu.nama, 'Reguler'), pj.no_nota, b.jumlah, pj.sisa_hutang, b.metode, u.nama, b.created_at
		FROM bayar_bon b
		JOIN penjualan pj ON pj.id = b.penjualan_id
		LEFT JOIN customer cu ON cu.id = pj.customer_id
		JOIN users u ON u.id = b.user_id
		WHERE b.store_id = ? AND b.created_at >= ? AND b.created_at < ? ORDER BY b.created_at`, storeID, dari, sampai)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []gin.H{}
	for rows.Next() {
		var customer, noNota, metode, kasir string
		var jumlah, sisa int64
		var t time.Time
		if err := rows.Scan(&customer, &noNota, &jumlah, &sisa, &metode, &kasir, &t); err != nil {
			return nil, err
		}
		out = append(out, gin.H{"customer": customer, "no_nota": noNota, "jumlah": jumlah, "sisa_hutang": sisa,
			"metode": metode, "kasir": kasir, "waktu": t.Format(time.RFC3339)})
	}
	return out, rows.Err()
}

// cetakBon (aplikasi kasir versi lama): struk pembayaran bon yang belum dicetak, langsung ditandai milik pemanggil
// Bayar bon dari penjualan baru (ada terminal) tidak diambil di sini: harus lewat antrian + Enter di kasir.
// (cetak_token) supaya dua komputer kasir tidak mencetak struk yang sama. Hanya 1 hari terakhir.
func (h *Handler) cetakBon(c *gin.Context) {
	storeID, token := api.StoreID(c), uuid.NewString()
	res, err := h.db.ExecContext(c, `
		UPDATE bayar_bon SET dicetak_at = NOW(), cetak_token = ?
		WHERE store_id = ? AND dicetak_at IS NULL AND terminal IS NULL
		  AND created_at >= NOW() - INTERVAL 1 DAY`, token, storeID)
	if err != nil {
		api.Error(c, err)
		return
	}
	if n, _ := res.RowsAffected(); n == 0 {
		api.OK(c, []gin.H{})
		return
	}
	out, err := h.strukBon(c, `b.cetak_token = ?`, storeID, token)
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, out)
}

// antrianBayarBon: bayar bon dari layar penjualan yang menunggu Enter di kasir (tampil di kotak komputernya).
func (h *Handler) antrianBayarBon(c *gin.Context) {
	out, err := h.strukBon(c, `b.dicetak_at IS NULL AND b.created_at >= NOW() - INTERVAL 1 DAY`, api.StoreID(c))
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, out)
}

// selesaiBayarBon: Enter di kasir. Hanya sekali (dua komputer kasir tidak memproses / mencetak yang sama).
func (h *Handler) selesaiBayarBon(c *gin.Context) {
	res, err := h.db.ExecContext(c, `
		UPDATE bayar_bon SET dicetak_at = NOW(), cetak_token = ?
		WHERE id = ? AND store_id = ? AND dicetak_at IS NULL`, uuid.NewString(), c.Param("id"), api.StoreID(c))
	if err != nil {
		api.Error(c, err)
		return
	}
	if n, _ := res.RowsAffected(); n == 0 {
		api.Fail(c, 409, "Pembayaran bon ini sudah diproses kasir lain")
		return
	}
	api.OK(c, gin.H{"ok": true})
}

// strukBon: data struk bayar bon (customer, nota bon, DP, jumlah, sisa, barang) untuk kasir.
func (h *Handler) strukBon(c *gin.Context, where string, storeID string, args ...any) ([]gin.H, error) {
	rows, err := h.db.QueryContext(c, `
		SELECT b.id, b.penjualan_id, pj.no_nota, COALESCE(cu.nama, 'Reguler'), pj.created_at, pj.total, pj.bayar,
		       COALESCE(b.sisa_sesudah, pj.sisa_hutang), b.jumlah, b.metode, u.nama, b.created_at, b.terminal
		FROM bayar_bon b
		JOIN penjualan pj ON pj.id = b.penjualan_id
		LEFT JOIN customer cu ON cu.id = pj.customer_id
		JOIN users u ON u.id = b.user_id
		WHERE b.store_id = ? AND `+where+`
		ORDER BY b.created_at`, append([]any{storeID}, args...)...)
	if err != nil {
		return nil, err
	}
	type struk struct {
		data  gin.H
		pjID  string
		items []gin.H
	}
	var list []*struk
	for rows.Next() {
		var id, pjID, noNota, customer, metode, petugas string
		var tglBon, waktu time.Time
		var total, dp, sisa, jumlah int64
		var terminal sql.NullString
		if err := rows.Scan(&id, &pjID, &noNota, &customer, &tglBon, &total, &dp, &sisa, &jumlah, &metode, &petugas,
			&waktu, &terminal); err != nil {
			rows.Close()
			return nil, err
		}
		var term any
		if terminal.Valid {
			term = terminal.String
		}
		list = append(list, &struk{pjID: pjID, items: []gin.H{}, data: gin.H{
			"id": id, "jenis": "bayar_bon", "no_nota": noNota, "customer": customer,
			"tanggal_bon": tglBon.Format(time.RFC3339), "total": total, "dp": dp, "sisa_hutang": sisa,
			"jumlah": jumlah, "metode": metode, "karyawan": petugas, "waktu": waktu.Format(time.RFC3339), "terminal": term,
		}})
	}
	err = rows.Err()
	rows.Close()
	if err != nil {
		return nil, err
	}
	out := make([]gin.H, 0, len(list))
	for _, s := range list {
		itemRows, err := h.db.QueryContext(c, `
			SELECT nama_produk, merk, qty, harga_satuan, total FROM penjualan_item
			WHERE penjualan_id = ? AND deleted_at IS NULL ORDER BY nama_produk`, s.pjID)
		if err != nil {
			return nil, err
		}
		for itemRows.Next() {
			var nama, merk string
			var qty int
			var harga, total int64
			if err := itemRows.Scan(&nama, &merk, &qty, &harga, &total); err != nil {
				itemRows.Close()
				return nil, err
			}
			s.items = append(s.items, gin.H{"nama": nama, "merk": merk, "qty": qty, "harga_satuan": harga, "total": total})
		}
		itemRows.Close()
		s.data["items"] = s.items
		out = append(out, s.data)
	}
	return out, nil
}
