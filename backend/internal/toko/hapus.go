package toko

import (
	"database/sql"
	"fmt"
	"strings"

	"github.com/gin-gonic/gin"

	"github.com/rakapos/backend/internal/api"
)

// dataToko: data yang membuat toko tidak boleh dihapus permanen (laporan & riwayat transaksi harus tetap benar).
// Toko yang sudah dipakai cukup dinonaktifkan.
var dataToko = []struct{ tabel, kolom, label string }{
	{"penjualan", "store_id", "penjualan"},
	{"stok_masuk", "store_id", "stok barang"},
	{"produk", "store_id", "produk katalog"},
	{"customer", "store_id", "pelanggan"},
	{"users", "store_id", "akun yang dibuat di toko ini"},
	{"nota_sales", "store_id", "nota sales"},
	{"order_sales", "store_id", "order ke sales"},
	{"order_sales", "untuk_store_id", "order ke sales"},
	{"retur_customer", "store_id", "retur customer"},
	{"retur_sales", "store_id", "retur sales"},
	{"retur_permintaan", "store_id", "permintaan retur"},
	{"pengeluaran", "store_id", "pengeluaran"},
	{"pengeluaran_karyawan", "store_id", "pengeluaran karyawan"},
	{"penarikan_saldo", "store_id", "penarikan / kiriman saldo"},
	{"penarikan_saldo", "ke_store_id", "penarikan / kiriman saldo"},
	{"bayar_bon", "store_id", "pembayaran bon"},
	{"kirim_toko", "dari_store_id", "kiriman antar toko"},
	{"kirim_toko", "ke_store_id", "kiriman antar toko"},
	{"stok_opname", "store_id", "stok opname"},
	{"kehadiran", "store_id", "kehadiran karyawan"},
}

// hapusToko: hapus permanen toko yang belum pernah dipakai (pemilik saja). Toko yang sedang dibuka, pusat yang
// masih punya cabang, dan toko yang sudah punya data transaksi ditolak.
func (h *Handler) hapusToko(c *gin.Context) {
	id := c.Param("id")
	if id == api.StoreID(c) {
		api.Error(c, api.BadRequest("Toko yang sedang dibuka tidak bisa dihapus, pindah ke toko lain dulu"))
		return
	}
	var tipe string
	var kelompok sql.NullString
	err := h.db.QueryRowContext(c, `SELECT tipe, kelompok_id FROM stores WHERE id = ?`, id).Scan(&tipe, &kelompok)
	if err == sql.ErrNoRows {
		api.Error(c, api.NotFound("Toko tidak ditemukan"))
		return
	}
	if err != nil {
		api.Error(c, err)
		return
	}
	if tipe == "pusat" && kelompok.Valid {
		var cabang int
		if err := h.db.QueryRowContext(c, `SELECT COUNT(*) FROM stores WHERE kelompok_id = ? AND id <> ?`,
			kelompok.String, id).Scan(&cabang); err != nil {
			api.Error(c, err)
			return
		}
		if cabang > 0 {
			api.Error(c, api.BadRequest("Hapus dulu semua cabang dari toko pusat ini"))
			return
		}
	}
	var ada []string
	for _, d := range dataToko {
		var n int
		if err := h.db.QueryRowContext(c, fmt.Sprintf("SELECT EXISTS (SELECT 1 FROM `%s` WHERE `%s` = ?)", d.tabel, d.kolom),
			id).Scan(&n); err != nil {
			api.Error(c, err)
			return
		}
		if n > 0 && !strings.Contains(strings.Join(ada, ","), d.label) {
			ada = append(ada, d.label)
		}
	}
	if len(ada) > 0 {
		api.Fail(c, 409, "Toko ini sudah punya data ("+strings.Join(ada, ", ")+
			"), jadi tidak bisa dihapus supaya laporan tetap benar. Nonaktifkan saja tokonya.")
		return
	}

	// Sisa data toko hanya setelan / master kosong / catatan: ikut dihapus. Semua kolom yang menunjuk toko ini
	// dibersihkan dalam satu transaksi (cek FK dimatikan sebentar karena urutan antar tabel setelan bebas).
	conn, err := h.db.Conn(c)
	if err != nil {
		api.Error(c, err)
		return
	}
	defer conn.Close()
	rows, err := conn.QueryContext(c, `
		SELECT TABLE_NAME, COLUMN_NAME FROM information_schema.COLUMNS
		WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME <> 'stores'
		  AND COLUMN_NAME IN ('store_id', 'ke_store_id', 'dari_store_id', 'untuk_store_id')`)
	if err != nil {
		api.Error(c, err)
		return
	}
	type kol struct{ tabel, kolom string }
	var daftar []kol
	for rows.Next() {
		var k kol
		if err := rows.Scan(&k.tabel, &k.kolom); err != nil {
			rows.Close()
			api.Error(c, err)
			return
		}
		daftar = append(daftar, k)
	}
	rows.Close()
	if _, err := conn.ExecContext(c, `SET FOREIGN_KEY_CHECKS = 0`); err != nil {
		api.Error(c, err)
		return
	}
	defer conn.ExecContext(c, `SET FOREIGN_KEY_CHECKS = 1`) //nolint:errcheck
	tx, err := conn.BeginTx(c, nil)
	if err != nil {
		api.Error(c, err)
		return
	}
	defer tx.Rollback()
	for _, k := range daftar {
		if _, err := tx.ExecContext(c, fmt.Sprintf("DELETE FROM `%s` WHERE `%s` = ?", k.tabel, k.kolom), id); err != nil {
			api.Error(c, err)
			return
		}
	}
	if _, err := tx.ExecContext(c, `DELETE FROM stores WHERE id = ?`, id); err != nil {
		api.Error(c, err)
		return
	}
	// Pusat terakhir di regionalnya: regional ikut dihapus.
	if kelompok.Valid {
		if _, err := tx.ExecContext(c, `
			DELETE FROM kelompok_toko WHERE id = ? AND NOT EXISTS (SELECT 1 FROM stores WHERE kelompok_id = ?)`,
			kelompok.String, kelompok.String); err != nil {
			api.Error(c, err)
			return
		}
	}
	if err := tx.Commit(); err != nil {
		api.Error(c, err)
		return
	}
	h.daftarSemua(c)
}
