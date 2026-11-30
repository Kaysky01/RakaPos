package katalog

import "testing"

func TestParseMobil(t *testing.T) {
	got := parseMobil("Sigra 10-15, Avanza,  All New Avanza 2012 , Xenia 99, , Grand Max 2015-2020")
	type w struct {
		nama         string
		dari, sampai int // 0 = kosong
	}
	want := []w{{"Sigra", 2010, 2015}, {"Avanza", 0, 0}, {"All New Avanza", 2012, 0}, {"Xenia", 1999, 0}, {"Grand Max", 2015, 2020}}
	if len(got) != len(want) {
		t.Fatalf("dapat %d mobil, mau %d: %+v", len(got), len(want), got)
	}
	nilai := func(p *int) int {
		if p == nil {
			return 0
		}
		return *p
	}
	for i, m := range got {
		if m.nama != want[i].nama || nilai(m.dari) != want[i].dari || nilai(m.sampai) != want[i].sampai {
			t.Errorf("mobil %d = %s %d-%d, mau %+v", i, m.nama, nilai(m.dari), nilai(m.sampai), want[i])
		}
	}
	// Nama mobil yang hanya angka tidak dianggap tahun.
	if m := parseMobil("86"); len(m) != 1 || m[0].nama != "86" || m[0].dari != nil {
		t.Errorf("parseMobil(\"86\") = %+v", m)
	}
}

func TestKunciMobilTidakPedulikanUrutan(t *testing.T) {
	d := 2010
	a := []mobilProduk{{mobilID: "A", dari: &d}, {mobilID: "B"}}
	b := []mobilProduk{{mobilID: "B"}, {mobilID: "A", dari: &d}}
	if kunciMobil(a) != kunciMobil(b) {
		t.Error("daftar mobil sama dengan urutan beda harus dianggap produk yang sama")
	}
	if kunciMobil(a) == kunciMobil([]mobilProduk{{mobilID: "A"}, {mobilID: "B"}}) {
		t.Error("tahun beda harus dianggap produk beda")
	}
}
