package katalog

import (
	"context"
	"database/sql"
	"strconv"
	"strings"
)

// EncodeKode menyamarkan harga: digit depan → huruf, lalu huruf "000" sebanyak
// kelompok tiga nol di belakang, lalu huruf "00"/"0" untuk sisanya (PDF hal. 1: "CLJ" = 30000).
func EncodeKode(n int64, peta map[string]string) string {
	s := strconv.FormatInt(n, 10)
	if n == 0 {
		return peta["0"]
	}
	depan := strings.TrimRight(s, "0")
	nol := len(s) - len(depan)

	var b strings.Builder
	for _, d := range depan {
		b.WriteString(peta[string(d)])
	}
	for i := 0; i < nol/3; i++ {
		b.WriteString(peta["000"])
	}
	switch nol % 3 {
	case 2:
		b.WriteString(peta["00"])
	case 1:
		b.WriteString(peta["0"])
	}
	return b.String()
}

func LoadKodeModal(ctx context.Context, db *sql.DB, storeID string) (map[string]string, error) {
	rows, err := db.QueryContext(ctx,
		`SELECT angka, huruf FROM kode_harga WHERE store_id = ? AND jenis = 'modal'`, storeID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	peta := map[string]string{}
	for rows.Next() {
		var angka, huruf string
		if err := rows.Scan(&angka, &huruf); err != nil {
			return nil, err
		}
		peta[angka] = huruf
	}
	return peta, rows.Err()
}
