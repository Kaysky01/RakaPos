package sinkron

import "testing"

func TestCocokRute(t *testing.T) {
	for _, c := range []struct {
		rute, metode, url string
		cocok             bool
	}{
		{"POST /api/v1/kasir/:id/bayar", "POST", "/api/v1/kasir/abc-123/bayar", true},
		{"POST /api/v1/pengeluaran", "POST", "/api/v1/pengeluaran", true},
		// Label boleh, tapi alamat/metode lain = ditolak (mencegah menjalankan endpoint lain lewat sinkron).
		{"POST /api/v1/pengeluaran", "DELETE", "/api/v1/akun/x", false},
		{"POST /api/v1/pengeluaran", "POST", "/api/v1/akun", false},
		{"POST /api/v1/kasir/:id/bayar", "POST", "/api/v1/kasir/x/batal", false},
		{"POST /api/v1/kasir/:id/bayar", "POST", "/api/v1/kasir/../bayar", false},
		{"POST /api/v1/kasir/:id/bayar", "POST", "/api/v1/kasir//bayar", false},
		{"POST /api/v1/pengeluaran", "POST", "/api/v1/pengeluaran?x=1", false},
		{"POST /api/v1/kasir/:id/bayar", "POST", "/api/v1/kasir/a%2Fb/bayar", false},
	} {
		if got := CocokRute(c.rute, c.metode, c.url); got != c.cocok {
			t.Errorf("CocokRute(%q, %s %s) = %v, mau %v", c.rute, c.metode, c.url, got, c.cocok)
		}
	}
}

func TestWaktuDipotongKeDetik(t *testing.T) {
	if got := waktuAtauSekarang("2026-01-02 23:59:59.900"); got != "2026-01-02 23:59:59" {
		t.Errorf("waktu offline: %s (pecahan detik harus dibuang, bukan dibulatkan ke hari berikutnya)", got)
	}
}
