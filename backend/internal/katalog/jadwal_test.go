package katalog

import (
	"testing"
	"time"
)

// Jadwal pembaruan stok ideal dari tanggal mulai: jadwal pertama sesudah sekarang, tidak bergeser.
func TestJadwalSesudah(t *testing.T) {
	tgl := func(s string) time.Time {
		v, _ := time.ParseInLocation("2006-01-02 15:04", s, time.Local)
		return v
	}
	cases := []struct {
		mulai, kini string
		n           int
		satuan      string
		mau         string
	}{
		{"2026-12-01 00:00", "2026-12-11 17:00", 1, "bulan", "2027-01-01 00:00"},
		{"2026-12-20 00:00", "2026-12-11 17:00", 1, "bulan", "2026-12-20 00:00"}, // mulai masih di depan
		{"2026-01-31 00:00", "2026-02-10 00:00", 1, "bulan", "2026-02-28 00:00"}, // akhir bulan, tidak meluber ke Maret
		{"2026-01-31 00:00", "2026-03-01 00:00", 1, "bulan", "2026-03-31 00:00"}, // kembali ke tgl 31
		{"2026-12-07 00:00", "2026-12-11 17:00", 1, "minggu", "2026-12-14 00:00"},
		{"2026-12-01 00:00", "2026-12-11 17:00", 2, "minggu", "2026-12-15 00:00"},
		{"2024-02-29 00:00", "2026-12-11 17:00", 1, "tahun", "2027-02-28 00:00"},
		{"2026-12-11 00:00", "2026-12-11 17:00", 3, "bulan", "2027-03-11 00:00"},
	}
	for _, c := range cases {
		got := jadwalSesudah(tgl(c.mulai), c.n, c.satuan, tgl(c.kini))
		if !got.Equal(tgl(c.mau)) {
			t.Errorf("mulai %s tiap %d %s, kini %s → %s, mau %s", c.mulai, c.n, c.satuan, c.kini, got.Format("2006-01-02"), c.mau)
		}
	}
}
