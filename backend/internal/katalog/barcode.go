package katalog

import (
	"context"
	"crypto/rand"
	"database/sql"
	"fmt"
	"hash/fnv"
	"math/big"
	mrand "math/rand/v2"
	"strings"
	"unicode"
)

// AturanBarcode: panjang tetap tiap segmen barcode stok, berurutan
// produk + mobil + merk + sales + acak (default 3+2+2+2+2 = 11).
// Di nota customer hanya segmen produk+mobil+merk yang dicetak; sales & acak disembunyikan.
type AturanBarcode struct {
	Produk int `json:"produk"`
	Mobil  int `json:"mobil"`
	Merk   int `json:"merk"`
	Sales  int `json:"sales"`
	Acak   int `json:"acak"`
	// HurufAsli: huruf/angka awal kode barcode merk asli/ori, boleh lebih dari satu (mis. "GA"); kode otomatis
	// memakai salah satunya secara acak (kalau habis, huruf lain). Default "G". Hanya untuk merk.
	HurufAsli string `json:"huruf_asli"`
}

var AturanDefault = AturanBarcode{Produk: 3, Mobil: 2, Merk: 2, Sales: 2, Acak: 2, HurufAsli: "G"}

// Batas panjang per segmen. Acak boleh 0 (barcode tiap batch dari sales yang sama jadi kembar).
const (
	minSegmen  = 1
	maksSegmen = 5
	maksAcak   = 4
)

func (a AturanBarcode) Total() int { return a.Produk + a.Mobil + a.Merk + a.Sales + a.Acak }

// Nota: jumlah karakter depan yang boleh dilihat customer (produk + mobil + merk).
func (a AturanBarcode) Nota() int { return a.Produk + a.Mobil + a.Merk }

func (a AturanBarcode) Validasi() error {
	for _, s := range []struct {
		nama string
		n    int
	}{{"produk", a.Produk}, {"mobil", a.Mobil}, {"merk", a.Merk}, {"sales", a.Sales}} {
		if s.n < minSegmen || s.n > maksSegmen {
			return fmt.Errorf("Panjang kode %s harus %d sampai %d karakter", s.nama, minSegmen, maksSegmen)
		}
	}
	if a.Acak < 0 || a.Acak > maksAcak {
		return fmt.Errorf("Panjang kode acak harus 0 sampai %d karakter", maksAcak)
	}
	r := bersih(a.HurufAsli)
	if len(r) < 1 || len(r) > maksHurufAsli || string(r) != a.HurufAsli {
		return fmt.Errorf("Kode awal merk asli/ori harus 1 sampai %d huruf/angka", maksHurufAsli)
	}
	for i := range r {
		if strings.ContainsRune(string(r[:i]), r[i]) {
			return fmt.Errorf("Kode awal merk asli/ori %c ditulis dua kali", r[i])
		}
	}
	return nil
}

const maksHurufAsli = 10

// huruf: daftar kode awal merk asli/ori berurutan (default "G").
func (a AturanBarcode) huruf() string {
	if a.HurufAsli == "" {
		return hurufAsliDefault
	}
	return a.HurufAsli
}

// panjangMaster: panjang kode untuk tabel master (jenis = kunci di `masters`).
func (a AturanBarcode) panjangMaster(jenis string) int {
	switch jenis {
	case "produk":
		return a.Produk
	case "mobil":
		return a.Mobil
	case "merk":
		return a.Merk
	case "sales":
		return a.Sales
	}
	return 0
}

// Querier: *sql.DB atau *sql.Tx.
type Querier interface {
	QueryRowContext(ctx context.Context, query string, args ...any) *sql.Row
}

func LoadAturan(ctx context.Context, q Querier, storeID string) (AturanBarcode, error) {
	var a AturanBarcode
	err := q.QueryRowContext(ctx, `SELECT panjang_kode_produk, panjang_kode_mobil, panjang_kode_merk,
		panjang_kode_sales, panjang_kode_acak, huruf_kode_asli FROM stores WHERE id = ?`, storeID).
		Scan(&a.Produk, &a.Mobil, &a.Merk, &a.Sales, &a.Acak, &a.HurufAsli)
	if err != nil {
		return AturanDefault, err
	}
	if a.Validasi() != nil {
		return AturanDefault, nil
	}
	return a, nil
}

// hurufKode: karakter untuk variasi & kode acak — tanpa 0/O dan 1/I supaya tidak tertukar saat dibaca.
const hurufKode = "23456789ABCDEFGHJKLMNPQRSTUVWXYZ"

func bersih(s string) []rune {
	var out []rune
	for _, r := range strings.ToUpper(s) {
		if r < unicode.MaxASCII && (unicode.IsLetter(r) || unicode.IsDigit(r)) {
			out = append(out, r)
		}
	}
	return out
}

// pas menyamakan kode ke panjang n: huruf besar alfanumerik, dipotong atau ditambah "0" di belakang.
// Dipakai saat menyusun barcode supaya kode lama yang panjangnya beda tetap menghasilkan segmen yang pas.
func pas(kode string, n int) string {
	r := bersih(kode)
	if len(r) > n {
		r = r[:n]
	}
	for len(r) < n {
		r = append(r, '0')
	}
	return string(r)
}

// kodeDasar: kode n karakter dari nama, campuran huruf dan angka. Bagian depan huruf dari nama (huruf depan tiap
// kata, lalu sisa huruf kata pertama), bagian belakang angka 2-9 yang tetap untuk nama yang sama
// ("Kampas Rem" → KR + 1 angka, "Avanza" → A + 1 angka). Panjang 1 hanya huruf.
func kodeDasar(nama string, n int) string {
	var kata [][]rune
	for _, w := range strings.Fields(nama) {
		if r := bersih(w); len(r) > 0 {
			kata = append(kata, r)
		}
	}
	jumlahHuruf := n - n/2 // n=2 → 1 huruf + 1 angka, n=3 → 2+1, n=4 → 2+2
	var out []rune
	for _, w := range kata {
		if len(out) < jumlahHuruf {
			out = append(out, w[0])
		}
	}
	for _, w := range kata {
		for _, r := range w[1:] {
			if len(out) >= jumlahHuruf {
				break
			}
			out = append(out, r)
		}
	}
	// Angka penutup dari hash nama: nama sama → kode sama; bentrok diatasi varianKode.
	f := fnv.New32a()
	f.Write([]byte(strings.ToUpper(strings.TrimSpace(nama))))
	h := f.Sum32()
	for len(out) < n {
		out = append(out, rune('2'+h%8))
		h /= 8
	}
	return pas(string(out), n)
}

// Merk asli/original: kode barcode merk diawali huruf asli (default "G", diatur di Setting Kode) hanya kalau namanya
// mengandung kata utuh berikut. Nama produk, mobil, dan sales tidak memakai aturan ini.
// Dicek per kata, jadi "Borindo" (ada "ori" di tengah) tidak dianggap asli.
var kataAsli = map[string]bool{"ASLI": true, "ORIGINAL": true, "ORI": true, "GENUINE": true}

const hurufAsliDefault = "G"

// kataNama memecah nama jadi kata alfanumerik huruf besar (tanda baca jadi pemisah: "555-Asli" → 555, ASLI).
func kataNama(nama string) []string {
	return strings.FieldsFunc(strings.ToUpper(nama), func(r rune) bool {
		return r >= unicode.MaxASCII || !(unicode.IsLetter(r) || unicode.IsDigit(r))
	})
}

// MerkAsli: nama merk mengandung kata asli / original / ori / genuine.
func MerkAsli(nama string) bool {
	for _, w := range kataNama(nama) {
		if kataAsli[w] {
			return true
		}
	}
	return false
}

// kodeMerkBoleh: merk asli wajib diawali salah satu kode awal asli (huruf), merk lain tidak boleh.
func kodeMerkBoleh(nama, kode, huruf string) bool {
	return kode != "" && strings.IndexByte(huruf, kode[0]) >= 0 == MerkAsli(nama)
}

// kodeDasarMerk: kode dasar merk yang dicoba berurutan. Merk asli = satu kode per huruf asli dengan urutan
// acak: huruf + kode dari nama tanpa kata asli ("RCA ori" dengan "GA" → GR & AR, mana yang duluan acak).
// Merk lain satu kode yang tidak pernah diawali huruf asli ("Gates" → A...).
func kodeDasarMerk(nama string, n int, huruf string) []string {
	if MerkAsli(nama) {
		var sisa []string
		for _, w := range kataNama(nama) {
			if !kataAsli[w] {
				sisa = append(sisa, w)
			}
		}
		inti := strings.Join(sisa, " ")
		if inti == "" {
			inti = nama
		}
		out := make([]string, 0, len(huruf))
		for i := 0; i < len(huruf); i++ {
			if n <= 1 {
				out = append(out, huruf[i:i+1])
			} else {
				out = append(out, huruf[i:i+1]+kodeDasar(inti, n-1))
			}
		}
		mrand.Shuffle(len(out), func(i, j int) { out[i], out[j] = out[j], out[i] })
		return out
	}
	kode := kodeDasar(nama, n)
	if kode != "" && strings.IndexByte(huruf, kode[0]) >= 0 {
		// Buang huruf asli dari nama supaya huruf depan kode diambil dari huruf lain.
		tanpa := strings.Map(func(r rune) rune {
			if strings.ContainsRune(huruf, unicode.ToUpper(r)) {
				return -1
			}
			return r
		}, nama)
		kode = kodeDasar(tanpa, n)
		if kode != "" && strings.IndexByte(huruf, kode[0]) >= 0 {
			for i := 0; i < len(hurufKode); i++ {
				if strings.IndexByte(huruf, hurufKode[i]) < 0 {
					kode = hurufKode[i:i+1] + kode[1:]
					break
				}
			}
		}
	}
	return []string{kode}
}

// kodeDasarJenis: kode dasar untuk master (dicoba berurutan; merk asli: huruf asli diacak). Aturan huruf asli/ori hanya untuk merk.
func kodeDasarJenis(jenis, nama string, n int, huruf string) []string {
	if jenis == "merk" {
		return kodeDasarMerk(nama, n, huruf)
	}
	return []string{kodeDasar(nama, n)}
}

// kodeBolehJenis: aturan tambahan kode master (selain unik & panjang): huruf asli/ori khusus merk.
func kodeBolehJenis(jenis, nama, kode, huruf string) bool {
	if jenis == "merk" {
		return kodeMerkBoleh(nama, kode, huruf)
	}
	return kode != ""
}

// hurufAtau: "G" → "G", "GA" → "G / A" (untuk pesan error).
func hurufAtau(huruf string) string {
	return strings.Join(strings.Split(huruf, ""), " / ")
}

// varianKode: variasi ke-i (i ≥ 1) dari kode dasar dengan panjang tetap — karakter belakang
// diganti angka basis-32 dari hurufKode. ok=false kalau variasi sudah habis.
func varianKode(dasar string, i int) (string, bool) {
	var suf []byte
	for x := i; x > 0; x /= len(hurufKode) {
		suf = append([]byte{hurufKode[x%len(hurufKode)]}, suf...)
	}
	if len(suf) > len(dasar) {
		return "", false
	}
	return dasar[:len(dasar)-len(suf)] + string(suf), true
}

// kodeAcak: n karakter acak campuran huruf dan angka. Tiap karakter 50:50 huruf atau angka (bukan dipilih dari
// gabungan 24 huruf + 8 angka yang membuat hasilnya hampir selalu huruf), dan untuk n ≥ 2 dijamin ada keduanya.
func kodeAcak(n int) string {
	const angka, huruf = "23456789", "ABCDEFGHJKLMNPQRSTUVWXYZ"
	acak := func(max int) int {
		x, err := rand.Int(rand.Reader, big.NewInt(int64(max)))
		if err != nil {
			panic(err)
		}
		return int(x.Int64())
	}
	for {
		b := make([]byte, n)
		var adaAngka, adaHuruf bool
		for i := range b {
			if acak(2) == 0 {
				b[i] = angka[acak(len(angka))]
				adaAngka = true
			} else {
				b[i] = huruf[acak(len(huruf))]
				adaHuruf = true
			}
		}
		if n < 2 || (adaAngka && adaHuruf) {
			return string(b)
		}
	}
}

// BarcodeNota memotong barcode stok menjadi bagian yang boleh dilihat customer.
// Panjang kode bisa bertambah (otomatis saat kodenya habis), jadi stok lama yang barcode-nya lebih pendek, mulai dari
// panjang bawaan, juga dipotong bagian sales + acak-nya. Barcode manual dengan panjang lain dibiarkan apa adanya.
func BarcodeNota(barcode string, a AturanBarcode) string {
	n := len(barcode)
	if n <= a.Total() && n >= min(a.Total(), AturanDefault.Total()) {
		return barcode[:n-a.Sales-a.Acak]
	}
	return barcode
}

// SusunBarcode membuat barcode batch stok baru untuk produk_merk + sales:
// produk + mobil pertama di daftar produk + merk + sales + acak (dicek tidak kembar).
func SusunBarcode(ctx context.Context, q Querier, storeID, produkMerkID string, salesID *string) (string, error) {
	a, err := LoadAturan(ctx, q, storeID)
	if err != nil {
		return "", err
	}
	var sid string
	if salesID != nil {
		sid = *salesID
	}
	var produk, mobil, merk, sales string
	err = q.QueryRowContext(ctx, `
		SELECT np.kode_barcode,
		       COALESCE((SELECT mo.kode_barcode FROM produk_mobil x JOIN mobil mo ON mo.id = x.mobil_id
		                 WHERE x.produk_id = p.id ORDER BY x.urutan, mo.nama LIMIT 1), ''),
		       m.kode_barcode,
		       COALESCE((SELECT kode_barcode FROM sales WHERE id = ? AND store_id = p.store_id), '')
		FROM produk_merk pm
		JOIN produk p ON p.id = pm.produk_id
		JOIN nama_produk np ON np.id = p.nama_produk_id
		JOIN merk m ON m.id = pm.merk_id
		WHERE pm.id = ? AND p.store_id = ?`, sid, produkMerkID, storeID).Scan(&produk, &mobil, &merk, &sales)
	if err != nil {
		return "", err
	}
	dasar := pas(produk, a.Produk) + pas(mobil, a.Mobil) + pas(merk, a.Merk) + pas(sales, a.Sales)
	if a.Acak == 0 {
		return dasar, nil
	}
	for coba := 0; coba < 20; coba++ {
		kode := dasar + kodeAcak(a.Acak)
		var ada int
		if err := q.QueryRowContext(ctx, `SELECT COUNT(*) FROM stok_masuk WHERE barcode = ?`, kode).Scan(&ada); err != nil {
			return "", err
		}
		if ada == 0 {
			return kode, nil
		}
	}
	return "", fmt.Errorf("gagal membuat barcode unik untuk %s", dasar)
}

// Pratinjau: perkiraan barcode sebelum stok masuk; kode acak belum ada, ditandai "*".
func (a AturanBarcode) Pratinjau(produk, mobil, merk, sales string) string {
	return pas(produk, a.Produk) + pas(mobil, a.Mobil) + pas(merk, a.Merk) + pas(sales, a.Sales) + strings.Repeat("*", a.Acak)
}

// SubqueryMobilPertama: kode barcode mobil pertama di daftar mobil produk (alias tabel produk = p).
const SubqueryMobilPertama = `COALESCE((SELECT mo.kode_barcode FROM produk_mobil x JOIN mobil mo ON mo.id = x.mobil_id
	WHERE x.produk_id = p.id ORDER BY x.urutan, mo.nama LIMIT 1), '')`

// JoinMobilPertama: sama dengan SubqueryMobilPertama tetapi dihitung sekali untuk seluruh katalog (ROW_NUMBER)
// lalu di-join sebagai alias mp (mp.kode_barcode NULL kalau produk tanpa mobil). Untuk daftar panjang lebih cepat
// daripada subquery per baris. Butuh satu argumen: id katalog (store_id mobil).
const JoinMobilPertama = ` LEFT JOIN (
		SELECT produk_id, kode_barcode FROM (
			SELECT x.produk_id, mo.kode_barcode,
			       ROW_NUMBER() OVER (PARTITION BY x.produk_id ORDER BY x.urutan, mo.nama) AS urut
			FROM produk_mobil x JOIN mobil mo ON mo.id = x.mobil_id
			WHERE mo.store_id = ?
		) t WHERE t.urut = 1
	) mp ON mp.produk_id = p.id `
