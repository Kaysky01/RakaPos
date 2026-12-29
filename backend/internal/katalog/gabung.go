package katalog

import (
	"context"
	"database/sql"
	"fmt"
	"strings"

	"github.com/gin-gonic/gin"

	"github.com/rakapos/backend/internal/api"
)

// maksGabung: batas barang sekali gabung, supaya centang satu halaman tidak sengaja jadi satu barang.
const maksGabung = 20

// tabelIkutMerk: tabel yang barisnya cukup dipindah ke merk tujuan. Tabel dengan kunci unik per merk ditangani
// sendiri di gabungMerk (TestGabungProduk memastikan tidak ada tabel yang terlewat).
var tabelIkutMerk = []string{"stok_masuk", "penjualan_item", "order_item", "retur_sales", "retur_customer",
	"kirim_toko_item", "minta_toko", "stok_minus"}

// gabungProduk: POST /produk/:id/gabung {produk: [id, ...]}. Barang yang tercatat dobel dijadikan satu ke :id.
// Stok (barcode lama tetap bisa di-scan), riwayat nota, order, dan harga ikut pindah; barang asalnya dihapus. Nama,
// mobil, dan harga yang sudah terisi di :id tidak berubah.
func (h *Handler) gabungProduk(c *gin.Context) {
	var b struct {
		Produk []string `json:"produk"`
	}
	if !api.Bind(c, &b) {
		return
	}
	tujuan, storeID := c.Param("id"), api.KatalogID(c)
	var asal []string
	sudah := map[string]bool{tujuan: true}
	for _, id := range b.Produk {
		if !sudah[id] {
			sudah[id] = true
			asal = append(asal, id)
		}
	}
	err := h.tx(c, func(tx *sql.Tx) error {
		if len(asal) == 0 {
			return api.BadRequest("Pilih minimal 2 barang untuk digabung")
		}
		if len(asal) >= maksGabung {
			return api.BadRequest(fmt.Sprintf("Maksimal %d barang sekali gabung", maksGabung))
		}
		for _, id := range append([]string{tujuan}, asal...) {
			var x string
			err := tx.QueryRowContext(c, `SELECT id FROM produk WHERE id = ? AND store_id = ? FOR UPDATE`, id, storeID).Scan(&x)
			if err == sql.ErrNoRows {
				return api.NotFound("Barang tidak ditemukan. Muat ulang katalog lalu coba lagi")
			}
			if err != nil {
				return err
			}
			// Hitungan opname dibuat per merk; kalau merknya digabung di tengah hitungan, selisih stoknya salah.
			var no string
			err = tx.QueryRowContext(c, `SELECT o.no_opname FROM stok_opname o JOIN stok_opname_item i ON i.opname_id = o.id
				JOIN produk_merk pm ON pm.id = i.produk_merk_id WHERE o.status = 'draft' AND pm.produk_id = ? LIMIT 1`, id).Scan(&no)
			if err == nil {
				return api.Conflict("Barang ini sedang dihitung di stok opname " + no + ". Selesaikan atau batalkan opname itu dulu")
			}
			if err != sql.ErrNoRows {
				return err
			}
		}
		for _, id := range asal {
			if err := gabungSatu(c, tx, storeID, tujuan, id); err != nil {
				return err
			}
		}
		return hitungIdealProduk(c, tx, storeID, tujuan)
	})
	if err != nil {
		api.Error(c, err)
		return
	}
	h.getProdukByID(c, tujuan)
}

// gabungSatu memindahkan isi satu barang ke tujuan lalu menghapus barang asalnya.
func gabungSatu(ctx context.Context, tx *sql.Tx, storeID, tujuan, asal string) error {
	// Kelompok merk ikut pindah bersama anggotanya.
	if _, err := tx.ExecContext(ctx, `UPDATE kelompok_merk SET produk_id = ? WHERE produk_id = ?`, tujuan, asal); err != nil {
		return err
	}
	type pasangan struct {
		dari string
		ke   sql.NullString // merk yang sama di barang tujuan
	}
	rows, err := tx.QueryContext(ctx, `SELECT a.id, t.id FROM produk_merk a
		LEFT JOIN produk_merk t ON t.produk_id = ? AND t.merk_id = a.merk_id WHERE a.produk_id = ? FOR UPDATE`, tujuan, asal)
	if err != nil {
		return err
	}
	defer rows.Close()
	var merk []pasangan
	for rows.Next() {
		var p pasangan
		if err := rows.Scan(&p.dari, &p.ke); err != nil {
			return err
		}
		merk = append(merk, p)
	}
	if err := rows.Err(); err != nil {
		return err
	}
	for _, p := range merk {
		if p.ke.Valid {
			err = gabungMerk(ctx, tx, p.dari, p.ke.String)
		} else {
			_, err = tx.ExecContext(ctx, `UPDATE produk_merk SET produk_id = ? WHERE id = ?`, tujuan, p.dari)
		}
		if err != nil {
			return err
		}
	}
	if _, err := tx.ExecContext(ctx, `DELETE k FROM kelompok_merk k LEFT JOIN produk_merk pm ON pm.kelompok_id = k.id
		WHERE k.produk_id = ? AND pm.id IS NULL`, tujuan); err != nil {
		return err
	}
	if _, err := tx.ExecContext(ctx, `UPDATE produk t JOIN produk a ON a.id = ? SET t.note = a.note
		WHERE t.id = ? AND COALESCE(t.note, '') = ''`, asal, tujuan); err != nil {
		return err
	}
	var namaAsal, namaTujuan string
	if err := tx.QueryRowContext(ctx, `SELECT a.nama_produk_id, t.nama_produk_id FROM produk a JOIN produk t ON t.id = ? WHERE a.id = ?`,
		tujuan, asal).Scan(&namaAsal, &namaTujuan); err != nil {
		return err
	}
	if _, err := tx.ExecContext(ctx, `DELETE FROM produk WHERE id = ? AND store_id = ?`, asal, storeID); err != nil {
		return err
	}
	return gabungNama(ctx, tx, namaAsal, namaTujuan)
}

// gabungMerk memindahkan semua data merk `dari` ke merk `ke` (merk yang sama di barang tujuan) lalu menghapusnya.
func gabungMerk(ctx context.Context, tx *sql.Tx, dari, ke string) error {
	for _, t := range tabelIkutMerk {
		if _, err := tx.ExecContext(ctx, `UPDATE `+t+` SET produk_merk_id = ? WHERE produk_merk_id = ?`, ke, dari); err != nil {
			return err
		}
	}
	for _, q := range []struct {
		sql  string
		args []any
	}{
		// Opname yang sudah selesai: hasil hitung keduanya dijumlah.
		{`UPDATE stok_opname_item t JOIN stok_opname_item a ON a.opname_id = t.opname_id AND a.produk_merk_id = ?
			SET t.stok_sistem = t.stok_sistem + a.stok_sistem,
			    t.stok_fisik = IF(t.stok_fisik IS NULL AND a.stok_fisik IS NULL, NULL, COALESCE(t.stok_fisik, 0) + COALESCE(a.stok_fisik, 0)),
			    t.selisih = IF(t.selisih IS NULL AND a.selisih IS NULL, NULL, COALESCE(t.selisih, 0) + COALESCE(a.selisih, 0)),
			    t.nilai_selisih = IF(t.nilai_selisih IS NULL AND a.nilai_selisih IS NULL, NULL, COALESCE(t.nilai_selisih, 0) + COALESCE(a.nilai_selisih, 0))
			WHERE t.produk_merk_id = ?`, []any{dari, ke}},
		{`DELETE a FROM stok_opname_item a JOIN stok_opname_item t ON t.opname_id = a.opname_id AND t.produk_merk_id = ?
			WHERE a.produk_merk_id = ?`, []any{ke, dari}},
		{`UPDATE stok_opname_item SET produk_merk_id = ? WHERE produk_merk_id = ?`, []any{ke, dari}},
		// Orderan dalam proses antar toko: jumlahnya dijumlah.
		{`UPDATE kirim_draft t JOIN kirim_draft a ON a.store_id = t.store_id AND a.ke_store_id = t.ke_store_id AND a.produk_merk_id = ?
			SET t.qty = t.qty + a.qty WHERE t.produk_merk_id = ?`, []any{dari, ke}},
		{`DELETE a FROM kirim_draft a JOIN kirim_draft t ON t.store_id = a.store_id AND t.ke_store_id = a.ke_store_id AND t.produk_merk_id = ?
			WHERE a.produk_merk_id = ?`, []any{ke, dari}},
		{`UPDATE kirim_draft SET produk_merk_id = ? WHERE produk_merk_id = ?`, []any{ke, dari}},
		// Harga per mobil & harga lainnya: hanya yang belum ada di tujuan.
		{`INSERT IGNORE INTO produk_merk_harga_mobil (produk_merk_id, mobil_id, harga, diubah)
			SELECT ?, mobil_id, harga, diubah FROM produk_merk_harga_mobil WHERE produk_merk_id = ?`, []any{ke, dari}},
		{`INSERT IGNORE INTO produk_merk_harga_lain (produk_merk_id, nama, harga, urutan, diubah)
			SELECT ?, nama, harga, urutan + 100, diubah FROM produk_merk_harga_lain WHERE produk_merk_id = ?`, []any{ke, dari}},
		// Isian yang masih kosong di tujuan dilengkapi dari merk asal.
		{`UPDATE produk_merk t JOIN produk_merk a ON a.id = ?
			SET t.harga_pasaran = a.harga_pasaran, t.harga_pasaran_tanggal = a.harga_pasaran_tanggal,
			    t.harga_pasaran_diubah = a.harga_pasaran_diubah, t.harga_pasaran_otomatis = a.harga_pasaran_otomatis
			WHERE t.id = ? AND t.harga_pasaran = 0`, []any{dari, ke}},
		{`UPDATE produk_merk t JOIN produk_merk a ON a.id = ?
			SET t.modal_manual = a.modal_manual, t.modal_manual_tanggal = a.modal_manual_tanggal
			WHERE t.id = ? AND t.modal_manual IS NULL`, []any{dari, ke}},
		{`UPDATE produk_merk t JOIN produk_merk a ON a.id = ?
			SET t.stok_ideal = a.stok_ideal, t.stok_ideal_tanggal = a.stok_ideal_tanggal, t.stok_ideal_otomatis = 0
			WHERE t.id = ? AND t.stok_ideal_otomatis = 1 AND a.stok_ideal_otomatis = 0 AND a.kelompok_id IS NULL`, []any{dari, ke}},
		{`UPDATE produk_merk t JOIN produk_merk a ON a.id = ?
			SET t.sku = COALESCE(NULLIF(t.sku, ''), a.sku), t.rak = COALESCE(NULLIF(t.rak, ''), a.rak),
			    t.stok_ideal_minimal = GREATEST(t.stok_ideal_minimal, a.stok_ideal_minimal)
			WHERE t.id = ?`, []any{dari, ke}},
		{`UPDATE produk_merk SET stok_ideal = GREATEST(stok_ideal, stok_ideal_minimal) WHERE id = ?`, []any{ke}},
		{`DELETE FROM produk_merk WHERE id = ?`, []any{dari}},
	} {
		if _, err := tx.ExecContext(ctx, q.sql, q.args...); err != nil {
			return err
		}
	}
	return samakanBengkel(ctx, tx, ke)
}

// gabungNama: nama asal yang hanya beda spasi / huruf besar kecil dan sudah tidak dipakai barang lain ikut dihapus dari
// Setting Nama (kata kuncinya dipindah). Nama yang memang berbeda dibiarkan.
func gabungNama(ctx context.Context, tx *sql.Tx, asal, tujuan string) error {
	if asal == tujuan {
		return nil
	}
	var a, t string
	var kunciA, kunciT sql.NullString
	var dipakai bool
	if err := tx.QueryRowContext(ctx, `SELECT a.nama, a.kata_kunci, t.nama, t.kata_kunci, EXISTS (SELECT 1 FROM produk p WHERE p.nama_produk_id = a.id)
		FROM nama_produk a JOIN nama_produk t ON t.id = ? WHERE a.id = ?`, tujuan, asal).Scan(&a, &kunciA, &t, &kunciT, &dipakai); err != nil {
		return err
	}
	if dipakai || !strings.EqualFold(rapikanSpasi(a), rapikanSpasi(t)) {
		return nil
	}
	if kunci := gabungKataKunci(kunciT.String, kunciA.String); kunci != kunciT.String {
		if _, err := tx.ExecContext(ctx, `UPDATE nama_produk SET kata_kunci = ? WHERE id = ?`, kunci, tujuan); err != nil {
			return err
		}
	}
	_, err := tx.ExecContext(ctx, `DELETE FROM nama_produk WHERE id = ?`, asal)
	return err
}

// hitungIdealProduk: stok ideal otomatis dihitung ulang karena penjualan barang yang digabung sekarang jadi satu.
func hitungIdealProduk(ctx context.Context, tx *sql.Tx, storeID, produkID string) error {
	daftar := func(q string) ([]string, error) {
		rows, err := tx.QueryContext(ctx, q, produkID)
		if err != nil {
			return nil, err
		}
		defer rows.Close()
		var out []string
		for rows.Next() {
			var id string
			if err := rows.Scan(&id); err != nil {
				return nil, err
			}
			out = append(out, id)
		}
		return out, rows.Err()
	}
	merk, err := daftar(`SELECT id FROM produk_merk WHERE produk_id = ? AND stok_ideal_otomatis = 1 AND kelompok_id IS NULL`)
	if err != nil {
		return err
	}
	if _, err := HitungStokIdealMerk(ctx, tx, storeID, merk); err != nil {
		return err
	}
	kelompok, err := daftar(`SELECT id FROM kelompok_merk WHERE produk_id = ?`)
	if err != nil {
		return err
	}
	for _, id := range kelompok {
		if _, err := HitungStokIdealKelompok(ctx, tx, storeID, id); err != nil {
			return err
		}
	}
	return nil
}
