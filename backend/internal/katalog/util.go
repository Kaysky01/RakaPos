package katalog

import (
	"context"
	"database/sql"
	"fmt"
	"strings"
	"time"
)

type mobilRow struct {
	MobilID     string  `json:"mobil_id"`
	Nama        string  `json:"nama"`
	NamaLayar   string  `json:"nama_layar"`
	NamaBarcode string  `json:"-"`
	TahunDari   *int    `json:"tahun_dari"`
	TahunSampai *int    `json:"tahun_sampai"`
	Tipe        *string `json:"tipe"`
}

func (m mobilRow) teks() string {
	s := m.NamaLayar
	if m.TahunDari != nil {
		s += fmt.Sprintf(" %02d", *m.TahunDari%100)
		if m.TahunSampai != nil {
			s += fmt.Sprintf("-%02d", *m.TahunSampai%100)
		}
	}
	if m.Tipe != nil && *m.Tipe != "" {
		s += " " + *m.Tipe
	}
	return s
}

// teksLengkap: nama mobil asli + tahun penuh, mis. "Sigra 1976-1988 d" (popup penjualan).
func (m mobilRow) teksLengkap() string {
	s := m.Nama
	if s == "" {
		s = m.NamaLayar
	}
	if m.TahunDari != nil {
		s += fmt.Sprintf(" %d", *m.TahunDari)
		if m.TahunSampai != nil {
			s += fmt.Sprintf("-%d", *m.TahunSampai)
		}
	}
	if m.Tipe != nil && *m.Tipe != "" {
		s += " " + *m.Tipe
	}
	return s
}

// teksLabel: teks mobil di stiker barcode = nama dicetak barcode + tahun awal + tipe ("SGR 10 G").
func (m mobilRow) teksLabel() string {
	s := m.NamaBarcode
	if s == "" {
		s = m.NamaLayar
	}
	if s == "" {
		s = m.Nama
	}
	if m.TahunDari != nil {
		s += fmt.Sprintf(" %02d", *m.TahunDari%100)
	}
	if m.Tipe != nil && *m.Tipe != "" {
		s += " " + strings.ToUpper(*m.Tipe)
	}
	return s
}

func mobilTeks(list []mobilRow) string {
	parts := make([]string, len(list))
	for i, m := range list {
		parts[i] = m.teks()
	}
	return strings.Join(parts, ", ")
}

func loadMobil(ctx context.Context, db rowsQuerier, storeID string) (map[string][]mobilRow, error) {
	rows, err := db.QueryContext(ctx, `
		SELECT pm.produk_id, mo.id, mo.nama, mo.nama_layar, mo.nama_barcode, pm.tahun_dari, pm.tahun_sampai, pm.tipe
		FROM produk_mobil pm
		JOIN produk p ON p.id = pm.produk_id
		JOIN mobil mo ON mo.id = pm.mobil_id
		WHERE p.store_id = ?
		ORDER BY pm.produk_id, pm.urutan`, storeID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := map[string][]mobilRow{}
	for rows.Next() {
		var produkID string
		var m mobilRow
		var dari, sampai sql.NullInt64
		var tipe sql.NullString
		if err := rows.Scan(&produkID, &m.MobilID, &m.Nama, &m.NamaLayar, &m.NamaBarcode, &dari, &sampai, &tipe); err != nil {
			return nil, err
		}
		m.TahunDari = nullInt(dari)
		m.TahunSampai = nullInt(sampai)
		m.Tipe = nullStr(tipe)
		out[produkID] = append(out[produkID], m)
	}
	return out, rows.Err()
}

// MobilLabelMap: teks mobil per produk untuk stiker barcode, mis. "SGR 10 G, AVZ".
func MobilLabelMap(ctx context.Context, db rowsQuerier, storeID string) (map[string]string, error) {
	all, err := loadMobil(ctx, db, storeID)
	if err != nil {
		return nil, err
	}
	out := make(map[string]string, len(all))
	for id, list := range all {
		parts := make([]string, len(list))
		for i, m := range list {
			parts[i] = m.teksLabel()
		}
		out[id] = strings.Join(parts, ", ")
	}
	return out, nil
}

// MobilTeksByProduk: teks mobil hanya untuk produk yang diminta. Jauh lebih ringan daripada MobilTeksMap
// (yang memuat seluruh katalog) untuk daftar pendek seperti hasil pencarian penjualan.
func MobilTeksByProduk(ctx context.Context, db *sql.DB, produkIDs []string) (map[string]string, error) {
	singkat, _, err := MobilTeksDuaByProduk(ctx, db, produkIDs)
	return singkat, err
}

// MobilTeksDuaByProduk: teks mobil singkat (tampilan) dan lengkap (nama asli + tahun penuh) per produk.
func MobilTeksDuaByProduk(ctx context.Context, db *sql.DB, produkIDs []string) (map[string]string, map[string]string, error) {
	out := map[string]string{}
	lengkap := map[string]string{}
	unik := map[string]bool{}
	var ids []string
	for _, id := range produkIDs {
		if !unik[id] {
			unik[id] = true
			ids = append(ids, id)
		}
	}
	for len(ids) > 0 {
		n := min(len(ids), 500)
		bagian := ids[:n]
		ids = ids[n:]
		args := make([]any, len(bagian))
		for i, id := range bagian {
			args[i] = id
		}
		rows, err := db.QueryContext(ctx, `
			SELECT pm.produk_id, mo.id, mo.nama, mo.nama_layar, mo.nama_barcode, pm.tahun_dari, pm.tahun_sampai, pm.tipe
			FROM produk_mobil pm
			JOIN mobil mo ON mo.id = pm.mobil_id
			WHERE pm.produk_id IN (?`+strings.Repeat(",?", len(bagian)-1)+`)
			ORDER BY pm.produk_id, pm.urutan`, args...)
		if err != nil {
			return nil, nil, err
		}
		per := map[string][]mobilRow{}
		for rows.Next() {
			var produkID string
			var m mobilRow
			var dari, sampai sql.NullInt64
			var tipe sql.NullString
			if err := rows.Scan(&produkID, &m.MobilID, &m.Nama, &m.NamaLayar, &m.NamaBarcode, &dari, &sampai, &tipe); err != nil {
				rows.Close()
				return nil, nil, err
			}
			m.TahunDari = nullInt(dari)
			m.TahunSampai = nullInt(sampai)
			m.Tipe = nullStr(tipe)
			per[produkID] = append(per[produkID], m)
		}
		err = rows.Err()
		rows.Close()
		if err != nil {
			return nil, nil, err
		}
		for id, list := range per {
			out[id] = mobilTeks(list)
			parts := make([]string, len(list))
			for k, m := range list {
				parts[k] = m.teksLengkap()
			}
			lengkap[id] = strings.Join(parts, ", ")
		}
	}
	return out, lengkap, nil
}

// MobilTeksByProdukMerk: seperti MobilTeksByProduk, tetapi masukannya id produk_merk. Kunci hasil tetap id produk.
func MobilTeksByProdukMerk(ctx context.Context, db *sql.DB, pmIDs []string) (map[string]string, error) {
	if len(pmIDs) == 0 {
		return map[string]string{}, nil
	}
	args := make([]any, len(pmIDs))
	for i, id := range pmIDs {
		args[i] = id
	}
	rows, err := db.QueryContext(ctx, `SELECT DISTINCT produk_id FROM produk_merk WHERE id IN (?`+
		strings.Repeat(",?", len(pmIDs)-1)+`)`, args...)
	if err != nil {
		return nil, err
	}
	var produkIDs []string
	for rows.Next() {
		var id string
		if err := rows.Scan(&id); err != nil {
			rows.Close()
			return nil, err
		}
		produkIDs = append(produkIDs, id)
	}
	err = rows.Err()
	rows.Close()
	if err != nil {
		return nil, err
	}
	return MobilTeksByProduk(ctx, db, produkIDs)
}

// MobilTeksMap dipakai paket lain (penjualan) untuk teks mobil per produk.
func MobilTeksMap(ctx context.Context, db *sql.DB, storeID string) (map[string]string, error) {
	all, err := loadMobil(ctx, db, storeID)
	if err != nil {
		return nil, err
	}
	out := make(map[string]string, len(all))
	for id, list := range all {
		out[id] = mobilTeks(list)
	}
	return out, nil
}

// cariProduk: fragmen SQL "p.id IN (...)" untuk pencarian bebas, dipakai list katalog & setting.
func cariProduk(q string) (string, []any) {
	if q == "" {
		return "", nil
	}
	const isi = `p.id IN (
		SELECT p2.id FROM produk p2
		JOIN nama_produk np2 ON np2.id = p2.nama_produk_id
		LEFT JOIN produk_mobil pmo ON pmo.produk_id = p2.id
		LEFT JOIN mobil mo2 ON mo2.id = pmo.mobil_id
		LEFT JOIN produk_merk pm2 ON pm2.produk_id = p2.id
		LEFT JOIN merk mk2 ON mk2.id = pm2.merk_id
		LEFT JOIN stok_masuk sm2 ON sm2.produk_merk_id = pm2.id
		WHERE np2.nama LIKE ? OR np2.kode_barcode LIKE ?
		   OR mo2.nama LIKE ? OR mo2.nama_layar LIKE ? OR pmo.tipe LIKE ? OR mk2.nama LIKE ?
		   OR pm2.sku LIKE ? OR sm2.barcode LIKE ?)`
	sql, args := KondisiCari(q,
		isi+` OR EXISTS (SELECT 1 FROM nama_produk nk WHERE nk.id = p.nama_produk_id AND `+KataKunciGabung("nk.kata_kunci")+` LIKE ?)`,
		`EXISTS (SELECT 1 FROM nama_produk nk WHERE nk.id = p.nama_produk_id AND `+KataKunciSendiri("nk.kata_kunci")+` LIKE ?)`)
	if sql == "" {
		return "", nil
	}
	return " AND " + sql, args
}

func persenKosong(ideal, stok int) int {
	if ideal <= 0 || stok >= ideal {
		return 0
	}
	return int(float64(ideal-stok)*100/float64(ideal) + 0.5)
}

func kosong(ideal, stok int) int {
	if stok >= ideal {
		return 0
	}
	return ideal - stok
}

func gabungUnik(lists ...string) string {
	seen := map[string]bool{}
	var out []string
	for _, l := range lists {
		for _, v := range strings.Split(l, ",") {
			v = strings.TrimSpace(v)
			if v != "" && !seen[v] {
				seen[v] = true
				out = append(out, v)
			}
		}
	}
	return strings.Join(out, ",")
}

func nullInt(v sql.NullInt64) *int {
	if !v.Valid {
		return nil
	}
	i := int(v.Int64)
	return &i
}

func nullStr(v sql.NullString) *string {
	if !v.Valid {
		return nil
	}
	return &v.String
}

func nullTanggal(v sql.NullTime) *string {
	if !v.Valid {
		return nil
	}
	s := v.Time.Format("2006-01-02")
	return &s
}

func strPtrOrNil(s *string) any {
	if s == nil || strings.TrimSpace(*s) == "" {
		return nil
	}
	return strings.TrimSpace(*s)
}

func hariIni() string { return time.Now().Format("2006-01-02") }
