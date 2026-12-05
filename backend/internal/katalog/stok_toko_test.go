package katalog

import (
	"database/sql"
	"testing"

	"github.com/gin-gonic/gin"
)

func TestTempelStokToko(t *testing.T) {
	ns := func(s string) sql.NullString { return sql.NullString{String: s, Valid: s != ""} }
	aggs := []merkAgg{
		{produkID: "p1", pmID: ns("m1"), kelompokID: ns("k1")},
		{produkID: "p1", pmID: ns("m2"), kelompokID: ns("k1")},
		{produkID: "p1", pmID: ns("m3")},
		{produkID: "p2"}, // produk tanpa merk
	}
	stok := map[string]map[string]int{
		"m1": {"pusat": 3, "cabang": 1},
		"m2": {"cabang": 2},
		"m3": {"pusat": 5},
	}
	m3 := "m3"
	rows := []gin.H{
		{"produk_id": "p1", "produk_merk_id": &m3, "kelompok_id": nil},  // baris merk (perjelas)
		{"produk_id": "p1", "produk_merk_id": nil, "kelompok_id": "k1"}, // baris kelompok (perjelas)
		{"produk_id": "p1"}, // baris produk (ringkas)
		{"produk_id": "p2", "produk_merk_id": (*string)(nil), "kelompok_id": nil}, // produk tanpa merk
	}
	tempelStokToko(rows, aggs, stok)
	cek := func(i int, mau map[string]int) {
		t.Helper()
		got := rows[i]["stok_toko"].(map[string]int)
		if len(got) != len(mau) {
			t.Fatalf("baris %d: %v, mau %v", i, got, mau)
		}
		for k, v := range mau {
			if got[k] != v {
				t.Fatalf("baris %d: %v, mau %v", i, got, mau)
			}
		}
	}
	cek(0, map[string]int{"pusat": 5})
	cek(1, map[string]int{"pusat": 3, "cabang": 3})
	cek(2, map[string]int{"pusat": 8, "cabang": 3})
	cek(3, map[string]int{})
}
