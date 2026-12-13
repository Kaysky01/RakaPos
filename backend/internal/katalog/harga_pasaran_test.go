package katalog

import "testing"

func TestBulatkan(t *testing.T) {
	aturan := []Pembulatan{{Dari: 0, Sampai: 20000, Bulat: 500}, {Dari: 21000, Sampai: 100000, Bulat: 5000}}
	cases := []struct{ harga, want int64 }{
		{12300, 12500}, // ke atas ke kelipatan 500
		{12500, 12500}, // sudah pas
		{20000, 20000},
		{21000, 25000}, // ke atas ke kelipatan 5.000
		{62100, 65000},
		{100000, 100000},
		{20300, 20500},   // celah antar rentang ikut rentang bawah (kelipatan 500)
		{20900, 21000},   // celah: tetap kelipatan 500
		{100001, 100001}, // di atas rentang terakhir: apa adanya
		{150000, 150000}, // di atas rentang terakhir: apa adanya
	}
	for _, c := range cases {
		if got := bulatkan(c.harga, aturan); got != c.want {
			t.Errorf("bulatkan(%d) = %d, want %d", c.harga, got, c.want)
		}
	}
}

func TestValidasiPembulatan(t *testing.T) {
	if err := validasiPembulatan(pembulatanBawaan); err != nil {
		t.Fatalf("pembulatan bawaan harus valid: %v", err)
	}
	salah := [][]Pembulatan{
		{{Dari: 10000, Sampai: 5000, Bulat: 500}},                                         // sampai < dari
		{{Dari: 0, Sampai: 20000, Bulat: 0}},                                              // pembulatan 0
		{{Dari: 0, Sampai: 20000, Bulat: 500}, {Dari: 15000, Sampai: 50000, Bulat: 1000}}, // bertumpuk
	}
	for i, l := range salah {
		if validasiPembulatan(l) == nil {
			t.Errorf("kasus %d harus ditolak", i)
		}
	}
}
