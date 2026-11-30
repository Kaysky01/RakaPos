package katalog

import "testing"

func TestKodeDasar(t *testing.T) {
	cases := []struct {
		nama string
		n    int
		want string
	}{
		{"Kampas Rem", 3, "KRA"},
		{"Kampas Rem Depan", 3, "KRD"},
		{"Avanza", 2, "AV"},
		{"ALL NEW AVANZA", 2, "AN"},
		{"@555", 2, "55"},
		{"Tiga Berlian", 2, "TB"},
		{"X", 3, "X00"},
	}
	for _, c := range cases {
		if got := kodeDasar(c.nama, c.n); got != c.want {
			t.Errorf("kodeDasar(%q, %d) = %q, want %q", c.nama, c.n, got, c.want)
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
	if got := a.Pratinjau("KR", "AN", "G5", "58"); got != "KR0ANG558**" {
		t.Errorf("Pratinjau = %q", got)
	}
}
