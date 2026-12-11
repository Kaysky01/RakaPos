// Package sinkron: salinan data toko di server lokal (mode offline).
//
// Server online (VPS) menyajikan data satu toko lewat kunci server lokal; server lokal (MODE=lokal) menarik
// perubahan setiap beberapa menit dan menyimpannya di MySQL lokal, sehingga saat internet mati komputer toko
// tetap bisa login dan melihat harga & stok. Tahap ini server lokal hanya-baca.
package sinkron

import (
	"strings"
)

// Tabel: satu tabel yang disalin ke server lokal.
type Tabel struct {
	Nama string
	PK   []string
	// Lingkup: syarat SQL (alias t) baris milik toko. @toko = toko server lokal, @katalog = toko pusatnya.
	Lingkup string
	// Penuh: dikirim utuh setiap kali (tabel kecil yang lingkupnya bisa berubah, mis. akun yang baru diberi akses).
	Penuh bool
	// BisaHapus: baris bisa dihapus permanen di server, jadi daftar ID-nya dicocokkan berkala.
	BisaHapus bool
	// Transaksi: data transaksi toko yang bisa bertambah saat offline; dimuat ulang dari server online setelah
	// transaksi offline terkirim (supaya tidak dobel dengan versi online-nya).
	Transaksi bool
}

const (
	diKatalog     = `t.store_id = @katalog`
	diToko        = `t.store_id = @toko`
	diProdukPusat = `t.produk_id IN (SELECT p.id FROM produk p WHERE p.store_id = @katalog)`
)

// DaftarTabel: urutan induk dulu baru anak (pemeriksaan foreign key dimatikan saat menyalin, urutan ini
// supaya data tetap rapi kalau sinkron berhenti di tengah).
var DaftarTabel = []Tabel{
	{Nama: "kelompok_toko", PK: []string{"id"}, Penuh: true,
		Lingkup: `t.id = (SELECT s.kelompok_id FROM stores s WHERE s.id = @toko)`},
	{Nama: "stores", PK: []string{"id"}, Penuh: true,
		Lingkup: `t.id IN (SELECT x.id FROM stores x JOIN stores k ON k.id = @katalog
			WHERE x.id = k.id OR (k.kelompok_id IS NOT NULL AND x.kelompok_id = k.kelompok_id))`},
	{Nama: "users", PK: []string{"id"}, Penuh: true,
		Lingkup: `(t.pemilik = 1 OR t.store_id = @toko
			OR EXISTS (SELECT 1 FROM akses_toko a WHERE a.user_id = t.id AND a.store_id = @toko))`},
	{Nama: "akses_toko", PK: []string{"user_id", "store_id"}, Penuh: true, Lingkup: diToko},
	{Nama: "akses_panel", PK: []string{"user_id", "store_id", "panel"}, Penuh: true, Lingkup: diToko},

	{Nama: "nama_produk", PK: []string{"id"}, Lingkup: diKatalog, BisaHapus: true},
	{Nama: "mobil", PK: []string{"id"}, Lingkup: diKatalog, BisaHapus: true},
	{Nama: "merk", PK: []string{"id"}, Lingkup: diKatalog, BisaHapus: true},
	{Nama: "sales", PK: []string{"id"}, Lingkup: diKatalog, BisaHapus: true},
	{Nama: "rak", PK: []string{"id"}, Lingkup: diKatalog, BisaHapus: true},
	{Nama: "nama_pasaran", PK: []string{"id"}, Lingkup: diKatalog, BisaHapus: true},
	{Nama: "produk", PK: []string{"id"}, Lingkup: diKatalog, BisaHapus: true},
	{Nama: "produk_mobil", PK: []string{"id"}, Lingkup: diProdukPusat, BisaHapus: true},
	{Nama: "kelompok_merk", PK: []string{"id"}, Lingkup: diProdukPusat, BisaHapus: true},
	{Nama: "produk_merk", PK: []string{"id"}, Lingkup: diProdukPusat, BisaHapus: true},
	{Nama: "produk_merk_harga_mobil", PK: []string{"produk_merk_id", "mobil_id"}, BisaHapus: true,
		Lingkup: `t.produk_merk_id IN (SELECT pm.id FROM produk_merk pm JOIN produk p ON p.id = pm.produk_id
			WHERE p.store_id = @katalog)`},
	{Nama: "produk_merk_harga_lain", PK: []string{"produk_merk_id", "nama"}, BisaHapus: true,
		Lingkup: `t.produk_merk_id IN (SELECT pm.id FROM produk_merk pm JOIN produk p ON p.id = pm.produk_id
			WHERE p.store_id = @katalog)`},
	{Nama: "kode_harga", PK: []string{"store_id", "jenis", "angka"}, Lingkup: diKatalog, BisaHapus: true},
	{Nama: "setting_harga_pasaran", PK: []string{"store_id"}, Lingkup: diKatalog},
	{Nama: "setting_stok_ideal", PK: []string{"store_id"}, Lingkup: diKatalog},
	// Rumus point per tanggal berlaku: dipakai menghitung "Point Saya" di layar penjualan saat offline.
	{Nama: "poin_aturan", PK: []string{"id"}, Penuh: true, Lingkup: diToko},

	// Pelanggan gabung regional: customer toko lain se-regional ikut disalin supaya bisa dipilih saat offline.
	{Nama: "customer", Transaksi: true, PK: []string{"id"}, Lingkup: `t.store_id IN (SELECT x.id FROM stores s JOIN stores x
		ON x.id = s.id OR (x.kelompok_id = s.kelompok_id AND EXISTS (SELECT 1 FROM kelompok_toko k
			WHERE k.id = s.kelompok_id AND k.pelanggan_gabung = 1)) WHERE s.id = @toko)`},
	{Nama: "stok_masuk", Transaksi: true, PK: []string{"id"}, Lingkup: diToko, BisaHapus: true},
	{Nama: "penjualan", Transaksi: true, PK: []string{"id"}, Lingkup: diToko},
	{Nama: "penjualan_item", Transaksi: true, PK: []string{"id"},
		Lingkup: `t.penjualan_id IN (SELECT pj.id FROM penjualan pj WHERE pj.store_id = @toko)`},
	{Nama: "penjualan_item_stok", Transaksi: true, PK: []string{"id"},
		Lingkup: `t.item_id IN (SELECT i.id FROM penjualan_item i JOIN penjualan pj ON pj.id = i.penjualan_id
			WHERE pj.store_id = @toko)`},
	{Nama: "bayar_bon", Transaksi: true, PK: []string{"id"}, Lingkup: diToko},
	{Nama: "pengeluaran", Transaksi: true, PK: []string{"id"}, Lingkup: diToko, BisaHapus: true},
	{Nama: "retur_customer", Transaksi: true, PK: []string{"id"}, Lingkup: diToko},
	{Nama: "iklan", PK: []string{"id"}, Lingkup: diToko, BisaHapus: true},
}

func cariTabel(nama string) (Tabel, bool) {
	for _, t := range DaftarTabel {
		if t.Nama == nama {
			return t, true
		}
	}
	return Tabel{}, false
}

// lingkupSQL: ganti @toko / @katalog dengan ? beserta argumennya sesuai urutan kemunculan.
func lingkupSQL(lingkup, toko, katalog string) (string, []any) {
	var args []any
	var b strings.Builder
	for i := 0; i < len(lingkup); {
		switch {
		case strings.HasPrefix(lingkup[i:], "@toko"):
			b.WriteString("?")
			args = append(args, toko)
			i += len("@toko")
		case strings.HasPrefix(lingkup[i:], "@katalog"):
			b.WriteString("?")
			args = append(args, katalog)
			i += len("@katalog")
		default:
			b.WriteByte(lingkup[i])
			i++
		}
	}
	return b.String(), args
}

// kolomPK: "`a`, `b`" dengan awalan alias.
func kolomPK(t Tabel, alias string) string {
	out := make([]string, len(t.PK))
	for i, k := range t.PK {
		out[i] = alias + "`" + k + "`"
	}
	return strings.Join(out, ", ")
}

// kunciBaris: nilai PK digabung "|" (pembanding daftar ID).
func kunciBaris(nilai []string) string { return strings.Join(nilai, "|") }
