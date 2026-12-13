package penjualan

import "testing"

func TestTotalBaris(t *testing.T) {
	p := func(n int64) *int64 { return &n }
	cases := []struct {
		qty   int
		harga int64
		total *int64
		want  int64
	}{
		{3, 33333, p(100000), 100000}, // total diketik dipakai (bukan 99.999)
		{3, 33333, nil, 99999},        // aplikasi lama: pcs × harga
		{3, 33333, p(100005), 99999},  // tidak cocok dengan harga satuan: pcs × harga
		{2, 25001, p(50001), 50001},
		{1, 62500, p(62500), 62500},
	}
	for _, c := range cases {
		if got := totalBaris(c.qty, c.harga, c.total); got != c.want {
			t.Errorf("totalBaris(%d, %d) = %d, want %d", c.qty, c.harga, got, c.want)
		}
	}
}
