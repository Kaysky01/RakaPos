package katalog

import "testing"

func TestTeksLabelMobil(t *testing.T) {
	dari, sampai := 2010, 2015
	cases := []struct {
		m    mobilRow
		want string
	}{
		// Stiker: nama dicetak barcode + tahun awal saja, tahun akhir & tipe tidak ikut.
		{mobilRow{Nama: "Sigra", NamaLayar: "Sigra", NamaBarcode: "SGR", TahunDari: &dari, TahunSampai: &sampai}, "SGR 10"},
		{mobilRow{Nama: "Avanza", NamaLayar: "avanza", NamaBarcode: "AVZ"}, "AVZ"},
		// Nama cetak barcode kosong: pakai nama di layar.
		{mobilRow{Nama: "Avanza", NamaLayar: "avanza", TahunDari: &dari}, "avanza 10"},
	}
	for _, c := range cases {
		if got := c.m.teksLabel(); got != c.want {
			t.Errorf("teksLabel = %q, want %q", got, c.want)
		}
	}
}
