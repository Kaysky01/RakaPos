package poin

import (
	"math"
	"testing"
	"time"
)

func f(v float64) *float64 { return &v }

// Contoh di PDF hal. 62: 1 point = Rp 3.000 keuntungan.
var contohLaba = Setelan{
	Dasar: "laba", Nominal: 3000, Barang: true,
	Bawah: []Tingkat{{Sampai: f(25), Kali: 0}, {Sampai: f(60), Kali: 60}, {Sampai: f(80), Kali: 75}},
	Atas:  []Tingkat{{Sampai: f(10), Kali: 20}, {Sampai: f(40), Kali: 10}, {Sampai: nil, Kali: 0}},
}

func dekat(t *testing.T, nama string, dapat, mau float64) {
	t.Helper()
	if math.Abs(dapat-mau) > 1e-6 {
		t.Errorf("%s: %.6f, mau %.6f", nama, dapat, mau)
	}
}

func TestPoinLaba(t *testing.T) {
	// Harga pasaran 100.000, modal 40.000.
	it := func(harga int64) Item { return Item{Qty: 1, Harga: harga, Modal: 40000, Pasaran: 100000} }
	dekat(t, "pas harga pasaran", contohLaba.Barang1(it(100000)), 60000.0/3000)
	dekat(t, "90% (di atas tabel) = 100%", contohLaba.Barang1(it(90000)), 50000.0/3000)
	dekat(t, "70% → ×75%", contohLaba.Barang1(it(70000)), 30000.0/3000*0.75)
	dekat(t, "50% → ×60%", contohLaba.Barang1(it(50000)), 10000.0/3000*0.6)
	dekat(t, "rugi = 0", contohLaba.Barang1(it(30000)), 0)
	// 25% di atas: 10% × 20% + 15% × 10% = 3,5% dari harga pasaran = 3.500.
	dekat(t, "125% bertingkat", contohLaba.Barang1(it(125000)), (60000.0+3500)/3000)
	// 60% di atas: 10%×20% + 30%×10% + 20%×0% = 5%.
	dekat(t, "160% seterusnya ×0", contohLaba.Barang1(it(160000)), (60000.0+5000)/3000)
	// Tanpa harga pasaran: laba penuh.
	dekat(t, "tanpa harga pasaran", contohLaba.Barang1(Item{Qty: 2, Harga: 10000, Modal: 8000}), 12000.0/3000)
	dekat(t, "jasa tidak dihitung", contohLaba.Jasa1(30000), 0)
}

func TestPoinPenjualan(t *testing.T) {
	s := Setelan{Dasar: "penjualan", Nominal: 3000, Barang: true, Jasa: true, BatasAtas: f(0)}
	dekat(t, "di bawah pasaran", s.Barang1(Item{Qty: 2, Harga: 9000, Pasaran: 10000}), 18000.0/3000)
	dekat(t, "dibatasi harga pasaran", s.Barang1(Item{Qty: 2, Harga: 15000, Pasaran: 10000}), 20000.0/3000)
	s.BatasAtas = f(20)
	dekat(t, "batas 20%", s.Barang1(Item{Qty: 1, Harga: 15000, Pasaran: 10000}), 12000.0/3000)
	s.BatasAtas = nil
	dekat(t, "tanpa batas", s.Barang1(Item{Qty: 1, Harga: 15000, Pasaran: 10000}), 15000.0/3000)
	dekat(t, "jasa", s.Jasa1(6000), 2)
}

func TestPoinCek(t *testing.T) {
	if err := contohLaba.Cek(); err != nil {
		t.Fatal(err)
	}
	salah := contohLaba
	salah.Bawah = []Tingkat{{Sampai: f(60), Kali: 60}, {Sampai: f(25), Kali: 0}}
	if salah.Cek() == nil {
		t.Error("batas turun harus ditolak")
	}
	salah = contohLaba
	salah.Atas = []Tingkat{{Sampai: nil, Kali: 0}, {Sampai: f(10), Kali: 20}}
	if salah.Cek() == nil {
		t.Error("seterusnya di tengah harus ditolak")
	}
	salah = contohLaba
	salah.Barang = false
	if salah.Cek() == nil {
		t.Error("barang & jasa kosong harus ditolak")
	}
}

func TestPoinVersi(t *testing.T) {
	a := Aturan{Aktif: true, lama: Lama(100000), versi: []versi{
		{mulai: time.Date(2026, 3, 1, 0, 0, 0, 0, time.UTC), setelan: contohLaba},
	}}
	if s := a.Pada(time.Date(2026, 2, 28, 23, 59, 0, 0, time.Local)); s.Dasar != "penjualan" || s.Nominal != 100000 {
		t.Errorf("sebelum berlaku: %+v", s)
	}
	if s := a.Pada(time.Date(2026, 3, 1, 8, 0, 0, 0, time.Local)); s.Dasar != "laba" {
		t.Errorf("mulai berlaku: %+v", s)
	}
}
