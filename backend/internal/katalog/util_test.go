package katalog

import "testing"

func TestTeksLabelMobil(t *testing.T) {
	dari, sampai, tipe := 2010, 2015, "g"
	cases := []struct {
		m    mobilRow
		want string
	}{
		// Stiker: nama dicetak barcode + tahun awal + tipe; tahun akhir tidak ikut.
		{mobilRow{Nama: "Sigra", NamaLayar: "Sigra", NamaBarcode: "SGR", TahunDari: &dari, TahunSampai: &sampai}, "SGR 10"},
		{mobilRow{Nama: "Avanza", NamaLayar: "Avanza", NamaBarcode: "AVANZA", TahunDari: &dari, TahunSampai: &sampai, Tipe: &tipe}, "AVANZA 10 G"},
		{mobilRow{Nama: "Avanza", NamaLayar: "Avanza", NamaBarcode: "AVANZA", Tipe: &tipe}, "AVANZA G"},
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
