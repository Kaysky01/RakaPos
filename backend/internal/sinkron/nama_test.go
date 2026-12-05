package sinkron

import "testing"

func TestNamaAman(t *testing.T) {
	for _, s := range []string{"id", "store_id", "harga_pasaran2", "A_b"} {
		if !namaAman(s) {
			t.Errorf("%q seharusnya aman", s)
		}
	}
	for _, s := range []string{"", "id`", "id; DROP TABLE users", "a b", "x-y", "nama)", "é"} {
		if namaAman(s) {
			t.Errorf("%q seharusnya ditolak", s)
		}
	}
}
