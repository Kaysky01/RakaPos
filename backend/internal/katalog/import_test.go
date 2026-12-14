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
	// Nama, tahun, tipe.
	for teks, w := range map[string]struct {
		nama, tipe   string
		dari, sampai int
	}{
		"Avanza":               {"Avanza", "", 0, 0},
		"Avanza 2016-2020 G":   {"Avanza", "G", 2016, 2020},
		"Avanza 10-25 G":       {"Avanza", "G", 2010, 2025},
		"Avanza 2016 - 2020 G": {"Avanza", "G", 2016, 2020},
		"Avanza 2016 E":        {"Avanza", "E", 2016, 0},
		"Avanza 18 E":          {"Avanza", "E", 2018, 0},
		"Panther 2.5 2010":     {"Panther 2.5", "", 2010, 0},
		"Panther 2,5 P.UP RH":  {"Panther 2,5 P.UP RH", "", 0, 0},
	} {
		m := parseMobil(teks)
		if len(m) != 1 || m[0].nama != w.nama || m[0].tipe != w.tipe || nilai(m[0].dari) != w.dari || nilai(m[0].sampai) != w.sampai {
			t.Errorf("parseMobil(%q) = %+v", teks, m)
		}
	}
	// Koma desimal bukan pemisah mobil.
	if m := parseMobil("PTH 2,5 P.UP RH, Sigra 10-15"); len(m) != 2 || m[0].nama != "PTH 2,5 P.UP RH" || m[1].nama != "Sigra" {
		t.Errorf("koma desimal: %+v", m)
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

func TestPilihProduk(t *testing.T) {
	th := func(id string, dari, sampai int, tipe string) mobilProduk {
		m := mobilProduk{mobilID: id, tipe: tipe}
		if dari > 0 {
			m.dari = &dari
		}
		if sampai > 0 {
			m.sampai = &sampai
		}
		return m
	}
	ada := [][]mobilProduk{
		{th("avz", 2022, 0, ""), th("pth", 2015, 2020, "")},
		{th("avz", 2010, 2025, "G")},
		{th("avz", 0, 0, "")},
	}
	for _, c := range []struct {
		nama  string
		mobil []mobilProduk
		mau   int
	}{
		{"di dalam rentang", []mobilProduk{th("pth", 2017, 0, "")}, 0},
		{"rentang di dalam rentang", []mobilProduk{th("pth", 2016, 2020, "")}, 0},
		{"di luar rentang", []mobilProduk{th("pth", 2021, 0, "")}, -1},
		{"lewat ujung", []mobilProduk{th("pth", 2018, 2021, "")}, -1},
		{"tipe sama", []mobilProduk{th("avz", 2016, 0, "g")}, 1},
		{"tipe beda", []mobilProduk{th("avz", 2016, 0, "E")}, -1},
		{"tanpa tahun", []mobilProduk{th("avz", 0, 0, "")}, 2},
		{"satu tidak tercakup", []mobilProduk{th("pth", 2017, 0, ""), th("sgr", 0, 0, "")}, -1},
		{"tanpa mobil", nil, -1},
	} {
		if got := pilihProduk(ada, c.mobil); got != c.mau {
			t.Errorf("%s: %d, mau %d", c.nama, got, c.mau)
		}
	}
}

func TestGabungTahun(t *testing.T) {
	cases := []struct{ mobil, tahun, want string }{
		{"Sigra", "10-15", "Sigra 10-15"},
		{"Sigra, Avanza", "10-15, 12", "Sigra 10-15, Avanza 12"},
		{"Sigra, Avanza", "2010 - 2015", "Sigra 2010-2015, Avanza 2010-2015"},
		{"Sigra", "", "Sigra"},
		{"", "10", ""},
	}
	for _, c := range cases {
		if got := gabungTahun(c.mobil, c.tahun); got != c.want {
			t.Errorf("gabungTahun(%q, %q) = %q, mau %q", c.mobil, c.tahun, got, c.want)
		}
	}
	// Hasilnya terbaca benar oleh parseMobil.
	m := parseMobil(gabungTahun("Sigra, Avanza", "2010 - 2015, 12"))
	if len(m) != 2 || m[0].nama != "Sigra" || *m[0].dari != 2010 || *m[0].sampai != 2015 || m[1].nama != "Avanza" || *m[1].dari != 2012 {
		t.Errorf("parseMobil hasil gabung salah: %+v", m)
	}
}
