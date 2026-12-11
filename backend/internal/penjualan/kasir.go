package penjualan

import (
	"context"
	"database/sql"
	"encoding/base64"
	"encoding/json"
	"io"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/rakapos/backend/internal/api"
	"github.com/rakapos/backend/internal/gambar"
)

type notaDetail struct {
	ID             string     `json:"id"`
	NoNota         string     `json:"no_nota"`
	Status         string     `json:"status"`
	Terminal       *string    `json:"terminal"`
	Waktu          string     `json:"waktu"`
	DibayarAt      *string    `json:"dibayar_at"`
	CustomerID     *string    `json:"customer_id"`
	Customer       string     `json:"customer"`
	Metode         string     `json:"metode"`
	BonHari        *int       `json:"bon_hari"`
	Karyawan       string     `json:"karyawan"`
	Kasir          *string    `json:"kasir"`
	Subtotal       int64      `json:"subtotal"`
	Jasa           int64      `json:"jasa"`
	JasaKeterangan *string    `json:"jasa_keterangan"`
	Total          int64      `json:"total"`
	Bayar          int64      `json:"bayar"`
	MetodeDP       *string    `json:"metode_dp"`
	Kembalian      int64      `json:"kembalian"`
	SisaHutang     int64      `json:"sisa_hutang"`
	JatuhTempo     any        `json:"jatuh_tempo"`
	Keterangan     *string    `json:"keterangan"`
	Items          []notaItem `json:"items"`
}

type notaItem struct {
	ID          string  `json:"id"`
	Nama        string  `json:"nama"`
	Mobil       string  `json:"mobil"`
	Merk        string  `json:"merk"`
	Barcode     *string `json:"barcode"`
	Qty         int     `json:"qty"`
	HargaSatuan int64   `json:"harga_satuan"`
	Total       int64   `json:"total"`
}

func (h *Handler) loadNota(ctx context.Context, storeID, where string, args ...any) ([]*notaDetail, error) {
	rows, err := h.db.QueryContext(ctx, `
		SELECT pj.id, pj.no_nota, pj.status, pj.terminal, pj.created_at, pj.dibayar_at, pj.customer_id,
		       COALESCE(cu.nama, 'Reguler'), pj.metode, pj.bon_hari, u.nama, kb.nama,
		       pj.subtotal, pj.jasa, pj.jasa_keterangan, pj.total, pj.bayar, pj.kembalian, pj.sisa_hutang,
		       pj.jatuh_tempo, pj.keterangan, pj.metode_dp
		FROM penjualan pj
		JOIN users u ON u.id = pj.kasir_id
		LEFT JOIN users kb ON kb.id = pj.kasir_bayar_id
		LEFT JOIN customer cu ON cu.id = pj.customer_id
		WHERE pj.store_id = ? AND pj.deleted_at IS NULL `+where+`
		ORDER BY pj.created_at`, append([]any{storeID}, args...)...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	var out []*notaDetail
	byID := map[string]*notaDetail{}
	for rows.Next() {
		n := &notaDetail{Items: []notaItem{}}
		var waktu time.Time
		var dibayar, jt sql.NullTime
		var terminal, custID, kasir, jasaKet, ket, metodeDP sql.NullString
		var bonHari sql.NullInt64
		if err := rows.Scan(&n.ID, &n.NoNota, &n.Status, &terminal, &waktu, &dibayar, &custID, &n.Customer, &n.Metode,
			&bonHari, &n.Karyawan, &kasir, &n.Subtotal, &n.Jasa, &jasaKet, &n.Total, &n.Bayar, &n.Kembalian,
			&n.SisaHutang, &jt, &ket, &metodeDP); err != nil {
			return nil, err
		}
		n.Waktu = waktu.Format(time.RFC3339)
		if dibayar.Valid {
			s := dibayar.Time.Format(time.RFC3339)
			n.DibayarAt = &s
		}
		if bonHari.Valid {
			v := int(bonHari.Int64)
			n.BonHari = &v
		}
		n.Terminal, n.CustomerID, n.Kasir = nullStr(terminal), nullStr(custID), nullStr(kasir)
		n.MetodeDP = nullStr(metodeDP)
		n.JasaKeterangan, n.Keterangan, n.JatuhTempo = nullStr(jasaKet), nullStr(ket), tanggalOrNil(jt)
		out = append(out, n)
		byID[n.ID] = n
	}
	if err := rows.Err(); err != nil || len(out) == 0 {
		return out, err
	}

	ids := make([]any, 0, len(out))
	for _, n := range out {
		ids = append(ids, n.ID)
	}
	itemRows, err := h.db.QueryContext(ctx, `
		SELECT id, penjualan_id, nama_produk, mobil, merk, barcode, qty, harga_satuan, total
		FROM penjualan_item WHERE deleted_at IS NULL AND penjualan_id IN (?`+strings.Repeat(", ?", len(ids)-1)+`)
		ORDER BY id`, ids...)
	if err != nil {
		return nil, err
	}
	defer itemRows.Close()
	for itemRows.Next() {
		var it notaItem
		var notaID string
		var barcode sql.NullString
		if err := itemRows.Scan(&it.ID, &notaID, &it.Nama, &it.Mobil, &it.Merk, &barcode, &it.Qty, &it.HargaSatuan, &it.Total); err != nil {
			return nil, err
		}
		it.Barcode = nullStr(barcode)
		byID[notaID].Items = append(byID[notaID].Items, it)
	}
	return out, itemRows.Err()
}

func (h *Handler) getNota(c *gin.Context) {
	list, err := h.loadNota(c, api.StoreID(c), `AND pj.id = ?`, c.Param("id"))
	if err != nil {
		api.Error(c, err)
		return
	}
	if len(list) == 0 {
		api.Error(c, api.NotFound("Nota tidak ditemukan"))
		return
	}
	api.OK(c, list[0])
}

func (h *Handler) antrian(c *gin.Context) {
	list, err := h.loadNota(c, api.StoreID(c), `AND pj.status = 'menunggu'`)
	if err != nil {
		api.Error(c, err)
		return
	}
	if list == nil {
		list = []*notaDetail{}
	}
	api.OK(c, list)
}

type bayarBody struct {
	Metode  string `json:"metode"`
	Bayar   int64  `json:"bayar"`
	BonHari *int   `json:"bon_hari"`
}

// bayarKasir mengesahkan nota yang menunggu. Baris dikunci FOR UPDATE dan status dicek ulang,
// sehingga Enter dua kali atau kirim ulang setelah koneksi putus tidak membuat pembayaran ganda.
func (h *Handler) bayarKasir(c *gin.Context) {
	var b bayarBody
	if !api.Bind(c, &b) {
		return
	}
	storeID, id := api.StoreID(c), c.Param("id")
	err := h.dalamTx(c, func(tx *sql.Tx) error {
		var status string
		var total int64
		var custID sql.NullString
		var bonHari sql.NullInt64
		err := tx.QueryRowContext(c, `SELECT status, total, customer_id, bon_hari FROM penjualan
			WHERE id = ? AND store_id = ? AND deleted_at IS NULL FOR UPDATE`, id, storeID).Scan(&status, &total, &custID, &bonHari)
		if err == sql.ErrNoRows {
			return api.NotFound("Nota tidak ditemukan")
		}
		if err != nil {
			return err
		}
		switch status {
		case "lunas", "bon":
			return nil
		case "batal":
			return api.Conflict("Nota sudah dibatalkan")
		}

		var kembalian, sisa int64
		var jatuhTempo, hari any
		switch b.Metode {
		case "cash", "transfer":
			if b.Bayar < total {
				return api.BadRequest("Uang kurang")
			}
			kembalian, status = b.Bayar-total, "lunas"
		case "bon":
			if !custID.Valid {
				return api.BadRequest("Bon wajib memilih customer di komputer penjualan")
			}
			if !api.PutarUlangOffline(c) {
				if err := cekBatasBon(c, tx, storeID, custID.String, id, total-b.Bayar); err != nil {
					return err
				}
			}
			n := int(bonHari.Int64)
			if b.BonHari != nil {
				n = *b.BonHari
			}
			if n < 1 {
				return api.BadRequest("Isi lama bon (hari)")
			}
			if b.Bayar > total {
				return api.BadRequest("Uang muka bon melebihi total")
			}
			sisa, status, hari = total-b.Bayar, "bon", n
			jatuhTempo = time.Now().AddDate(0, 0, n).Format("2006-01-02")
		default:
			return api.BadRequest("Metode pembayaran tidak valid")
		}
		_, err = tx.ExecContext(c, `
			UPDATE penjualan SET status = ?, metode = ?, bayar = ?, kembalian = ?, sisa_hutang = ?,
			       jatuh_tempo = ?, bon_hari = COALESCE(?, bon_hari), kasir_bayar_id = ?, dibayar_at = NOW()
			WHERE id = ?`, status, b.Metode, b.Bayar, kembalian, sisa, jatuhTempo, hari, api.UserID(c), id)
		return err
	})
	if err != nil {
		api.Error(c, err)
		return
	}
	list, err := h.loadNota(c, storeID, `AND pj.id = ?`, id)
	if err != nil || len(list) == 0 {
		api.Error(c, err)
		return
	}
	n := list[0]
	if n.Terminal != nil {
		h.setTampilan(storeID, *n.Terminal, gin.H{
			"status": n.Status, "no_nota": n.NoNota, "customer": n.Customer, "metode": n.Metode,
			"items": n.Items, "subtotal": n.Subtotal, "jasa": n.Jasa, "total": n.Total, "bayar": n.Bayar,
			"kembalian": n.Kembalian, "sisa_hutang": n.SisaHutang, "keterangan": n.Keterangan,
		})
	}
	api.OK(c, n)
}

// batalKasir membatalkan nota menunggu dan mengembalikan stok ke batch asal.
func (h *Handler) batalKasir(c *gin.Context) {
	var b struct {
		Alasan string `json:"alasan"`
	}
	if !api.Bind(c, &b) {
		return
	}
	alasan := strings.TrimSpace(b.Alasan)
	if alasan == "" {
		api.Error(c, api.BadRequest("Isi alasan pembatalan"))
		return
	}
	storeID, id := api.StoreID(c), c.Param("id")
	err := h.dalamTx(c, func(tx *sql.Tx) error {
		var status string
		err := tx.QueryRowContext(c, `SELECT status FROM penjualan WHERE id = ? AND store_id = ? AND deleted_at IS NULL FOR UPDATE`,
			id, storeID).Scan(&status)
		if err == sql.ErrNoRows {
			return api.NotFound("Nota tidak ditemukan")
		}
		if err != nil {
			return err
		}
		if status != "menunggu" {
			return api.Conflict("Hanya nota yang menunggu kasir yang bisa dibatalkan")
		}
		if _, err := tx.ExecContext(c, `
			UPDATE stok_masuk s JOIN (
				SELECT pis.stok_masuk_id, SUM(pis.qty) AS qty
				FROM penjualan_item_stok pis JOIN penjualan_item pi ON pi.id = pis.item_id
				WHERE pi.penjualan_id = ? AND pi.deleted_at IS NULL AND pis.stok_masuk_id IS NOT NULL
				GROUP BY pis.stok_masuk_id
			) k ON k.stok_masuk_id = s.id
			SET s.sisa = s.sisa + k.qty`, id); err != nil {
			return err
		}
		_, err = tx.ExecContext(c, `UPDATE penjualan SET status = 'batal', batal_alasan = ?, kasir_bayar_id = ? WHERE id = ?`,
			alasan, api.UserID(c), id)
		return err
	})
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{"id": id, "status": "batal"})
}

func (h *Handler) dalamTx(ctx context.Context, fn func(*sql.Tx) error) error {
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

// Layar pelanggan: komputer penjualan menaruh isi keranjang per terminal, layar pelanggan membacanya.
// Disimpan di memori server karena hanya tampilan sesaat.
func (h *Handler) setTampilan(storeID, terminal string, v any) {
	raw, err := json.Marshal(v)
	if err != nil {
		return
	}
	h.mu.Lock()
	h.tampilan[storeID+"|"+terminal] = raw
	h.mu.Unlock()
}

func (h *Handler) putTampilan(c *gin.Context) {
	raw, err := io.ReadAll(io.LimitReader(c.Request.Body, 1<<20))
	if err != nil || !json.Valid(raw) {
		api.Error(c, api.BadRequest("Data tampilan tidak valid"))
		return
	}
	h.mu.Lock()
	h.tampilan[api.StoreID(c)+"|"+c.Param("terminal")] = raw
	h.mu.Unlock()
	api.OK(c, gin.H{"ok": true})
}

func (h *Handler) getTampilan(c *gin.Context) {
	h.mu.Lock()
	raw, ok := h.tampilan[api.StoreID(c)+"|"+c.Param("terminal")]
	h.mu.Unlock()
	if !ok {
		raw = json.RawMessage(`{"status":"kosong","items":[]}`)
	}
	c.Data(200, "application/json; charset=utf-8", append(append([]byte(`{"data":`), raw...), '}'))
}

func (h *Handler) getToko(c *gin.Context) {
	var nama string
	var alamat, telp sql.NullString
	var komputer, logoVersi int
	var adaLogo, sembunyiModal, kunciPcs, suaraTotal, suaraRetur bool
	var nilaiKatalog, nilaiTransaksi, idealOrder, opnameSembunyi, modalBintang bool
	var iklanDetik int
	var tipe string
	var kelompok sql.NullString
	var batasBon int64
	var batasNotaBon int
	if err := h.db.QueryRowContext(c, `SELECT s.nama, s.alamat, s.telp, s.jumlah_komputer, s.logo IS NOT NULL, s.logo_versi,
		s.sembunyikan_modal, s.tipe, k.nama, s.kunci_pcs, s.suara_total, s.suara_retur, s.batas_bon, s.batas_nota_bon,
		s.tampil_nilai_katalog, s.tampil_nilai_transaksi, s.tampil_stok_ideal_order, s.opname_sembunyi_stok,
		s.iklan_detik, s.modal_bintang
		FROM stores s LEFT JOIN kelompok_toko k ON k.id = s.kelompok_id WHERE s.id = ?`, api.StoreID(c)).
		Scan(&nama, &alamat, &telp, &komputer, &adaLogo, &logoVersi, &sembunyiModal, &tipe, &kelompok, &kunciPcs,
			&suaraTotal, &suaraRetur, &batasBon, &batasNotaBon, &nilaiKatalog, &nilaiTransaksi, &idealOrder, &opnameSembunyi, &iklanDetik, &modalBintang); err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{"nama": nama, "alamat": nullStr(alamat), "telp": nullStr(telp), "jumlah_komputer": komputer,
		"ada_logo": adaLogo, "logo_versi": logoVersi, "sembunyikan_modal": sembunyiModal,
		"tipe": tipe, "kelompok": nullStr(kelompok), "kunci_pcs": kunciPcs,
		"suara_total": suaraTotal, "suara_retur": suaraRetur, "batas_bon": batasBon, "batas_nota_bon": batasNotaBon,
		"tampil_nilai_katalog": nilaiKatalog, "tampil_nilai_transaksi": nilaiTransaksi,
		"tampil_stok_ideal_order": idealOrder, "opname_sembunyi_stok": opnameSembunyi,
		"iklan_detik": iklanDetik, "modal_bintang": modalBintang})
}

// putSettingPenjualan: Setting Penjualan (admin). kunci_pcs = jumlah di layar penjualan hanya bertambah lewat scan;
// suara_total / suara_retur = total dibacakan; batas_bon / batas_nota_bon = batas bon per customer (0 = tanpa batas).
func (h *Handler) putSettingPenjualan(c *gin.Context) {
	var b struct {
		KunciPcs     *bool  `json:"kunci_pcs"`
		SuaraTotal   *bool  `json:"suara_total"`
		SuaraRetur   *bool  `json:"suara_retur"`
		BatasBon     *int64 `json:"batas_bon"`
		BatasNotaBon *int   `json:"batas_nota_bon"`
		// Saklar tampilan (Pengaturan Umum hal. 61).
		NilaiKatalog   *bool `json:"tampil_nilai_katalog"`
		NilaiTransaksi *bool `json:"tampil_nilai_transaksi"`
		IdealOrder     *bool `json:"tampil_stok_ideal_order"`
		OpnameSembunyi *bool `json:"opname_sembunyi_stok"`
		// Pengaturan Tampilan Penjualan (hal. 73): lama tampil per gambar iklan; modal ditutup bintang.
		IklanDetik   *int  `json:"iklan_detik"`
		ModalBintang *bool `json:"modal_bintang"`
	}
	if !api.Bind(c, &b) {
		return
	}
	if b.IklanDetik != nil && (*b.IklanDetik < 3 || *b.IklanDetik > 3600) {
		api.Error(c, api.BadRequest("Lama tampil per gambar 3 sampai 3600 detik"))
		return
	}
	if (b.BatasBon != nil && *b.BatasBon < 0) || (b.BatasNotaBon != nil && *b.BatasNotaBon < 0) {
		api.Error(c, api.BadRequest("Batas bon tidak boleh negatif (0 = tanpa batas)"))
		return
	}
	if _, err := h.db.ExecContext(c, `UPDATE stores SET kunci_pcs = COALESCE(?, kunci_pcs),
		suara_total = COALESCE(?, suara_total), suara_retur = COALESCE(?, suara_retur),
		batas_bon = COALESCE(?, batas_bon), batas_nota_bon = COALESCE(?, batas_nota_bon),
		tampil_nilai_katalog = COALESCE(?, tampil_nilai_katalog), tampil_nilai_transaksi = COALESCE(?, tampil_nilai_transaksi),
		tampil_stok_ideal_order = COALESCE(?, tampil_stok_ideal_order), opname_sembunyi_stok = COALESCE(?, opname_sembunyi_stok),
		iklan_detik = COALESCE(?, iklan_detik), modal_bintang = COALESCE(?, modal_bintang)
		WHERE id = ?`,
		b.KunciPcs, b.SuaraTotal, b.SuaraRetur, b.BatasBon, b.BatasNotaBon,
		b.NilaiKatalog, b.NilaiTransaksi, b.IdealOrder, b.OpnameSembunyi, b.IklanDetik, b.ModalBintang, api.StoreID(c)); err != nil {
		api.Error(c, err)
		return
	}
	h.getToko(c)
}

func (h *Handler) putToko(c *gin.Context) {
	var b struct {
		Nama             string  `json:"nama"`
		Alamat           *string `json:"alamat"`
		Telp             *string `json:"telp"`
		SembunyikanModal *bool   `json:"sembunyikan_modal"`
	}
	if !api.Bind(c, &b) {
		return
	}
	if strings.TrimSpace(b.Nama) == "" {
		api.Error(c, api.BadRequest("Nama toko wajib diisi"))
		return
	}
	if _, err := h.db.ExecContext(c, `UPDATE stores SET nama = ?, alamat = ?, telp = ?,
		sembunyikan_modal = COALESCE(?, sembunyikan_modal) WHERE id = ?`,
		strings.TrimSpace(b.Nama), trimOrNil(b.Alamat), trimOrNil(b.Telp), b.SembunyikanModal, api.StoreID(c)); err != nil {
		api.Error(c, err)
		return
	}
	h.getToko(c)
}

// maksLogo: batas ukuran file logo asli (setelah decode base64). Yang disimpan hasil kompresi WebP.
const maksLogo = 5 << 20

func (h *Handler) getLogo(c *gin.Context) {
	var logo []byte
	var tipe sql.NullString
	var versi int
	if err := h.db.QueryRowContext(c, `SELECT logo, logo_tipe, logo_versi FROM stores WHERE id = ?`, api.StoreID(c)).
		Scan(&logo, &tipe, &versi); err != nil {
		api.Error(c, err)
		return
	}
	if logo == nil {
		api.Error(c, api.NotFound("Logo belum diatur"))
		return
	}
	api.OK(c, gin.H{"tipe": tipe.String, "versi": versi, "base64": base64.StdEncoding.EncodeToString(logo)})
}

func (h *Handler) putLogo(c *gin.Context) {
	var b struct {
		Tipe   string `json:"tipe"`
		Base64 string `json:"base64"`
	}
	if !api.Bind(c, &b) {
		return
	}
	if !tipeGambar[b.Tipe] {
		api.Error(c, api.BadRequest("Logo harus berupa gambar PNG, JPG, WEBP, atau BMP"))
		return
	}
	data, err := base64.StdEncoding.DecodeString(b.Base64)
	if err != nil || len(data) == 0 {
		api.Error(c, api.BadRequest("Data gambar tidak valid"))
		return
	}
	if len(data) > maksLogo {
		api.Error(c, api.BadRequest("Ukuran logo maksimal 5 MB"))
		return
	}
	data, tipe, err := gambar.KompresWebP(data, gambar.OpsiLogo)
	if err != nil {
		api.Error(c, api.BadRequest("Gambar tidak bisa dibaca: "+err.Error()))
		return
	}
	if _, err := h.db.ExecContext(c, `UPDATE stores SET logo = ?, logo_tipe = ?, logo_versi = logo_versi + 1 WHERE id = ?`,
		data, tipe, api.StoreID(c)); err != nil {
		api.Error(c, err)
		return
	}
	h.getToko(c)
}

func (h *Handler) hapusLogo(c *gin.Context) {
	if _, err := h.db.ExecContext(c, `UPDATE stores SET logo = NULL, logo_tipe = NULL, logo_versi = logo_versi + 1 WHERE id = ?`,
		api.StoreID(c)); err != nil {
		api.Error(c, err)
		return
	}
	h.getToko(c)
}

// putKomputer: owner menambah/mengurangi jumlah komputer penjualan yang tersambung ke kasir.
func (h *Handler) putKomputer(c *gin.Context) {
	var b struct {
		Jumlah int `json:"jumlah"`
	}
	if !api.Bind(c, &b) {
		return
	}
	var role string
	if err := h.db.QueryRowContext(c, `SELECT role FROM users WHERE id = ?`, api.UserID(c)).Scan(&role); err != nil {
		api.Error(c, err)
		return
	}
	if role != "admin" {
		api.Fail(c, 403, "Hanya admin yang boleh mengubah jumlah komputer")
		return
	}
	if b.Jumlah < 1 || b.Jumlah > 30 {
		api.Error(c, api.BadRequest("Jumlah komputer antara 1 sampai 30"))
		return
	}
	if _, err := h.db.ExecContext(c, `UPDATE stores SET jumlah_komputer = ? WHERE id = ?`, b.Jumlah, api.StoreID(c)); err != nil {
		api.Error(c, err)
		return
	}
	h.getToko(c)
}

func (h *Handler) tambahPengeluaran(c *gin.Context) {
	var b struct {
		Keterangan string `json:"keterangan"`
		Jumlah     int64  `json:"jumlah"`
		Metode     string `json:"metode"`
	}
	if !api.Bind(c, &b) {
		return
	}
	switch {
	case strings.TrimSpace(b.Keterangan) == "":
		api.Error(c, api.BadRequest("Isi keterangan pengeluaran"))
		return
	case b.Jumlah < 1:
		api.Error(c, api.BadRequest("Jumlah pengeluaran wajib diisi"))
		return
	case b.Metode != "cash" && b.Metode != "transfer":
		api.Error(c, api.BadRequest("Pilih metode Cash atau Transfer"))
		return
	}
	id := uuid.NewString()
	if _, err := h.db.ExecContext(c, `INSERT INTO pengeluaran (id, store_id, keterangan, jumlah, metode, user_id) VALUES (?, ?, ?, ?, ?, ?)`,
		id, api.StoreID(c), strings.TrimSpace(b.Keterangan), b.Jumlah, b.Metode, api.UserID(c)); err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{"id": id})
}

func (h *Handler) listPengeluaran(c *gin.Context) {
	hari := c.DefaultQuery("tanggal", time.Now().Format("2006-01-02"))
	d, err := time.ParseInLocation("2006-01-02", hari, time.Local)
	if err != nil {
		api.Error(c, api.BadRequest("Format tanggal harus YYYY-MM-DD"))
		return
	}
	rows, err := h.db.QueryContext(c, `
		SELECT p.id, p.keterangan, p.jumlah, p.metode, u.nama, p.created_at FROM pengeluaran p
		JOIN users u ON u.id = p.user_id
		WHERE p.store_id = ? AND p.created_at >= ? AND p.created_at < ? ORDER BY p.created_at`,
		api.StoreID(c), d, d.AddDate(0, 0, 1))
	if err != nil {
		api.Error(c, err)
		return
	}
	defer rows.Close()
	out := []gin.H{}
	for rows.Next() {
		var id, ket, metode, user string
		var jumlah int64
		var waktu time.Time
		if err := rows.Scan(&id, &ket, &jumlah, &metode, &user, &waktu); err != nil {
			api.Error(c, err)
			return
		}
		out = append(out, gin.H{"id": id, "keterangan": ket, "jumlah": jumlah, "metode": metode, "user": user,
			"waktu": waktu.Format(time.RFC3339)})
	}
	api.OK(c, out)
}
