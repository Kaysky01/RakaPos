package katalog

import (
	"strings"
	"testing"
)

func TestKodeDasar(t *testing.T) {
	// Bagian huruf dari nama, sisanya angka 2-9 yang tetap untuk nama yang sama.
	cases := []struct {
		nama  string
		n     int
		huruf string
	}{
		{"Kampas Rem", 3, "KR"},
		{"Kampas Rem Depan", 3, "KR"},
		{"Avanza", 2, "A"},
		{"ALL NEW AVANZA", 2, "A"},
		{"Tiga Berlian", 4, "TB"},
		{"X", 3, "X"},
		{"Grand Max", 1, "G"},
	}
	for _, c := range cases {
		got := kodeDasar(c.nama, c.n)
		if len(got) != c.n || !strings.HasPrefix(got, c.huruf) {
			t.Errorf("kodeDasar(%q, %d) = %q, mau %d karakter berawalan %q", c.nama, c.n, got, c.n, c.huruf)
			continue
		}
		for _, r := range got[len(c.huruf):] {
			if r < '2' || r > '9' {
				t.Errorf("kodeDasar(%q, %d) = %q, belakangnya harus angka 2-9", c.nama, c.n, got)
			}
		}
		if again := kodeDasar(c.nama, c.n); again != got {
			t.Errorf("kodeDasar(%q) tidak tetap: %q lalu %q", c.nama, got, again)
		}
	}
	if k := kodeDasar("@555", 2); len(k) != 2 || k[0] != '5' {
		t.Errorf("nama angka saja: %q", kodeDasar("@555", 2))
	}
}

func TestKodeAcakCampur(t *testing.T) {
	for i := 0; i < 500; i++ {
		k := kodeAcak(2)
		angka := strings.IndexAny(k, "23456789") >= 0
		huruf := strings.IndexAny(k, "ABCDEFGHJKLMNPQRSTUVWXYZ") >= 0
		if len(k) != 2 || !angka || !huruf {
			t.Fatalf("kodeAcak(2) = %q harus campur huruf & angka", k)
		}
	}
}

func TestVarianKodePanjangTetap(t *testing.T) {
	// Variasi boleh sesekali sama dengan kode lain (pemanggil melewati kode terpakai),
	// tapi panjangnya selalu tetap dan jumlah variasi berbeda cukup banyak.
	beda := map[string]bool{}
	for i := 1; i < 32*32; i++ {
		k, ok := varianKode("KR", i)
		if !ok {
			t.Fatalf("varian %d habis terlalu cepat", i)
		}
		if len(k) != 2 {
			t.Fatalf("varian %d = %q, panjang salah", i, k)
		}
		beda[k] = true
	}
	if len(beda) < 900 {
		t.Fatalf("hanya %d variasi berbeda", len(beda))
	}
	if _, ok := varianKode("KR", 32*32); ok {
		t.Fatal("varian di luar kapasitas harus gagal")
	}
}

func TestBarcodeNota(t *testing.T) {
	a := AturanDefault
	if a.Total() != 11 || a.Nota() != 7 {
		t.Fatalf("default total/nota = %d/%d", a.Total(), a.Nota())
	}
	if got := BarcodeNota("KRAANG5TBX7", a); got != "KRAANG5" {
		t.Errorf("BarcodeNota 11 = %q", got)
	}
	if got := BarcodeNota("MANUAL123", a); got != "MANUAL123" {
		t.Errorf("barcode manual harus utuh, dapat %q", got)
	}
	// Kode mobil bertambah jadi 3: stok baru 12 karakter, stok lama 11 tetap tanpa kode sales & acak.
	b := a
	b.Mobil = 3
	for barcode, mau := range map[string]string{"KRAAN2G5TBX7": "KRAAN2G5", "KRAANG5TBX7": "KRAANG5", "MANUAL123": "MANUAL123"} {
		if got := BarcodeNota(barcode, b); got != mau {
			t.Errorf("BarcodeNota(%s) = %q, mau %q", barcode, got, mau)
		}
	}
	if got := a.Pratinjau("KR", "AN", "G5", "58"); got != "KR0ANG558**" {
		t.Errorf("Pratinjau = %q", got)
	}
}

func TestKodeMerkAsli(t *testing.T) {
	asli := []string{"555 Asli", "RCA ori", "Toyota Genuine", "Denso ORIGINAL", "555-Asli", "Ori"}
	bukan := []string{"Borindo", "Aisin", "Gates", "Glory Parts", "Original555", "Oriental", "GG", "Asliku"}
	for _, n := range []int{1, 2, 3} {
		for _, nama := range asli {
			k := kodeDasarMerk(nama, n, "G")[0]
			if len(k) != n || k[0] != 'G' || !kodeMerkBoleh(nama, k, "G") {
				t.Errorf("kodeDasarMerk(%q, %d) = %q, mau diawali G", nama, n, k)
			}
		}
		for _, nama := range bukan {
			k := kodeDasarMerk(nama, n, "G")[0]
			if len(k) != n || k[0] == 'G' || !kodeMerkBoleh(nama, k, "G") {
				t.Errorf("kodeDasarMerk(%q, %d) = %q, tidak boleh diawali G", nama, n, k)
			}
		}
	}
	if k := kodeDasarMerk("555 Asli", 2, "G")[0]; k[1] != '5' {
		t.Errorf("555 Asli → %q, mau G5", k)
	}
	if k := kodeDasarMerk("RCA ori", 2, "G")[0]; k != "GR" {
		t.Errorf("RCA ori → %q, mau GR", k)
	}
	// Variasi kode merk asli tetap diawali G (kodeBebas melewati yang melanggar).
	k, err := kodeBebas([]string{"GR"}, func(k string) bool { return k != "GR" && kodeMerkBoleh("RCA ori", k, "G") })
	if err != nil || k[0] != 'G' || k == "GR" {
		t.Errorf("variasi merk asli = %q, %v", k, err)
	}
}

// Kode awal merk asli/ori bisa diganti dan lebih dari satu (bergiliran), dan aturannya hanya untuk merk.
func TestHurufAsliDiatur(t *testing.T) {
	// Huruf awal diacak: dalam banyak percobaan G dan A sama-sama pernah jadi yang pertama.
	pertama := map[string]bool{}
	for i := 0; i < 200; i++ {
		d := kodeDasarMerk("RCA ori", 2, "GA")
		if len(d) != 2 || d[0] == d[1] || (d[0] != "GR" && d[0] != "AR") || (d[1] != "GR" && d[1] != "AR") {
			t.Fatalf("RCA ori dengan GA → %v, mau GR & AR", d)
		}
		pertama[d[0]] = true
	}
	if !pertama["GR"] || !pertama["AR"] {
		t.Errorf("huruf awal tidak acak: %v", pertama)
	}
	for _, nama := range []string{"Aisin", "Gates", "Glory Aspira"} {
		if k := kodeDasarMerk(nama, 2, "GA")[0]; k[0] == 'G' || k[0] == 'A' || !kodeMerkBoleh(nama, k, "GA") {
			t.Errorf("%s (bukan asli) dengan GA → %q, tidak boleh diawali G/A", nama, k)
		}
	}
	if !kodeMerkBoleh("RCA ori", "A7", "GA") || kodeMerkBoleh("RCA ori", "B7", "GA") {
		t.Error("merk ori harus boleh diawali G atau A saja")
	}
	// Kalau semua kode berawalan G terpakai → pakai A.
	k, err := kodeBebas(kodeDasarMerk("RCA ori", 1, "GA"), func(k string) bool { return k[0] != 'G' && kodeMerkBoleh("RCA ori", k, "GA") })
	if err != nil || k != "A" {
		t.Errorf("giliran ke A = %q, %v", k, err)
	}
	// Nama produk/mobil/sales: tanpa aturan asli/ori.
	if k := kodeDasarJenis("produk", "Kampas Ori", 3, "G")[0]; k[0] != 'K' {
		t.Errorf("produk Kampas Ori → %q, mau diawali K", k)
	}
	if !kodeBolehJenis("sales", "Glory", "GL", "G") || !kodeBolehJenis("produk", "Kampas Ori", "KO2", "G") {
		t.Error("aturan asli/ori tidak boleh berlaku di produk/sales")
	}
	if kodeBolehJenis("merk", "Gates", "GA", "G") {
		t.Error("merk bukan asli tidak boleh diawali G")
	}
	for _, h := range []string{"G", "GA", "G2A"} {
		if (AturanBarcode{Produk: 3, Mobil: 2, Merk: 2, Sales: 2, Acak: 2, HurufAsli: h}).Validasi() != nil {
			t.Errorf("huruf %q harus sah", h)
		}
	}
	for _, h := range []string{"", "GG", "G-A", "ga"} {
		if (AturanBarcode{Produk: 3, Mobil: 2, Merk: 2, Sales: 2, Acak: 2, HurufAsli: h}).Validasi() == nil {
			t.Errorf("huruf %q harus ditolak", h)
		}
	}
}
