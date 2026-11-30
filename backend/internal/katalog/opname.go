package katalog

import (
	"context"
	"database/sql"
	"fmt"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/rakapos/backend/internal/api"
)

// Stok opname per toko: Mulai (snapshot stok sistem) → isi stok fisik (bisa disimpan bertahap) →
// Selesai (selisih diterapkan ke stok) atau Batal.

func (h *Handler) listOpname(c *gin.Context) {
	rows, err := h.db.QueryContext(c, `
		SELECT o.id, o.no_opname, o.filter_rak, o.filter_cari, o.catatan, o.status, o.dibuat_oleh, o.dibuat_at,
		       o.selesai_oleh, o.selesai_at,
		       COUNT(i.id), COUNT(i.stok_fisik),
		       COALESCE(SUM(CASE WHEN i.selisih > 0 THEN i.selisih END), 0),
		       COALESCE(SUM(CASE WHEN i.selisih < 0 THEN -i.selisih END), 0),
		       COALESCE(SUM(i.nilai_selisih), 0)
		FROM stok_opname o
		LEFT JOIN stok_opname_item i ON i.opname_id = o.id
		WHERE o.store_id = ?
		GROUP BY o.id
		ORDER BY o.dibuat_at DESC
		LIMIT 200`, api.StoreID(c))
	if err != nil {
		api.Error(c, err)
		return
	}
	defer rows.Close()
	out := []gin.H{}
	for rows.Next() {
		var id, no, status, oleh string
		var rak, cari, catatan, selesaiOleh sql.NullString
		var dibuat time.Time
		var selesai sql.NullTime
		var jumlah, dihitung, lebih, kurang int
		var nilai int64
		if err := rows.Scan(&id, &no, &rak, &cari, &catatan, &status, &oleh, &dibuat, &selesaiOleh, &selesai,
			&jumlah, &dihitung, &lebih, &kurang, &nilai); err != nil {
			api.Error(c, err)
			return
		}
		out = append(out, gin.H{
			"id": id, "no_opname": no, "filter_rak": nullStr(rak), "filter_cari": nullStr(cari), "catatan": nullStr(catatan),
			"status": status, "dibuat_oleh": oleh, "dibuat_at": dibuat.Format(time.RFC3339),
			"selesai_oleh": nullStr(selesaiOleh), "selesai_at": nullWaktu(selesai),
			"jumlah_item": jumlah, "sudah_dihitung": dihitung, "lebih": lebih, "kurang": kurang, "nilai_selisih": nilai,
		})
	}
	if err := rows.Err(); err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, out)
}

func nullWaktu(v sql.NullTime) *string {
	if !v.Valid {
		return nil
	}
	s := v.Time.Format(time.RFC3339)
	return &s
}

// mulaiOpname: daftar merk diambil dari katalog, disaring rak (rak merk atau rak batch yang masih ada stok) dan/atau
// kata pencarian. Stok sistem dicatat saat ini.
func (h *Handler) mulaiOpname(c *gin.Context) {
	var b struct {
		Rak     string `json:"rak"`
		Cari    string `json:"cari"`
		Catatan string `json:"catatan"`
	}
	if !api.Bind(c, &b) {
		return
	}
	katalogID, tokoID := api.KatalogID(c), api.StoreID(c)
	rak := strings.ToUpper(strings.TrimSpace(b.Rak))
	cari := strings.TrimSpace(b.Cari)

	where, args := "", []any{tokoID, katalogID}
	if rak != "" {
		where += ` AND (UPPER(pm.rak) = ? OR EXISTS (SELECT 1 FROM stok_masuk r
			WHERE r.produk_merk_id = pm.id AND r.store_id = ? AND r.sisa > 0 AND UPPER(r.rak) = ?))`
		args = append(args, rak, tokoID, rak)
	}
	filter, fargs := cariProduk(cari)
	where += filter
	args = append(args, fargs...)

	id := uuid.NewString()
	var jumlah int64
	err := h.tx(c, func(tx *sql.Tx) error {
		var urut int
		if err := tx.QueryRowContext(c, `SELECT COUNT(*) FROM stok_opname WHERE store_id = ? AND DATE(dibuat_at) = CURDATE()`,
			tokoID).Scan(&urut); err != nil {
			return err
		}
		no := fmt.Sprintf("OP-%s-%02d", time.Now().Format("20060102"), urut+1)
		if _, err := tx.ExecContext(c, `
			INSERT INTO stok_opname (id, store_id, no_opname, filter_rak, filter_cari, catatan, dibuat_oleh)
			VALUES (?, ?, ?, ?, ?, ?, ?)`, id, tokoID, no, nilaiAtauNil(rak), nilaiAtauNil(cari),
			nilaiAtauNil(strings.TrimSpace(b.Catatan)), c.GetString("nama")); err != nil {
			return err
		}
		res, err := tx.ExecContext(c, `
			INSERT INTO stok_opname_item (id, opname_id, produk_merk_id, stok_sistem)
			SELECT UUID(), ?, pm.id,
			       (SELECT COALESCE(SUM(s.sisa), 0) FROM stok_masuk s WHERE s.produk_merk_id = pm.id AND s.store_id = ?)
			FROM produk_merk pm
			JOIN produk p ON p.id = pm.produk_id
			WHERE p.store_id = ?`+where, append([]any{id}, args...)...)
		if err != nil {
			return err
		}
		if jumlah, err = res.RowsAffected(); err != nil {
			return err
		}
		if jumlah == 0 {
			return api.BadRequest("Tidak ada barang yang cocok dengan rak / pencarian ini")
		}
		return nil
	})
	if err != nil {
		api.Error(c, err)
		return
	}
	h.kirimOpname(c, id)
}

func nilaiAtauNil(s string) any {
	if s == "" {
		return nil
	}
	return s
}

func (h *Handler) getOpname(c *gin.Context) { h.kirimOpname(c, c.Param("id")) }

func (h *Handler) kirimOpname(c *gin.Context, id string) {
	katalogID, tokoID := api.KatalogID(c), api.StoreID(c)
	var no, status, oleh string
	var rak, cari, catatan, selesaiOleh sql.NullString
	var dibuat time.Time
	var selesai sql.NullTime
	err := h.db.QueryRowContext(c, `
		SELECT no_opname, filter_rak, filter_cari, catatan, status, dibuat_oleh, dibuat_at, selesai_oleh, selesai_at
		FROM stok_opname WHERE id = ? AND store_id = ?`, id, tokoID).
		Scan(&no, &rak, &cari, &catatan, &status, &oleh, &dibuat, &selesaiOleh, &selesai)
	if err == sql.ErrNoRows {
		api.Error(c, api.NotFound("Stok opname tidak ditemukan"))
		return
	}
	if err != nil {
		api.Error(c, err)
		return
	}
	rows, err := h.db.QueryContext(c, `
		SELECT i.id, p.id, np.nama, m.nama, i.stok_sistem, i.stok_fisik, i.selisih, i.nilai_selisih,
		       (SELECT COALESCE(SUM(s.sisa), 0) FROM stok_masuk s WHERE s.produk_merk_id = pm.id AND s.store_id = ?),
		       CONCAT_WS(',', pm.rak, (SELECT GROUP_CONCAT(DISTINCT s.rak) FROM stok_masuk s
		                              WHERE s.produk_merk_id = pm.id AND s.store_id = ? AND s.sisa > 0))
		FROM stok_opname_item i
		JOIN produk_merk pm ON pm.id = i.produk_merk_id
		JOIN produk p ON p.id = pm.produk_id
		JOIN nama_produk np ON np.id = p.nama_produk_id
		JOIN merk m ON m.id = pm.merk_id
		WHERE i.opname_id = ?
		ORDER BY np.nama, p.id, m.nama`, tokoID, tokoID, id)
	if err != nil {
		api.Error(c, err)
		return
	}
	defer rows.Close()
	mobil, err := MobilTeksMap(c, h.db, katalogID)
	if err != nil {
		api.Error(c, err)
		return
	}
	items := []gin.H{}
	for rows.Next() {
		var itemID, produkID, produk, merk string
		var sistem, sekarang int
		var fisik, selisih sql.NullInt64
		var nilai sql.NullInt64
		var rakItem sql.NullString
		if err := rows.Scan(&itemID, &produkID, &produk, &merk, &sistem, &fisik, &selisih, &nilai, &sekarang, &rakItem); err != nil {
			api.Error(c, err)
			return
		}
		items = append(items, gin.H{
			"id": itemID, "produk": produk, "mobil": mobil[produkID], "merk": merk, "rak": gabungUnik(rakItem.String),
			"stok_sistem": sistem, "stok_fisik": nullInt64(fisik), "selisih": nullInt64(selisih),
			"nilai_selisih": nullInt64(nilai), "stok_sekarang": sekarang,
		})
	}
	if err := rows.Err(); err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{
		"id": id, "no_opname": no, "filter_rak": nullStr(rak), "filter_cari": nullStr(cari), "catatan": nullStr(catatan),
		"status": status, "dibuat_oleh": oleh, "dibuat_at": dibuat.Format(time.RFC3339),
		"selesai_oleh": nullStr(selesaiOleh), "selesai_at": nullWaktu(selesai), "items": items,
	})
}

func nullInt64(v sql.NullInt64) *int64 {
	if !v.Valid {
		return nil
	}
	return &v.Int64
}

// cekDraft mengunci opname milik toko ini dan memastikan masih draft.
func cekDraft(ctx context.Context, tx *sql.Tx, id, tokoID string) error {
	var status string
	err := tx.QueryRowContext(ctx, `SELECT status FROM stok_opname WHERE id = ? AND store_id = ? FOR UPDATE`, id, tokoID).Scan(&status)
	if err == sql.ErrNoRows {
		return api.NotFound("Stok opname tidak ditemukan")
	}
	if err != nil {
		return err
	}
	if status != "draft" {
		return api.BadRequest("Stok opname ini sudah " + status + ", tidak bisa diubah")
	}
	return nil
}

// simpanOpname menyimpan stok fisik yang sudah dihitung (null = belum dihitung).
func (h *Handler) simpanOpname(c *gin.Context) {
	var b struct {
		Items []struct {
			ID        string `json:"id"`
			StokFisik *int   `json:"stok_fisik"`
		} `json:"items"`
	}
	if !api.Bind(c, &b) {
		return
	}
	id := c.Param("id")
	err := h.tx(c, func(tx *sql.Tx) error {
		if err := cekDraft(c, tx, id, api.StoreID(c)); err != nil {
			return err
		}
		for _, it := range b.Items {
			if it.StokFisik != nil && *it.StokFisik < 0 {
				return api.BadRequest("Stok fisik tidak boleh negatif")
			}
			if _, err := tx.ExecContext(c, `UPDATE stok_opname_item SET stok_fisik = ? WHERE id = ? AND opname_id = ?`,
				it.StokFisik, it.ID, id); err != nil {
				return err
			}
		}
		return nil
	})
	if err != nil {
		api.Error(c, err)
		return
	}
	h.kirimOpname(c, id)
}

// selesaiOpname menerapkan selisih (fisik - stok sistem saat mulai) ke stok sekarang:
// kurang → sisa batch dikurangi FIFO; lebih → batch baru "opname" dengan modal batch terakhir.
// Barang yang belum dihitung (stok fisik kosong) tidak diubah.
func (h *Handler) selesaiOpname(c *gin.Context) {
	id := c.Param("id")
	katalogID, tokoID := api.KatalogID(c), api.StoreID(c)
	err := h.tx(c, func(tx *sql.Tx) error {
		if err := cekDraft(c, tx, id, tokoID); err != nil {
			return err
		}
		rows, err := tx.QueryContext(c, `
			SELECT i.id, i.produk_merk_id, i.stok_sistem, i.stok_fisik, COALESCE(pm.rak, '')
			FROM stok_opname_item i JOIN produk_merk pm ON pm.id = i.produk_merk_id
			WHERE i.opname_id = ? AND i.stok_fisik IS NOT NULL`, id)
		if err != nil {
			return err
		}
		type baris struct {
			id, pmID, rak string
			sistem, fisik int
		}
		var list []baris
		for rows.Next() {
			var b baris
			if err := rows.Scan(&b.id, &b.pmID, &b.sistem, &b.fisik, &b.rak); err != nil {
				rows.Close()
				return err
			}
			list = append(list, b)
		}
		rows.Close()
		if err := rows.Err(); err != nil {
			return err
		}
		if len(list) == 0 {
			return api.BadRequest("Belum ada barang yang dihitung")
		}
		for _, b := range list {
			delta := b.fisik - b.sistem
			var nilai int64
			switch {
			case delta < 0:
				if nilai, err = kurangiStokFIFO(c, tx, b.pmID, tokoID, -delta); err != nil {
					return err
				}
				nilai = -nilai
			case delta > 0:
				if nilai, err = tambahStokOpname(c, tx, katalogID, tokoID, b.pmID, b.rak, delta); err != nil {
					return err
				}
			}
			if _, err := tx.ExecContext(c, `UPDATE stok_opname_item SET selisih = ?, nilai_selisih = ? WHERE id = ?`,
				delta, nilai, b.id); err != nil {
				return err
			}
		}
		_, err = tx.ExecContext(c, `UPDATE stok_opname SET status = 'selesai', selesai_oleh = ?, selesai_at = NOW() WHERE id = ?`,
			c.GetString("nama"), id)
		return err
	})
	if err != nil {
		api.Error(c, err)
		return
	}
	h.kirimOpname(c, id)
}

// kurangiStokFIFO mengurangi n pcs dari batch tertua yang masih ada sisa; mengembalikan nilai modal yang dikurangi.
// Kalau stok sekarang kurang dari n (sudah terjual sebagian selama opname), dikurangi sampai habis.
func kurangiStokFIFO(ctx context.Context, tx *sql.Tx, pmID, tokoID string, n int) (int64, error) {
	rows, err := tx.QueryContext(ctx, `
		SELECT id, sisa, harga_modal FROM stok_masuk
		WHERE produk_merk_id = ? AND store_id = ? AND sisa > 0
		ORDER BY tanggal_masuk, created_at FOR UPDATE`, pmID, tokoID)
	if err != nil {
		return 0, err
	}
	type batch struct {
		id    string
		sisa  int
		modal int64
	}
	var list []batch
	for rows.Next() {
		var b batch
		if err := rows.Scan(&b.id, &b.sisa, &b.modal); err != nil {
			rows.Close()
			return 0, err
		}
		list = append(list, b)
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return 0, err
	}
	var nilai int64
	for _, b := range list {
		if n == 0 {
			break
		}
		ambil := min(n, b.sisa)
		if _, err := tx.ExecContext(ctx, `UPDATE stok_masuk SET sisa = sisa - ? WHERE id = ?`, ambil, b.id); err != nil {
			return 0, err
		}
		nilai += int64(ambil) * b.modal
		n -= ambil
	}
	return nilai, nil
}

// tambahStokOpname membuat batch baru untuk kelebihan stok (tanpa sales, modal = batch terakhir merk ini).
func tambahStokOpname(ctx context.Context, tx *sql.Tx, katalogID, tokoID, pmID, rak string, n int) (int64, error) {
	var modal int64
	err := tx.QueryRowContext(ctx, `
		SELECT harga_modal FROM stok_masuk WHERE produk_merk_id = ? AND store_id = ?
		ORDER BY tanggal_masuk DESC, created_at DESC LIMIT 1`, pmID, tokoID).Scan(&modal)
	if err != nil && err != sql.ErrNoRows {
		return 0, err
	}
	barcode, err := SusunBarcode(ctx, tx, katalogID, pmID, nil)
	if err != nil {
		return 0, err
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO stok_masuk (id, store_id, produk_merk_id, sales_id, harga_modal, jumlah, sisa, tanggal_masuk, barcode, rak)
		VALUES (?, ?, ?, NULL, ?, ?, ?, ?, ?, ?)`,
		uuid.NewString(), tokoID, pmID, modal, n, n, hariIni(), barcode, nilaiAtauNil(rak)); err != nil {
		return 0, err
	}
	return int64(n) * modal, nil
}

func (h *Handler) batalOpname(c *gin.Context) {
	id := c.Param("id")
	err := h.tx(c, func(tx *sql.Tx) error {
		if err := cekDraft(c, tx, id, api.StoreID(c)); err != nil {
			return err
		}
		_, err := tx.ExecContext(c, `UPDATE stok_opname SET status = 'batal', selesai_oleh = ?, selesai_at = NOW() WHERE id = ?`,
			c.GetString("nama"), id)
		return err
	})
	if err != nil {
		api.Error(c, err)
		return
	}
	h.kirimOpname(c, id)
}
