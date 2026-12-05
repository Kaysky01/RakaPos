package auth

import (
	"context"
	"database/sql"
)

// Panel: satu kelompok menu/fitur yang bisa diberikan ke akun per toko (tabel akses_panel).
// Peran hanya template awal; pemilik bebas menambah/mengurangi panel tiap akun.
const (
	PanelPenjualan      = "penjualan"       // layar penjualan, bayar bon, retur barang customer
	PanelKasir          = "kasir"           // antrian nota, sahkan pembayaran, batal nota, pengeluaran
	PanelLaporan        = "laporan"         // laporan & grafik
	PanelPembukuan      = "pembukuan"       // omset harian, kas, pengeluaran karyawan
	PanelTransaksi      = "transaksi"       // daftar nota penjualan
	PanelHutangCustomer = "hutang_customer" // lihat hutang customer
	PanelKatalog        = "katalog"         // produk, setting harga, stok ideal, stok opname
	PanelOrder          = "order"           // order ke sales, sudah diorder, terima barang
	PanelNotaSales      = "nota_sales"      // hutang ke sales & pembayarannya
	PanelAntarToko      = "antar_toko"      // kirim/terima stok pusat ⇄ cabang
	PanelKaryawan       = "karyawan"        // daftar karyawan & poin
	PanelPengaturan     = "pengaturan"      // pengaturan umum, setting penjualan, setting kode
	PanelKelolaAkun     = "kelola_akun"     // buat akun & atur aksesnya
)

// InfoPanel: kode panel dan nama tampilannya di Menu Akun.
type InfoPanel struct {
	Kode string `json:"kode"`
	Nama string `json:"nama"`
}

// DaftarPanel: semua panel, urut sesuai tampilan di Menu Akun.
var DaftarPanel = []InfoPanel{
	{PanelPenjualan, "Penjualan"},
	{PanelKasir, "Kasir"},
	{PanelLaporan, "Laporan"},
	{PanelPembukuan, "Pembukuan"},
	{PanelTransaksi, "Transaksi"},
	{PanelHutangCustomer, "Hutang Customer"},
	{PanelKatalog, "Katalog Produk"},
	{PanelOrder, "Order Produk"},
	{PanelNotaSales, "Nota Sales"},
	{PanelAntarToko, "Antar Toko"},
	{PanelKaryawan, "Karyawan"},
	{PanelPengaturan, "Pengaturan"},
	{PanelKelolaAkun, "Kelola Akun"},
}

// PeranKhusus: akses toko yang panelnya sudah diubah manual dari template peran.
const PeranKhusus = "khusus"

func PanelValid(p string) bool {
	for _, d := range DaftarPanel {
		if d.Kode == p {
			return true
		}
	}
	return false
}

// PanelPeran: template panel awal per peran. Admin = semua panel (sama seperti sebelum multi toko).
// Harus sama dengan template di migrasi 000025_akses_toko.
func PanelPeran(peran string) []string {
	switch peran {
	case RoleAdmin:
		out := make([]string, len(DaftarPanel))
		for i, d := range DaftarPanel {
			out[i] = d.Kode
		}
		return out
	case RoleKasir:
		return []string{PanelKasir}
	case RolePenjualan:
		return []string{PanelPenjualan}
	}
	return nil
}

type execer interface {
	ExecContext(ctx context.Context, query string, args ...any) (sql.Result, error)
}

// IsiAksesPeran menulis ulang akses akun di satu toko sesuai template peran (panel lama dihapus).
func IsiAksesPeran(ctx context.Context, tx execer, userID, storeID, peran string) error {
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO akses_toko (user_id, store_id, peran) VALUES (?, ?, ?)
		ON DUPLICATE KEY UPDATE peran = VALUES(peran)`, userID, storeID, peran); err != nil {
		return err
	}
	if _, err := tx.ExecContext(ctx, `DELETE FROM akses_panel WHERE user_id = ? AND store_id = ?`, userID, storeID); err != nil {
		return err
	}
	for _, p := range PanelPeran(peran) {
		if _, err := tx.ExecContext(ctx, `INSERT INTO akses_panel (user_id, store_id, panel) VALUES (?, ?, ?)`,
			userID, storeID, p); err != nil {
			return err
		}
	}
	return nil
}
