package riwayat

import "testing"

func s(v string) *string { return &v }

func TestBanding(t *testing.T) {
	lama := potret{"nama": s("A"), "telp": s("1"), "alamat": nil, "updated_at": s("x"), "modal · huruf": s("K")}
	baru := potret{"nama": s("A"), "telp": s("2"), "alamat": s("Jl"), "updated_at": s("y"), "modal · huruf": s("L")}
	got := banding(lama, baru, gabungAbaikan(nil))
	if len(got) != 3 || got[0].kolom != "alamat" || got[1].kolom != "modal · huruf" || got[2].kolom != "telp" {
		t.Fatalf("banding: %+v", got)
	}
	if got[0].lama != nil || *got[0].baru != "Jl" {
		t.Errorf("NULL -> nilai tidak terbaca: %+v", got[0])
	}
}

func TestLabelDanRingkas(t *testing.T) {
	for in, mau := range map[string]string{
		"harga_pasaran":   "Harga pasaran",
		"modal · huruf":   "modal · Huruf",
		"Harga Avanza":    "Harga Avanza",
		"kolom_tak_kenal": "Kolom tak kenal",
	} {
		if got := labelKolom(in); got != mau {
			t.Errorf("labelKolom(%q) = %q, mau %q", in, got, mau)
		}
	}
	if ringkas("password", s("$2a$10$abc")) != "(disembunyikan)" {
		t.Error("password tidak disembunyikan")
	}
	panjang := ""
	for range 400 {
		panjang += "é"
	}
	if r := ringkas("catatan", &panjang).(string); len([]rune(r)) > maksNilai+1 {
		t.Errorf("nilai panjang tidak dipotong: %d", len([]rune(r)))
	}
}
