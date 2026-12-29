package riwayat

import (
	"context"
	"database/sql"
	"strings"

	"github.com/gin-gonic/gin"

	"github.com/rakapos/backend/internal/api"
)

// target: data yang dipotret untuk satu route edit/hapus.
type target struct {
	jenis string // jenis data untuk tampilan
	tabel string
	// dariParam: tabel & jenis ditentukan parameter route (mis. /master/:jenis).
	dariParam func(c *gin.Context) (tabel, jenis string)
	id        func(c *gin.Context) string // default :id
	kunci     string                      // kolom kunci, default "id"
	pembeda   string                      // beberapa baris per kunci: kolom pembeda antar baris
	kv        string                      // potret dari query (nama, nilai) alih-alih SELECT * (setiap ? diisi id)
	tambahan  string                      // query (nama, nilai) tambahan yang digabung ke potret
	judulSQL  string                      // judul data yang mudah dibaca (setiap ? diisi id)
	abaikan   []string
}

func (t target) idDari(c *gin.Context) string {
	if t.id != nil {
		return t.id(c)
	}
	return c.Param("id")
}

func ulang(id string, query string) []any {
	args := make([]any, strings.Count(query, "?"))
	for i := range args {
		args[i] = id
	}
	return args
}

// potret data saat ini; nil kalau datanya tidak ada (belum ada / sudah dihapus).
func (t target) potret(ctx context.Context, db queryer, tabel, id string) (potret, string, error) {
	var p potret
	var err error
	if t.kv != "" {
		p, err = ambilKV(ctx, db, t.kv, ulang(id, t.kv)...)
	} else {
		kunci := t.kunci
		if kunci == "" {
			kunci = "id"
		}
		p, err = ambilBaris(ctx, db, tabel, kunci, id, t.pembeda)
	}
	if err != nil || len(p) == 0 {
		return nil, "", err
	}
	if t.tambahan != "" {
		x, err := ambilKV(ctx, db, t.tambahan, ulang(id, t.tambahan)...)
		if err != nil {
			return nil, "", err
		}
		for k, v := range x {
			p[k] = v
		}
	}
	judul := ""
	if t.judulSQL != "" {
		var j sql.NullString
		if err := db.QueryRowContext(ctx, t.judulSQL, ulang(id, t.judulSQL)...).Scan(&j); err != nil && err != sql.ErrNoRows {
			return nil, "", err
		}
		judul = j.String
	} else {
		for _, k := range []string{"nama", "kode", "no_nota", "keterangan", "username"} {
			if v := p[k]; v != nil && *v != "" {
				judul = *v
				break
			}
		}
	}
	return p, judul, nil
}

func tokoIni(c *gin.Context) string    { return api.StoreID(c) }
func katalogIni(c *gin.Context) string { return api.KatalogID(c) }

const judulMerk = `SELECT CONCAT(np.nama, ' · ', m.nama) FROM produk_merk pm
	JOIN produk p ON p.id = pm.produk_id JOIN nama_produk np ON np.id = p.nama_produk_id JOIN merk m ON m.id = pm.merk_id
	WHERE pm.id = ?`

var (
	tMaster = target{
		dariParam: func(c *gin.Context) (string, string) {
			switch c.Param("jenis") {
			case "produk":
				return "nama_produk", "Nama produk"
			case "mobil":
				return "mobil", "Mobil"
			case "merk":
				return "merk", "Merk"
			case "sales":
				return "sales", "Sales"
			case "rak":
				return "rak", "Rak"
			case "pasaran":
				return "nama_pasaran", "Nama pasaran"
			}
			return "", ""
		},
	}
	tProduk = target{
		jenis: "Produk", tabel: "produk",
		kv: `SELECT 'nama', np.nama FROM produk p JOIN nama_produk np ON np.id = p.nama_produk_id WHERE p.id = ?
			UNION ALL SELECT 'note', p.note FROM produk p WHERE p.id = ?
			UNION ALL SELECT 'mobil', (SELECT GROUP_CONCAT(m.nama ORDER BY x.urutan, m.nama SEPARATOR ', ')
			                           FROM produk_mobil x JOIN mobil m ON m.id = x.mobil_id WHERE x.produk_id = p.id)
			          FROM produk p WHERE p.id = ?`,
		judulSQL: `SELECT np.nama FROM produk p JOIN nama_produk np ON np.id = p.nama_produk_id WHERE p.id = ?`,
	}
	// Gabung barang dobel: yang dicatat barang tujuannya, dengan stok per merk sebelum & sesudah digabung.
	tGabung = target{
		jenis: "Gabung barang", tabel: "produk", kv: tProduk.kv, judulSQL: tProduk.judulSQL,
		tambahan: `SELECT CONCAT('Stok ', m.nama), CAST(COALESCE(SUM(s.sisa), 0) AS CHAR) FROM produk_merk pm
			JOIN merk m ON m.id = pm.merk_id LEFT JOIN stok_masuk s ON s.produk_merk_id = pm.id
			WHERE pm.produk_id = ? GROUP BY pm.id, m.nama`,
	}
	tMerk = target{
		jenis: "Merk produk", tabel: "produk_merk",
		tambahan: `SELECT CONCAT('Harga ', m.nama), CAST(h.harga AS CHAR) FROM produk_merk_harga_mobil h
			JOIN mobil m ON m.id = h.mobil_id WHERE h.produk_merk_id = ?
			UNION ALL SELECT CONCAT('Harga ', l.nama), CAST(l.harga AS CHAR) FROM produk_merk_harga_lain l
			WHERE l.produk_merk_id = ?`,
		judulSQL: judulMerk,
		abaikan:  []string{"stok_ideal_tanggal"},
	}
	tKelompok = target{
		jenis: "Kelompok merk", tabel: "kelompok_merk",
		judulSQL: `SELECT CONCAT(np.nama, ' · kelompok ', k.nama) FROM kelompok_merk k
			JOIN produk p ON p.id = k.produk_id JOIN nama_produk np ON np.id = p.nama_produk_id WHERE k.id = ?`,
		abaikan: []string{"stok_ideal_tanggal"},
	}
	tStok = target{
		jenis: "Stok barang", tabel: "stok_masuk",
		judulSQL: `SELECT CONCAT(np.nama, ' · ', m.nama, ' · ', s.barcode) FROM stok_masuk s
			JOIN produk_merk pm ON pm.id = s.produk_merk_id JOIN produk p ON p.id = pm.produk_id
			JOIN nama_produk np ON np.id = p.nama_produk_id JOIN merk m ON m.id = pm.merk_id WHERE s.id = ?`,
	}
	tToko       = target{jenis: "Pengaturan toko", tabel: "stores", id: tokoIni}
	tAturanKode = target{jenis: "Aturan barcode", tabel: "stores", id: katalogIni}
	tAkun       = target{jenis: "Akun", tabel: "users"}
)

// sasaran: route edit/hapus yang dicatat riwayatnya.
var sasaran = map[string]target{
	// Katalog
	"PUT /api/v1/master/:jenis/:id":    tMaster,
	"DELETE /api/v1/master/:jenis/:id": tMaster,
	"PUT /api/v1/produk/:id":           tProduk,
	"DELETE /api/v1/produk/:id":        tProduk,
	"POST /api/v1/produk/:id/gabung":   tGabung,
	"PUT /api/v1/produk-merk/:id":      tMerk,
	"DELETE /api/v1/produk-merk/:id":   tMerk,
	"PUT /api/v1/kelompok/:id":         tKelompok,
	"DELETE /api/v1/kelompok/:id":      tKelompok,
	"PUT /api/v1/stok/:id":             tStok,
	"DELETE /api/v1/stok/:id":          tStok,
	"PUT /api/v1/setting/harga-pasaran": {jenis: "Setting harga pasaran", tabel: "setting_harga_pasaran",
		kunci: "store_id", id: katalogIni},
	"PUT /api/v1/setting/stok-ideal": {jenis: "Setting stok ideal", tabel: "setting_stok_ideal",
		kunci: "store_id", id: katalogIni},
	"PUT /api/v1/antar-toko/:id/info": {jenis: "Surat kirim antar toko", tabel: "kirim_toko",
		judulSQL: `SELECT no_kirim FROM kirim_toko WHERE id = ?`},
	"PUT /api/v1/setting/pembulatan-modal": {jenis: "Pembulatan tampilan modal", tabel: "stores", id: katalogIni},
	"PUT /api/v1/setting/kode-harga": {jenis: "Kode harga modal", tabel: "kode_harga", kunci: "store_id", pembeda: "jenis",
		id: katalogIni, tambahan: `SELECT 'kode_acak_modal', CAST(kode_acak_modal AS CHAR) FROM stores WHERE id = ?`},
	"PUT /api/v1/setting/barcode": tAturanKode,

	// Toko & penjualan
	"PUT /api/v1/customer/:id":            {jenis: "Customer", tabel: "customer"},
	"DELETE /api/v1/customer/:id":         {jenis: "Customer", tabel: "customer"},
	"PUT /api/v1/toko":                    tToko,
	"PUT /api/v1/toko/komputer":           tToko,
	"PUT /api/v1/toko/penjualan":          tToko,
	"PUT /api/v1/setting/harga-modal":     {jenis: "Setting harga modal", tabel: "stores", id: katalogIni},
	"PUT /api/v1/toko/logo":               tToko,
	"DELETE /api/v1/toko/logo":            tToko,
	"PUT /api/v1/karyawan/poin":           tToko,
	"PUT /api/v1/poin/setting":            tToko,
	"DELETE /api/v1/poin/perhitungan/:id": {jenis: "Perhitungan point", tabel: "poin_perhitungan", judulSQL: `SELECT nama FROM poin_perhitungan WHERE id = ?`},
	"DELETE /api/v1/iklan/:id":            {jenis: "Iklan", tabel: "iklan"},
	"PUT /api/v1/karyawan/:id/gaji":       {jenis: "Gaji karyawan", tabel: "users"},
	"PUT /api/v1/karyawan/:id":            {jenis: "Karyawan", tabel: "users"},
	"DELETE /api/v1/karyawan/:id":         {jenis: "Karyawan", tabel: "users"},
	"PUT /api/v1/kehadiran/:id/potong": {jenis: "Potong gaji (tidak hadir)", tabel: "kehadiran",
		judulSQL: `SELECT CONCAT(u.nama, ' · ', k.tanggal) FROM kehadiran k JOIN users u ON u.id = k.karyawan_id WHERE k.id = ?`},
	"DELETE /api/v1/transaksi/:id": {jenis: "Nota penjualan", tabel: "penjualan"},
	"DELETE /api/v1/transaksi/item/:id": {jenis: "Barang di nota", tabel: "penjualan_item",
		judulSQL: `SELECT CONCAT(COALESCE(pj.no_nota, ''), ' · ', i.nama_produk, ' · ', i.merk) FROM penjualan_item i
			JOIN penjualan pj ON pj.id = i.penjualan_id WHERE i.id = ?`},

	// Kas & pembukuan
	"DELETE /api/v1/pengeluaran/:id": {jenis: "Pengeluaran", tabel: "pengeluaran"},
	"DELETE /api/v1/pengeluaran-karyawan/:id": {jenis: "Pengeluaran karyawan", tabel: "pengeluaran_karyawan",
		judulSQL: `SELECT CONCAT(u.nama, ' · ', pk.jenis) FROM pengeluaran_karyawan pk JOIN users u ON u.id = pk.karyawan_id WHERE pk.id = ?`},
	"DELETE /api/v1/penarikan-saldo/:id": {jenis: "Penarikan saldo", tabel: "penarikan_saldo",
		judulSQL: `SELECT CONCAT('Penarikan ', metode, ' ', jumlah) FROM penarikan_saldo WHERE id = ?`},

	// Order
	"DELETE /api/v1/order/:id": {jenis: "Order ke sales", tabel: "order_sales",
		judulSQL: `SELECT CONCAT('Order ke ', sa.nama) FROM order_sales o JOIN sales sa ON sa.id = o.sales_id WHERE o.id = ?`},
	"PUT /api/v1/order-item/:id": {jenis: "Barang di order", tabel: "order_item",
		judulSQL: `SELECT CONCAT(np.nama, ' · ', m.nama) FROM order_item oi JOIN produk_merk pm ON pm.id = oi.produk_merk_id
			JOIN produk p ON p.id = pm.produk_id JOIN nama_produk np ON np.id = p.nama_produk_id JOIN merk m ON m.id = pm.merk_id
			WHERE oi.id = ?`},
	"DELETE /api/v1/order-item/:id": {jenis: "Barang di order", tabel: "order_item",
		judulSQL: `SELECT CONCAT(np.nama, ' · ', m.nama) FROM order_item oi JOIN produk_merk pm ON pm.id = oi.produk_merk_id
			JOIN produk p ON p.id = pm.produk_id JOIN nama_produk np ON np.id = p.nama_produk_id JOIN merk m ON m.id = pm.merk_id
			WHERE oi.id = ?`},

	// Akun, akses, toko
	"PUT /api/v1/akun/:id":    tAkun,
	"DELETE /api/v1/akun/:id": tAkun,
	"PUT /api/v1/akun/:id/akses": {jenis: "Akses akun", tabel: "akses_toko",
		kv: `SELECT '#akun', id FROM users WHERE id = ?
			UNION ALL SELECT CONCAT('Akses ', s.nama), COALESCE(GROUP_CONCAT(ap.panel ORDER BY ap.panel SEPARATOR ', '), '')
			FROM akses_toko a JOIN stores s ON s.id = a.store_id
			LEFT JOIN akses_panel ap ON ap.user_id = a.user_id AND ap.store_id = a.store_id
			WHERE a.user_id = ? GROUP BY a.store_id, s.nama`,
		judulSQL: `SELECT nama FROM users WHERE id = ?`,
		abaikan:  []string{"#akun"}},
	"POST /api/v1/sinkron-masalah/:id/lewati": {jenis: "Transaksi offline ditolak", tabel: "sinkron_masalah",
		judulSQL: `SELECT CONCAT(user_nama, ' · ', rute) FROM sinkron_masalah WHERE id = ?`},
	"POST /api/v1/stok-minus/:id/selesai": {jenis: "Stok minus", tabel: "stok_minus",
		judulSQL: `SELECT CONCAT(np.nama, ' · ', m.nama) FROM stok_minus x JOIN produk_merk pm ON pm.id = x.produk_merk_id
			JOIN produk p ON p.id = pm.produk_id JOIN nama_produk np ON np.id = p.nama_produk_id JOIN merk m ON m.id = pm.merk_id
			WHERE x.id = ?`},
	"DELETE /api/v1/server-lokal/:id":      {jenis: "Server lokal", tabel: "server_lokal", abaikan: []string{"kunci_hash"}},
	"PUT /api/v1/kelola-toko/:id":          {jenis: "Toko", tabel: "stores"},
	"PUT /api/v1/kelola-toko/regional/:id": {jenis: "Regional", tabel: "kelompok_toko", judulSQL: `SELECT nama FROM kelompok_toko WHERE id = ?`},
	"PUT /api/v1/kelompok-toko/cabang/:id": {jenis: "Toko", tabel: "stores"},
}

// dilewati: route tulis yang sengaja tidak dicatat di riwayat ubah (dicek test supaya route baru tidak terlupa).
var dilewati = map[string]string{
	"PUT /api/v1/auth/password":      "bukan perubahan data toko",
	"POST /api/v1/auth/toko":         "pindah toko",
	"PUT /api/v1/tampilan/:terminal": "layar pelanggan sementara",

	"POST /api/v1/master/:jenis":                   "data baru",
	"POST /api/v1/produk":                          "data baru",
	"POST /api/v1/produk/:id/merk":                 "data baru",
	"POST /api/v1/produk/:id/kelompok":             "data baru",
	"POST /api/v1/produk-merk/:id/stok":            "data baru",
	"POST /api/v1/katalog/import":                  "data baru (impor)",
	"POST /api/v1/customer":                        "data baru",
	"POST /api/v1/karyawan":                        "data baru",
	"POST /api/v1/karyawan/:id/bayar-gaji":         "transaksi",
	"POST /api/v1/recycle-bin/:id/pulihkan":        "pemulihan dari Recycle bin (data kembali seperti sebelum dihapus)",
	"DELETE /api/v1/recycle-bin/:id":               "hapus permanen isi Recycle bin",
	"POST /api/v1/penjualan-bersihkan":             "hapus data penjualan uji coba (butuh password; jumlah nota di respons)",
	"POST /api/v1/poin/perhitungan":                "data baru / timpa rumus bernama sama",
	"POST /api/v1/akun":                            "data baru",
	"POST /api/v1/iklan":                           "data baru",
	"POST /api/v1/sinkron/kirim":                   "transaksi offline (diputar ulang, tercatat di sinkron_terima)",
	"POST /api/v1/sinkron-masalah/:id/coba":        "transaksi offline (diputar ulang)",
	"POST /api/v1/server-lokal":                    "data baru (kunci server lokal)",
	"POST /api/v1/kelola-toko":                     "data baru",
	"DELETE /api/v1/kelola-toko/:id":               "toko kosong (belum ada data) dihapus permanen",
	"POST /api/v1/kelompok-toko/cabang":            "data baru",
	"PUT /api/v1/kelompok-toko":                    "ganti nama regional",
	"POST /api/v1/order":                           "data baru",
	"POST /api/v1/antar-toko":                      "transaksi (tercatat di surat kirim)",
	"POST /api/v1/antar-toko/:id/terima":           "transaksi (tercatat di surat kirim)",
	"POST /api/v1/antar-toko/:id/batal":            "transaksi (tercatat di surat kirim)",
	"POST /api/v1/antar-toko/permintaan":           "permintaan barang (tercatat di daftar permintaan)",
	"POST /api/v1/antar-toko/permintaan/:id/batal": "permintaan barang (status tercatat di daftar permintaan)",
	"POST /api/v1/antar-toko/permintaan/kirim":     "transaksi (tercatat di surat kirim)",
	"POST /api/v1/antar-toko/retur":                "transaksi (tercatat di surat kirim)",
	"POST /api/v1/antar-toko/draft":                "orderan dalam proses (belum transaksi; tercatat di surat kirim saat dikirim)",
	"POST /api/v1/antar-toko/draft/import":         "orderan dalam proses (belum transaksi; tercatat di surat kirim saat dikirim)",
	"POST /api/v1/antar-toko/draft/laba":           "orderan dalam proses (belum transaksi; tercatat di surat kirim saat dikirim)",
	"POST /api/v1/antar-toko/draft/kirim":          "transaksi (tercatat di surat kirim)",
	"PUT /api/v1/antar-toko/draft/:id":             "orderan dalam proses (belum transaksi; tercatat di surat kirim saat dikirim)",
	"DELETE /api/v1/antar-toko/draft/:id":          "orderan dalam proses (belum transaksi; tercatat di surat kirim saat dikirim)",
	"PUT /api/v1/antar-toko/laba-massal":           "settingan laba massal (alat bantu isi laba)",
	"DELETE /api/v1/antar-toko/laba-massal/:id":    "settingan laba massal (alat bantu isi laba)",
	"POST /api/v1/pengeluaran":                     "transaksi",
	"POST /api/v1/pengeluaran-karyawan":            "transaksi",
	"POST /api/v1/pengeluaran-karyawan/harian":     "transaksi",
	"POST /api/v1/penarikan-saldo":                 "transaksi",
	"POST /api/v1/penarikan-saldo/:id/terima":      "transaksi",
	"POST /api/v1/penjualan":                       "transaksi",
	"POST /api/v1/penjualan/kirim":                 "transaksi",
	"POST /api/v1/kasir/:id/bayar":                 "transaksi",
	"POST /api/v1/kasir/:id/batal":                 "transaksi (alasan batal tersimpan di nota)",
	"POST /api/v1/hutang-customer/:id/bayar":       "transaksi",
	"POST /api/v1/retur-customer":                  "transaksi",
	"POST /api/v1/retur-customer/minta":            "transaksi (menunggu ACC kasir)",
	"POST /api/v1/kasir/retur/:id/setujui":         "transaksi",
	"POST /api/v1/kasir/retur/:id/tolak":           "transaksi",
	"POST /api/v1/kasir/bayar-bon/:id/selesai":     "transaksi (pengesahan bayar bon di kasir)",
	"POST /api/v1/retur-sales":                     "transaksi",
	"POST /api/v1/nota-sales/:id/bayar":            "transaksi",
	"POST /api/v1/order/:id/terima":                "transaksi",
	"POST /api/v1/stok-opname":                     "stok opname tercatat sendiri",
	"PUT /api/v1/stok-opname/:id":                  "stok opname tercatat sendiri",
	"POST /api/v1/stok-opname/:id/selesai":         "stok opname tercatat sendiri",
	"POST /api/v1/stok-opname/:id/batal":           "stok opname tercatat sendiri",
	"POST /api/v1/harga-pasaran/update":            "perhitungan otomatis",
	"POST /api/v1/harga-modal/massal":              "ubah massal banyak merk (jumlah merk tercatat di respons)",
	"POST /api/v1/harga-pasaran/usulan":            "perubahan massal dari usulan",
	"POST /api/v1/setting/barcode/samakan":         "perubahan massal",
}

// labelKolom: nama kolom yang mudah dibaca.
var label = map[string]string{
	"nama": "Nama", "alamat": "Alamat", "telp": "Telepon", "catatan": "Catatan", "kategori": "Kategori",
	"no_member": "No member", "note": "Catatan", "mobil": "Mobil", "kata_kunci": "Kata kunci",
	"kode_barcode": "Kode barcode", "nama_layar": "Nama di layar", "nama_barcode": "Nama di barcode", "kode": "Kode",
	"harga_pasaran": "Harga pasaran", "harga_pasaran_otomatis": "Harga pasaran otomatis",
	"harga_pasaran_tanggal": "Tanggal harga pasaran", "modal_manual": "Harga modal manual",
	"modal_manual_tanggal": "Tanggal harga modal manual", "harga_bengkel": "Harga bengkel", "stok_ideal": "Stok ideal",
	"stok_ideal_otomatis": "Stok ideal otomatis", "stok_ideal_minimal": "Stok ideal minimal", "sku": "SKU", "rak": "Rak", "merk_id": "Merk", "kelompok_id": "Kelompok merk",
	"harga_modal": "Harga modal", "jumlah": "Jumlah", "sisa": "Sisa stok", "tanggal_masuk": "Tanggal masuk",
	"barcode": "Barcode", "sales_id": "Sales", "periode_bulan": "Periode", "periode_satuan": "Satuan periode", "perbarui_satuan": "Satuan perbarui", "perbarui_mulai": "Perbarui mulai tanggal", "pembulatan": "Pembulatan",
	"persen_cadangan": "Persen cadangan", "perbarui_bulan": "Perbarui tiap", "huruf": "Huruf", "angka": "Angka",
	"kode_acak_modal": "Kode acak modal", "jumlah_komputer": "Jumlah komputer penjualan", "kunci_pcs": "Kunci edit Pcs", "suara_total": "Suara total transaksi", "suara_retur": "Suara total retur",
	"batas_bon": "Batas bon customer", "batas_nota_bon": "Batas nota bon customer",
	"tampil_nilai_katalog": "Total nilai di katalog", "pelanggan_gabung": "Daftar pelanggan gabung se-regional",
	"iklan_detik": "Lama tampil per gambar (detik)", "modal_pembulatan": "Pembulatan tampilan modal", "koli": "Jumlah koli", "staf_gudang": "Staf gudang", "kurir": "Kurir", "modal_bintang": "Modal ditutup bintang", "tampil_nilai_transaksi": "Total nilai transaksi",
	"tampil_stok_ideal_order": "Kolom stok ideal di Order Produk", "opname_sembunyi_stok": "Sembunyikan stok saat opname",
	"logo_versi": "Logo", "sembunyikan_modal": "Sembunyikan modal", "poin_per_nominal": "Poin per nominal",
	"panjang_kode_produk": "Panjang kode produk", "panjang_kode_mobil": "Panjang kode mobil",
	"panjang_kode_merk": "Panjang kode merk", "panjang_kode_sales": "Panjang kode sales",
	"panjang_kode_acak": "Panjang kode acak", "huruf_kode_asli": "Kode awal merk asli/ori", "gaji_bulanan": "Gaji bulanan", "uang_harian": "Uang harian",
	"username": "Username", "role": "Peran", "is_active": "Aktif", "password": "Password", "pemilik": "Pemilik",
	"aktif": "Aktif", "tipe": "Jenis toko", "qty": "Jumlah", "harga_satuan": "Harga satuan", "keterangan": "Keterangan",
	"metode": "Metode", "deleted_at": "Dihapus",
}

func labelKolom(k string) string {
	if k == "" {
		return ""
	}
	if i := strings.LastIndex(k, " · "); i >= 0 {
		return k[:i] + " · " + labelKolom(k[i+len(" · "):])
	}
	if l, ok := label[k]; ok {
		return l
	}
	if strings.Contains(k, " ") {
		return k // sudah teks (mis. "Harga Avanza", "Akses Cabang A")
	}
	s := strings.ReplaceAll(k, "_", " ")
	return strings.ToUpper(s[:1]) + s[1:]
}
