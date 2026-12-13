package penjualan

import (
	"database/sql"
	"fmt"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/rakapos/backend/internal/api"
	"github.com/rakapos/backend/internal/config"
	"github.com/rakapos/backend/internal/katalog"
)

type jualBody struct {
	CustomerID     *string `json:"customer_id"`
	Metode         string  `json:"metode"`
	BonHari        *int    `json:"bon_hari"`
	Jasa           int64   `json:"jasa"`
	JasaKeterangan *string `json:"jasa_keterangan"`
	Bayar          int64   `json:"bayar"`
	// MetodeDP: cara bayar DP bon (cash / transfer); kosong = cash.
	MetodeDP   *string `json:"metode_dp"`
	Keterangan *string `json:"keterangan"`
	Terminal   *string `json:"terminal"`
	IdemKey    *string `json:"idem_key"`
	Items      []struct {
		ProdukMerkID string `json:"produk_merk_id"`
		Qty          int    `json:"qty"`
		HargaSatuan  int64  `json:"harga_satuan"`
		// Total: total baris yang diketik di penjualan (Total Harga). Harga satuan = total ÷ pcs dibulatkan, jadi
		// total yang diketik dipakai apa adanya selama selisihnya dari pcs × harga kurang dari 1 rupiah per pcs.
		Total *int64 `json:"total"`
		// BarcodeBatch: barcode stok yang dipilih di penjualan (barang dengan beberapa barcode); kosong = FIFO.
		BarcodeBatch *string `json:"barcode_batch"`
		// BarcodeBatchList: beberapa barcode identik yang dipilih untuk satu baris (stok diambil FIFO di antaranya).
		BarcodeBatchList []string `json:"barcode_batch_list"`
		// BarcodeQty: Pcs per barcode yang dipilih (popup jumlah per barcode); jumlahnya harus = Qty.
		BarcodeQty []barcodeQty `json:"barcode_qty"`
	} `json:"items"`
}

// totalBaris: pcs × harga satuan, kecuali total yang diketik di penjualan masih sesuai pembulatan harga satuannya
// (mis. total 100.000 untuk 3 pcs → harga 33.333, total tetap 100.000, bukan 99.999).
func totalBaris(qty int, harga int64, total *int64) int64 {
	hitung := int64(qty) * harga
	if total == nil || *total <= 0 || qty <= 0 {
		return hitung
	}
	selisih := *total - hitung
	if selisih < 0 {
		selisih = -selisih
	}
	if selisih < int64(qty) {
		return *total
	}
	return hitung
}

// kirim=true: nota dikirim ke kasir; uang belum diterima sehingga cek pembayaran ditunda ke kasir.
func (b *jualBody) validasi(kirim bool) (subtotal, total int64, err error) {
	if len(b.Items) == 0 {
		return 0, 0, api.BadRequest("Keranjang masih kosong")
	}
	for _, it := range b.Items {
		if it.Qty < 1 {
			return 0, 0, api.BadRequest("Jumlah barang minimal 1")
		}
		if it.HargaSatuan < 1 {
			return 0, 0, api.BadRequest("Harga satuan semua barang wajib diisi")
		}
		subtotal += totalBaris(it.Qty, it.HargaSatuan, it.Total)
	}
	if b.Jasa < 0 || b.Bayar < 0 {
		return 0, 0, api.BadRequest("Jasa dan uang bayar tidak boleh negatif")
	}
	total = subtotal + b.Jasa
	// Kirim ke kasir: uang dari layar penjualan hanya usulan (boleh kosong), kasir yang mengesahkan.
	// Bon dari penjualan boleh membawa uang muka (DP) sebagai usulan; kasir tetap bisa mengubah.
	switch b.Metode {
	case "cash", "transfer":
		if (!kirim || b.Bayar > 0) && b.Bayar < total {
			return 0, 0, api.BadRequest("Uang kurang")
		}
	case "bon":
		if b.CustomerID == nil || *b.CustomerID == "" {
			return 0, 0, api.BadRequest("Pembayaran bon wajib memilih customer")
		}
		if b.BonHari == nil || *b.BonHari < 1 {
			return 0, 0, api.BadRequest("Isi lama bon (hari)")
		}
		if b.Bayar > total {
			return 0, 0, api.BadRequest("Uang muka bon melebihi total")
		}
		if b.MetodeDP != nil && *b.MetodeDP != "" && *b.MetodeDP != "cash" && *b.MetodeDP != "transfer" {
			return 0, 0, api.BadRequest("Cara bayar DP harus cash atau transfer")
		}
	default:
		return 0, 0, api.BadRequest("Metode pembayaran tidak valid")
	}
	return subtotal, total, nil
}

type barcodeQty struct {
	Barcode string `json:"barcode"`
	Qty     int    `json:"qty"`
}

type batch struct {
	id         string
	sisa       int
	hargaModal int64
	barcode    string
}

func (h *Handler) simpanPenjualan(c *gin.Context) { h.buatNota(c, false) }

func (h *Handler) kirimKeKasir(c *gin.Context) { h.buatNota(c, true) }

func (h *Handler) buatNota(c *gin.Context, kirim bool) {
	var b jualBody
	if !api.Bind(c, &b) {
		return
	}
	subtotal, total, err := b.validasi(kirim)
	if err != nil {
		api.Error(c, err)
		return
	}
	storeID, katalogID := api.StoreID(c), api.KatalogID(c)
	aturan, err := katalog.LoadAturan(c, h.db, katalogID)
	if err != nil {
		api.Error(c, err)
		return
	}
	// Kirim ulang karena koneksi putus memakai idem_key yang sama: kembalikan nota yang sudah ada.
	if idem := trimOrNil(b.IdemKey); idem != nil {
		var id, noNota string
		err := h.db.QueryRowContext(c, `SELECT id, no_nota FROM penjualan WHERE store_id = ? AND idem_key = ?`, storeID, idem).
			Scan(&id, &noNota)
		if err == nil {
			api.OK(c, gin.H{"id": id, "no_nota": noNota, "total": total, "kembalian": 0, "sisa_hutang": 0})
			return
		}
		if err != sql.ErrNoRows {
			api.Error(c, err)
			return
		}
	}
	pmIDs := make([]string, 0, len(b.Items))
	for _, it := range b.Items {
		pmIDs = append(pmIDs, it.ProdukMerkID)
	}
	// Teks mobil hanya untuk barang di nota ini, bukan seluruh katalog.
	mobil, err := katalog.MobilTeksByProdukMerk(c, h.db, pmIDs)
	if err != nil {
		api.Error(c, err)
		return
	}

	var kembalian, sisaHutang int64
	var jatuhTempo, bonHari, dibayar, kasirBayar, metodeDP any
	if b.Metode == "bon" && b.Bayar > 0 {
		metodeDP = "cash"
		if b.MetodeDP != nil && *b.MetodeDP == "transfer" {
			metodeDP = "transfer"
		}
	}
	status := "menunggu"
	if b.Metode == "bon" {
		bonHari = *b.BonHari
	}
	if !kirim {
		status, dibayar, kasirBayar = "lunas", time.Now(), api.UserID(c)
	}
	switch {
	case kirim: // uang dihitung saat kasir mengesahkan
	case b.Metode == "bon":
		status = "bon"
		sisaHutang = total - b.Bayar
		jatuhTempo = time.Now().AddDate(0, 0, *b.BonHari).Format("2006-01-02")
	default:
		kembalian = b.Bayar - total
	}

	id := uuid.NewString()
	var noNota string

	tx, err := h.db.BeginTx(c, nil)
	if err != nil {
		api.Error(c, err)
		return
	}
	defer tx.Rollback()

	if b.CustomerID != nil && *b.CustomerID != "" {
		var n int
		if err := tx.QueryRowContext(c, `SELECT COUNT(*) FROM customer WHERE id = ? AND store_id IN `+
			`(`+api.TokoPelangganSQL+`) AND deleted_at IS NULL`,
			*b.CustomerID, storeID).Scan(&n); err != nil || n == 0 {
			api.Error(c, api.BadRequest("Customer tidak ditemukan"))
			return
		}
	}
	// Batas bon customer; transaksi offline yang diputar ulang sudah terjadi, jadi tidak ditolak lagi.
	if b.Metode == "bon" && !api.PutarUlangOffline(c) {
		if err := cekBatasBon(c, tx, storeID, *b.CustomerID, "", total-b.Bayar); err != nil {
			api.Error(c, err)
			return
		}
	}

	// FOR UPDATE mengunci rentang nomor nota hari ini sehingga dua kasir tidak dapat nomor sama.
	prefix := time.Now().Format("060102")
	if config.ModeLokal() {
		// Nota offline (server lokal): awalan L supaya tidak pernah bentrok dengan nomor dari server online.
		prefix = "L" + prefix
	}
	var last sql.NullString
	if err := tx.QueryRowContext(c, `SELECT MAX(no_nota) FROM penjualan WHERE store_id = ? AND no_nota LIKE ? FOR UPDATE`,
		storeID, prefix+"-%").Scan(&last); err != nil {
		api.Error(c, err)
		return
	}
	urut := 1
	if last.Valid {
		fmt.Sscanf(strings.TrimPrefix(last.String, prefix+"-"), "%d", &urut)
		urut++
	}
	noNota = fmt.Sprintf("%s-%04d", prefix, urut)

	if _, err := tx.ExecContext(c, `
		INSERT INTO penjualan (id, store_id, no_nota, kasir_id, customer_id, metode, jatuh_tempo, subtotal, jasa,
		                       jasa_keterangan, total, bayar, metode_dp, kembalian, sisa_hutang, keterangan,
		                       status, terminal, bon_hari, idem_key, dibayar_at, kasir_bayar_id)
		VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
		id, storeID, noNota, api.UserID(c), trimOrNil(b.CustomerID), b.Metode, jatuhTempo, subtotal, b.Jasa,
		trimOrNil(b.JasaKeterangan), total, b.Bayar, metodeDP, kembalian, sisaHutang, trimOrNil(b.Keterangan),
		status, trimOrNil(b.Terminal), bonHari, trimOrNil(b.IdemKey), dibayar, kasirBayar); err != nil {
		api.Error(c, err)
		return
	}

	for _, it := range b.Items {
		var produkID, nama, merk string
		var hargaPasaran int64
		err := tx.QueryRowContext(c, `
			SELECT p.id, np.nama, m.nama, pm.harga_pasaran FROM produk_merk pm
			JOIN produk p ON p.id = pm.produk_id
			JOIN nama_produk np ON np.id = p.nama_produk_id
			JOIN merk m ON m.id = pm.merk_id
			WHERE pm.id = ? AND p.store_id = ?`, it.ProdukMerkID, katalogID).Scan(&produkID, &nama, &merk, &hargaPasaran)
		if err == sql.ErrNoRows {
			api.Error(c, api.BadRequest("Barang di keranjang tidak ditemukan di katalog"))
			return
		}
		if err != nil {
			api.Error(c, err)
			return
		}

		saringBarcode, bargs := "", []any{it.ProdukMerkID, storeID}
		var pilihan []string
		perBarcode := map[string]int{}
		if len(it.BarcodeQty) > 0 {
			jumlah := 0
			for _, b := range it.BarcodeQty {
				bc := strings.TrimSpace(b.Barcode)
				if bc == "" || b.Qty < 1 {
					api.Error(c, api.BadRequest("Jumlah per barcode minimal 1"))
					return
				}
				if _, ada := perBarcode[bc]; !ada {
					pilihan = append(pilihan, bc)
				}
				perBarcode[bc] += b.Qty
				jumlah += b.Qty
			}
			if jumlah != it.Qty {
				api.Error(c, api.BadRequest(fmt.Sprintf("Jumlah per barcode %s %s (%d) tidak sama dengan Pcs (%d)", nama, merk, jumlah, it.Qty)))
				return
			}
		}
		for _, bc := range it.BarcodeBatchList {
			if len(perBarcode) > 0 {
				break
			}
			if bc = strings.TrimSpace(bc); bc != "" {
				pilihan = append(pilihan, bc)
			}
		}
		if len(pilihan) == 0 && it.BarcodeBatch != nil && strings.TrimSpace(*it.BarcodeBatch) != "" {
			pilihan = []string{strings.TrimSpace(*it.BarcodeBatch)}
		}
		if len(pilihan) > 0 {
			saringBarcode = " AND barcode IN (?" + strings.Repeat(", ?", len(pilihan)-1) + ")"
			for _, bc := range pilihan {
				bargs = append(bargs, bc)
			}
		}
		rows, err := tx.QueryContext(c, `
			SELECT id, sisa, harga_modal, barcode FROM stok_masuk
			WHERE produk_merk_id = ? AND store_id = ? AND sisa > 0`+saringBarcode+`
			ORDER BY tanggal_masuk, created_at
			FOR UPDATE`, bargs...)
		if err != nil {
			api.Error(c, err)
			return
		}
		var batches []batch
		tersedia := 0
		for rows.Next() {
			var bt batch
			if err := rows.Scan(&bt.id, &bt.sisa, &bt.hargaModal, &bt.barcode); err != nil {
				rows.Close()
				api.Error(c, err)
				return
			}
			batches = append(batches, bt)
			tersedia += bt.sisa
		}
		rows.Close()
		// Putar ulang penjualan offline: barang sudah keluar dari toko, jadi kekurangan stok dibebankan ke batch
		// terakhir (sisanya jadi minus) dan ditandai untuk dicek. Penjualan biasa tetap ditolak.
		kurang := 0
		var akhir batch
		if tersedia < it.Qty {
			if !api.PutarUlangOffline(c) {
				if saringBarcode != "" {
					api.Error(c, api.Conflict(fmt.Sprintf("Stok %s %s barcode %s tidak cukup (sisa %d)", nama, merk,
						strings.Join(pilihan, ", "), tersedia)))
					return
				}
				api.Error(c, api.Conflict(fmt.Sprintf("Stok %s %s tidak cukup (sisa %d)", nama, merk, tersedia)))
				return
			}
			kurang = it.Qty - tersedia
			err := tx.QueryRowContext(c, `
				SELECT id, sisa, harga_modal, barcode FROM stok_masuk WHERE produk_merk_id = ? AND store_id = ?
				ORDER BY tanggal_masuk DESC, created_at DESC LIMIT 1 FOR UPDATE`, it.ProdukMerkID, storeID).
				Scan(&akhir.id, &akhir.sisa, &akhir.hargaModal, &akhir.barcode)
			if err == sql.ErrNoRows {
				api.Error(c, api.Conflict(fmt.Sprintf("%s %s belum pernah punya stok di toko ini", nama, merk)))
				return
			}
			if err != nil {
				api.Error(c, err)
				return
			}
		}

		itemID := uuid.NewString()
		var modalTotal int64
		type pakai struct {
			bt  batch
			qty int
		}
		var dipakai []pakai
		// Pcs per barcode: stok diambil dari barcode masing-masing (FIFO di dalam barcode itu).
		cukupPerBarcode := len(perBarcode) > 0 && kurang == 0
		if cukupPerBarcode {
			sisaBc := map[string]int{}
			for _, bt := range batches {
				sisaBc[bt.barcode] += bt.sisa
			}
			for _, bc := range pilihan {
				if sisaBc[bc] < perBarcode[bc] {
					if !api.PutarUlangOffline(c) {
						api.Error(c, api.Conflict(fmt.Sprintf("Stok %s %s barcode %s tidak cukup (sisa %d)", nama, merk, bc, sisaBc[bc])))
						return
					}
					cukupPerBarcode = false // putar ulang offline: pakai FIFO biasa di antara barcode yang dipilih
				}
			}
		}
		if cukupPerBarcode {
			for _, bc := range pilihan {
				butuh := perBarcode[bc]
				for _, bt := range batches {
					if butuh == 0 {
						break
					}
					if bt.barcode != bc {
						continue
					}
					q := min(butuh, bt.sisa)
					dipakai = append(dipakai, pakai{bt, q})
					modalTotal += int64(q) * bt.hargaModal
					butuh -= q
				}
			}
		} else {
			butuh := it.Qty
			for _, bt := range batches {
				if butuh == 0 {
					break
				}
				q := min(butuh, bt.sisa)
				dipakai = append(dipakai, pakai{bt, q})
				modalTotal += int64(q) * bt.hargaModal
				butuh -= q
			}
		}
		if kurang > 0 {
			dipakai = append(dipakai, pakai{akhir, kurang})
			modalTotal += int64(kurang) * akhir.hargaModal
		}

		if _, err := tx.ExecContext(c, `
			INSERT INTO penjualan_item (id, penjualan_id, produk_merk_id, nama_produk, mobil, merk, barcode,
			                            qty, harga_satuan, total, modal_total, harga_pasaran)
			VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
			itemID, id, it.ProdukMerkID, nama, mobil[produkID], merk, katalog.BarcodeNota(dipakai[0].bt.barcode, aturan),
			it.Qty, it.HargaSatuan, totalBaris(it.Qty, it.HargaSatuan, it.Total), modalTotal, positifOrNil(hargaPasaran)); err != nil {
			api.Error(c, err)
			return
		}
		for _, p := range dipakai {
			if _, err := tx.ExecContext(c, `UPDATE stok_masuk SET sisa = sisa - ? WHERE id = ?`, p.qty, p.bt.id); err != nil {
				api.Error(c, err)
				return
			}
			if _, err := tx.ExecContext(c, `
				INSERT INTO penjualan_item_stok (id, item_id, stok_masuk_id, qty, harga_modal) VALUES (?, ?, ?, ?, ?)`,
				uuid.NewString(), itemID, p.bt.id, p.qty, p.bt.hargaModal); err != nil {
				api.Error(c, err)
				return
			}
		}
		if kurang > 0 {
			if _, err := tx.ExecContext(c, `
				INSERT INTO stok_minus (id, store_id, produk_merk_id, penjualan_id, qty) VALUES (?, ?, ?, ?, ?)`,
				uuid.NewString(), storeID, it.ProdukMerkID, id, kurang); err != nil {
				api.Error(c, err)
				return
			}
		}
	}

	if err := tx.Commit(); err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{"id": id, "no_nota": noNota, "total": total, "kembalian": kembalian, "sisa_hutang": sisaHutang})
}

// positifOrNil: harga pasaran 0 artinya belum diisi, disimpan NULL supaya laporan memakai harga jual.
func positifOrNil(v int64) any {
	if v <= 0 {
		return nil
	}
	return v
}
