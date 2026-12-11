package katalog

import (
	"context"
	"database/sql"
	"fmt"
	"strings"

	"github.com/gin-gonic/gin"
	"github.com/rakapos/backend/internal/api"
)

// ---- Setting Harga Modal (PDF hal. 23) ----
//
// Modal acuan = modal yang ditampilkan ke penjualan / Setting Harga untuk satu merk di satu toko:
//   - mode "stok":  modal tertinggi dari batch yang masih ada sisanya (kalau habis semua: tertinggi yang pernah masuk);
//   - mode "bulan": modal tertinggi dari batch yang masuk N bulan ke belakang (kalau tidak ada: batch terakhir).
// Lalu ditambah kenaikan massal (modal_naik_persen) selama belum ada stok baru masuk setelah kenaikan itu.

type SettingModal struct {
	Mode  string `json:"mode"`
	Bulan int    `json:"bulan"`
}

func LoadSettingModal(ctx context.Context, q Querier, katalogID string) (SettingModal, error) {
	s := SettingModal{Mode: "stok", Bulan: 5}
	err := q.QueryRowContext(ctx, `SELECT modal_acuan, modal_acuan_bulan FROM stores WHERE id = ?`, katalogID).Scan(&s.Mode, &s.Bulan)
	if err == sql.ErrNoRows {
		return s, nil
	}
	if s.Bulan < 1 {
		s.Bulan = 1
	}
	return s, err
}

// ModalUrutan: ORDER BY untuk memilih batch acuan (alias tabel stok_masuk = s); batch pertama = acuan.
func (s SettingModal) ModalUrutan() string {
	if s.Mode == "bulan" {
		dalam := fmt.Sprintf("s.tanggal_masuk >= DATE_SUB(CURDATE(), INTERVAL %d MONTH)", s.Bulan)
		return dalam + " DESC, IF(" + dalam + ", s.harga_modal, 0) DESC, s.tanggal_masuk DESC, s.created_at DESC"
	}
	return "s.sisa > 0 DESC, s.harga_modal DESC, s.tanggal_masuk DESC, s.created_at DESC"
}

// ModalAcuanSub: subquery (produk_merk_id, harga_modal, tanggal_masuk, terakhir) satu baris per merk untuk satu toko.
// Butuh satu argumen: id toko. terakhir = waktu stok terakhir masuk (untuk menggugurkan kenaikan massal).
func (s SettingModal) ModalAcuanSub() string {
	return `(SELECT produk_merk_id, harga_modal, tanggal_masuk, terakhir FROM (
		SELECT s.produk_merk_id, s.harga_modal, s.tanggal_masuk,
		       MAX(s.created_at) OVER (PARTITION BY s.produk_merk_id) AS terakhir,
		       ROW_NUMBER() OVER (PARTITION BY s.produk_merk_id ORDER BY ` + s.ModalUrutan() + `) AS urut
		FROM stok_masuk s WHERE s.store_id = ?
	) t WHERE t.urut = 1)`
}

// ModalNaik: ekspresi SQL modal yang tampil: modal manual merk (kalau "Dihitung Otomatis" dilepas), selain itu
// modal acuan setelah kenaikan massal. modal & terakhir = ekspresi modal batch acuan dan waktu stok terakhir masuk;
// pm = alias produk_merk (butuh kolom modal_manual, modal_naik_persen, modal_naik_at).
func ModalNaik(modal, terakhir, pm string) string {
	return fmt.Sprintf(`IF(%[3]s.modal_manual IS NOT NULL, %[3]s.modal_manual,
		IF(%[3]s.modal_naik_persen <> 0 AND %[3]s.modal_naik_at IS NOT NULL
		AND (%[2]s IS NULL OR %[2]s <= %[3]s.modal_naik_at),
		ROUND(%[1]s * (100 + %[3]s.modal_naik_persen) / 100), %[1]s))`, modal, terakhir, pm)
}

// ModalTanggal: tanggal modal yang tampil (tanggal diisi manual, atau tanggal masuk batch acuan).
func ModalTanggal(tglBatch, pm string) string {
	return fmt.Sprintf(`IF(%[2]s.modal_manual IS NOT NULL, %[2]s.modal_manual_tanggal, %[1]s)`, tglBatch, pm)
}

func (h *Handler) getSettingModal(c *gin.Context) {
	s, err := LoadSettingModal(c, h.db, api.KatalogID(c))
	if err != nil {
		api.Error(c, err)
		return
	}
	var naik int
	if err := h.db.QueryRowContext(c, `SELECT COUNT(*) FROM produk_merk pm JOIN produk p ON p.id = pm.produk_id
		WHERE p.store_id = ? AND pm.modal_naik_persen <> 0`, api.KatalogID(c)).Scan(&naik); err != nil {
		api.Error(c, err)
		return
	}
	// Pembulatan Tampilan Harga Modal ikut diatur di popup Setting Harga Modal.
	kode, err := LoadKodeModal(c, h.db, api.KatalogID(c))
	if err != nil {
		api.Error(c, err)
		return
	}
	bulat := kode.Bulat
	if bulat == nil {
		bulat = []Pembulatan{}
	}
	api.OK(c, gin.H{"mode": s.Mode, "bulan": s.Bulan, "jumlah_naik": naik, "pembulatan_modal": bulat})
}

func (h *Handler) putSettingModal(c *gin.Context) {
	var b SettingModal
	if !api.Bind(c, &b) {
		return
	}
	if b.Mode != "stok" && b.Mode != "bulan" {
		api.Error(c, api.BadRequest("Pilih cara: modal tertinggi dari N bulan ke belakang, atau dari stok yang ada"))
		return
	}
	if b.Bulan < 1 || b.Bulan > 60 {
		api.Error(c, api.BadRequest("Jumlah bulan antara 1 sampai 60"))
		return
	}
	if _, err := h.db.ExecContext(c, `UPDATE stores SET modal_acuan = ?, modal_acuan_bulan = ? WHERE id = ?`,
		b.Mode, b.Bulan, api.KatalogID(c)); err != nil {
		api.Error(c, err)
		return
	}
	h.getSettingModal(c)
}

type modalMassalBody struct {
	NamaProdukID string  `json:"nama_produk_id"`
	MobilID      string  `json:"mobil_id"`
	MerkID       string  `json:"merk_id"`
	SalesID      string  `json:"sales_id"`
	Persen       float64 `json:"persen"`
}

// modalMassal (Rubah Harga Modal Massal Manual): naikkan modal acuan sekian persen untuk merk yang cocok dengan
// filter (kosong = semua). Kenaikan bertumpuk kalau diterapkan lagi sebelum ada stok baru; 0 = kembalikan ke modal asli.
func (h *Handler) modalMassal(c *gin.Context) {
	var b modalMassalBody
	if !api.Bind(c, &b) {
		return
	}
	if b.Persen < -90 || b.Persen > 500 {
		api.Error(c, api.BadRequest("Persen kenaikan antara -90% sampai 500%"))
		return
	}
	where := []string{"p.store_id = ?"}
	args := []any{api.KatalogID(c)}
	if b.NamaProdukID != "" {
		where, args = append(where, "p.nama_produk_id = ?"), append(args, b.NamaProdukID)
	}
	if b.MobilID != "" {
		where, args = append(where, "EXISTS (SELECT 1 FROM produk_mobil x WHERE x.produk_id = p.id AND x.mobil_id = ?)"),
			append(args, b.MobilID)
	}
	if b.MerkID != "" {
		where, args = append(where, "pm.merk_id = ?"), append(args, b.MerkID)
	}
	if b.SalesID != "" {
		where, args = append(where, "EXISTS (SELECT 1 FROM stok_masuk s WHERE s.produk_merk_id = pm.id AND s.sales_id = ? AND s.store_id = ?)"),
			append(args, b.SalesID, api.StoreID(c))
	}
	var set string
	var setArgs []any
	if b.Persen == 0 {
		set = "pm.modal_naik_persen = 0, pm.modal_naik_at = NULL"
	} else {
		// Kenaikan lama yang masih berlaku ditumpuk: (1 + lama) × (1 + baru) − 1.
		masihBerlaku := `pm.modal_naik_persen <> 0 AND pm.modal_naik_at IS NOT NULL AND pm.modal_naik_at >=
			COALESCE((SELECT MAX(s.created_at) FROM stok_masuk s WHERE s.produk_merk_id = pm.id), '1970-01-01')`
		set = "pm.modal_naik_persen = IF(" + masihBerlaku + ", ROUND((100 + pm.modal_naik_persen) * (100 + ?) / 100 - 100, 2), ?), " +
			"pm.modal_naik_at = NOW()"
		setArgs = []any{b.Persen, b.Persen}
	}
	res, err := h.db.ExecContext(c, `UPDATE produk_merk pm JOIN produk p ON p.id = pm.produk_id SET `+set+
		` WHERE `+strings.Join(where, " AND "), append(setArgs, args...)...)
	if err != nil {
		api.Error(c, err)
		return
	}
	n, _ := res.RowsAffected()
	api.OK(c, gin.H{"diubah": n})
}
