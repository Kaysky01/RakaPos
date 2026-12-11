package katalog

import (
	"strings"
	"testing"
)

// Peta contoh owner: 1=A … 9=I, 0=L, 00=U, 000=M.
var petaOwner = map[string]string{
	"1": "A", "2": "B", "3": "C", "4": "D", "5": "E", "6": "F", "7": "G", "8": "H", "9": "I",
	"0": "L", "00": "U", "000": "M",
}

func TestEncodeKodeContohOwner(t *testing.T) {
	// 30000 = "3" + empat nol = 000 (M) + 0 (L).
	cases := map[int64]string{125000: "ABEM", 30000: "CML", 100: "AU", 1500: "AEU", 7: "G"}
	for n, want := range cases {
		if got := EncodeKode(n, petaOwner); got != want {
			t.Errorf("EncodeKode(%d) = %q, mau %q", n, got, want)
		}
	}
}

// buangAcak: membuang huruf yang tidak ada di peta = kode asli.
func buangAcak(kode string, peta map[string]string) string {
	dipakai := ""
	for _, h := range peta {
		dipakai += h
	}
	var b strings.Builder
	for _, r := range kode {
		if strings.ContainsRune(dipakai, r) {
			b.WriteRune(r)
		}
	}
	return b.String()
}

func TestKodeModalAcak(t *testing.T) {
	k := KodeModal{Peta: petaOwner, Acak: 3}
	kode := k.Encode(125000, "batch-1")
	if len(kode) != len("ABEM")+3 {
		t.Fatalf("panjang %q harus 7", kode)
	}
	if asli := buangAcak(kode, petaOwner); asli != "ABEM" {
		t.Errorf("tanpa huruf acak %q harus ABEM", asli)
	}
	if k.Encode(125000, "batch-1") != kode {
		t.Error("kode yang sama harus stabil untuk batch yang sama")
	}
	// Posisi acak berbeda antar batch: dari banyak batch, posisi huruf asli tidak selalu sama.
	beda := map[string]bool{}
	for _, s := range []string{"a", "b", "c", "d", "e", "f", "g", "h"} {
		beda[k.Encode(125000, s)] = true
	}
	if len(beda) < 4 {
		t.Errorf("kode acak terlalu seragam: %v", beda)
	}
	if (KodeModal{Peta: petaOwner}).Encode(125000, "x") != "ABEM" {
		t.Error("acak 0 = kode asli")
	}
}

// Pembulatan Tampilan Harga Modal (PDF hal. 54): kode dari modal yang sudah dibulatkan ke atas per rentang.
func TestKodeModalPembulatan(t *testing.T) {
	k := KodeModal{Peta: petaOwner, Bulat: []Pembulatan{{Dari: 0, Sampai: 20000, Bulat: 500}, {Dari: 21000, Sampai: 100000, Bulat: 1000}}}
	polos := KodeModal{Peta: petaOwner}
	for _, c := range []struct{ modal, tampil int64 }{
		{12300, 12500}, {12500, 12500}, {20000, 20000}, {21001, 22000}, {99001, 100000},
		{20500, 20500},   // di antara dua rentang: apa adanya
		{125000, 125000}, // di atas semua rentang: apa adanya
	} {
		if got, mau := k.Encode(c.modal, "x"), polos.Encode(c.tampil, "x"); got != mau {
			t.Errorf("modal %d: kode %q, mau kode %d (%q)", c.modal, got, c.tampil, mau)
		}
	}
}

func TestValidasiPeta(t *testing.T) {
	if _, err := validasiPeta("modal", petaOwner); err != nil {
		t.Fatalf("peta owner harus valid: %v", err)
	}
	kembar := map[string]string{}
	for k, v := range petaOwner {
		kembar[k] = v
	}
	kembar["000"] = "A"
	if _, err := validasiPeta("modal", kembar); err == nil {
		t.Error("huruf kembar harus ditolak")
	}
	kurang := map[string]string{"1": "A"}
	if _, err := validasiPeta("modal", kurang); err == nil {
		t.Error("angka yang belum diisi harus ditolak")
	}
}
