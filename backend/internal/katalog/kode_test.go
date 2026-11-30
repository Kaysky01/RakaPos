package katalog

import "testing"

func TestEncodeKode(t *testing.T) {
	peta := map[string]string{
		"0": "J", "00": "K", "000": "L",
		"1": "A", "2": "B", "3": "C", "4": "D", "5": "E",
		"6": "F", "7": "G", "8": "H", "9": "I",
	}
	cases := map[int64]string{
		115000: "AAEL",
		20000:  "BLJ",
		25000:  "BEL",
		1000:   "AL",
		0:      "J",
		30000:  "CLJ",
		1500:   "AEK",
		7:      "G",
	}
	for n, want := range cases {
		if got := EncodeKode(n, peta); got != want {
			t.Errorf("EncodeKode(%d) = %q, want %q", n, got, want)
		}
	}
}
