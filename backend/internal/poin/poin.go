// Package poin menghitung point kinerja karyawan (Setting sistem point, PDF hal. 62–63).
//
// Dua cara perhitungan:
//
//   - "laba": 1 point tiap Rp Nominal keuntungan (harga jual − modal).
//     Jual di bawah harga pasaran: harga jual sebagai % dari harga pasaran dicari di tabel Bawah (baris pertama yang
//     Sampai-nya ≥ persen itu); point dikali persen baris itu. Di atas semua baris = 100%.
//     Jual di atas harga pasaran: point laba sampai harga pasaran × 100% + point dari kelebihannya, dihitung bertingkat
//     menurut tabel Atas (mis. kelebihan 0–10% dikali 20%, 11–40% dikali 10%, seterusnya dikali 0%).
//   - "penjualan": 1 point tiap Rp Nominal penjualan. Penjualan di atas harga pasaran hanya dihitung sampai
//     harga pasaran + BatasAtas % (nil = tanpa batas).
//
// Barang tanpa harga pasaran dihitung penuh (tanpa tabel). Jasa tidak punya modal/harga pasaran: dihitung penuh
// kalau Jasa dicentang. Barang yang diretur customer tidak menghasilkan point.
package poin

import (
	"context"
	"database/sql"
	"encoding/json"
	"fmt"
	"math"
	"sort"
	"strconv"
	"time"
)

type Tingkat struct {
	Sampai *float64 `json:"sampai"` // nil = seterusnya
	Kali   float64  `json:"kali"`   // persen pengali point
}

type Setelan struct {
	Dasar     string    `json:"dasar"` // "laba" | "penjualan"
	Nominal   int64     `json:"nominal"`
	Barang    bool      `json:"barang"`
	Jasa      bool      `json:"jasa"`
	Bawah     []Tingkat `json:"bawah"`
	Atas      []Tingkat `json:"atas"`
	BatasAtas *float64  `json:"batas_atas"`
}

// Lama: rumus sebelum ada Setting sistem point (1 point tiap nominal penjualan, barang + jasa).
func Lama(nominal int64) Setelan {
	if nominal < 1 {
		nominal = 100000
	}
	return Setelan{Dasar: "penjualan", Nominal: nominal, Barang: true, Jasa: true}
}

func cekTingkat(t []Tingkat, nama string) error {
	if len(t) > 20 {
		return fmt.Errorf("Tabel %s maksimal 20 baris", nama)
	}
	var sebelum float64 = -1
	for i, x := range t {
		if x.Kali < 0 || x.Kali > 1000 {
			return fmt.Errorf("Pengali tabel %s baris %d harus 0–1000%%", nama, i+1)
		}
		if x.Sampai == nil {
			if i != len(t)-1 {
				return fmt.Errorf("\"Seterusnya\" di tabel %s hanya boleh di baris terakhir", nama)
			}
			continue
		}
		if *x.Sampai <= sebelum || *x.Sampai < 0 {
			return fmt.Errorf("Batas \"sampai\" tabel %s harus naik terus (baris %d)", nama, i+1)
		}
		sebelum = *x.Sampai
	}
	return nil
}

// Cek memvalidasi setelan dari form; pesan error siap ditampilkan.
func (s Setelan) Cek() error {
	if s.Dasar != "laba" && s.Dasar != "penjualan" {
		return fmt.Errorf("Pilih cara perhitungan: berdasarkan laba atau penjualan")
	}
	if s.Nominal < 100 {
		return fmt.Errorf("1 point minimal dari Rp 100")
	}
	if !s.Barang && !s.Jasa {
		return fmt.Errorf("Pilih berlaku untuk penjualan barang, jasa, atau keduanya")
	}
	if s.BatasAtas != nil && (*s.BatasAtas < 0 || *s.BatasAtas > 1000) {
		return fmt.Errorf("Batas point di atas harga pasaran 0–1000%%")
	}
	if err := cekTingkat(s.Bawah, "di bawah harga pasaran"); err != nil {
		return err
	}
	return cekTingkat(s.Atas, "di atas harga pasaran")
}

// Item: satu baris barang terjual (qty sudah dikurangi retur).
type Item struct {
	Qty     int64
	Harga   int64 // harga jual satuan
	Modal   int64 // modal total untuk Qty
	Pasaran int64 // harga pasaran satuan saat dijual (0 = tidak ada)
}

func kaliBawah(t []Tingkat, persen float64) float64 {
	for _, x := range t {
		if x.Sampai == nil || math.Floor(persen) <= *x.Sampai {
			return x.Kali / 100
		}
	}
	return 1
}

// lebihAtas: kelebihan di atas harga pasaran (dalam %, mis. 25) dibobot bertingkat → persen kelebihan efektif.
func lebihAtas(t []Tingkat, lebih float64) float64 {
	if len(t) == 0 {
		return lebih
	}
	var hasil, bawah float64
	for _, x := range t {
		atas := math.Inf(1)
		if x.Sampai != nil {
			atas = *x.Sampai
		}
		if lebih > bawah {
			hasil += (math.Min(lebih, atas) - bawah) * x.Kali / 100
		}
		bawah = atas
		if lebih <= bawah {
			return hasil
		}
	}
	return hasil // kelebihan di atas baris terakhir tidak dihitung
}

// Barang: point (pecahan) dari satu item.
func (s Setelan) Barang1(it Item) float64 {
	if !s.Barang || it.Qty <= 0 || s.Nominal < 1 {
		return 0
	}
	total := float64(it.Harga * it.Qty)
	nom := float64(s.Nominal)
	if s.Dasar == "penjualan" {
		if it.Pasaran > 0 && s.BatasAtas != nil {
			total = math.Min(total, float64(it.Pasaran*it.Qty)*(100+*s.BatasAtas)/100)
		}
		return math.Max(total, 0) / nom
	}
	modal := float64(it.Modal)
	if it.Pasaran <= 0 {
		return math.Max(total-modal, 0) / nom
	}
	pasaran := float64(it.Pasaran * it.Qty)
	if total <= pasaran {
		return math.Max(total-modal, 0) / nom * kaliBawah(s.Bawah, total*100/pasaran)
	}
	dasar := math.Max(pasaran-modal, 0)
	lebih := lebihAtas(s.Atas, (total-pasaran)*100/pasaran) * pasaran / 100
	return (dasar + lebih) / nom
}

// Jasa1: point dari nilai jasa satu nota.
func (s Setelan) Jasa1(jasa int64) float64 {
	if !s.Jasa || jasa <= 0 || s.Nominal < 1 {
		return 0
	}
	return float64(jasa) / float64(s.Nominal)
}

// Keterangan: ringkasan rumus untuk ditampilkan, mis. "1 point tiap Rp 3.000 keuntungan (barang)".
func (s Setelan) Keterangan() string {
	dari := "penjualan"
	if s.Dasar == "laba" {
		dari = "keuntungan"
	}
	untuk := "barang & jasa"
	if !s.Jasa {
		untuk = "barang"
	} else if !s.Barang {
		untuk = "jasa"
	}
	n := strconv.FormatInt(s.Nominal, 10)
	for i := len(n) - 3; i > 0; i -= 3 {
		n = n[:i] + "." + n[i:]
	}
	return "1 point tiap Rp " + n + " " + dari + " (" + untuk + ")"
}

// ---- Aturan per toko ----

type Querier interface {
	QueryContext(ctx context.Context, query string, args ...any) (*sql.Rows, error)
	QueryRowContext(ctx context.Context, query string, args ...any) *sql.Row
}

type versi struct {
	mulai   time.Time
	setelan Setelan
}

type Aturan struct {
	Aktif          bool
	TampilKaryawan bool
	TampilToko     bool
	lama           Setelan
	versi          []versi // urut mulai naik
}

func Muat(ctx context.Context, q Querier, storeID string) (Aturan, error) {
	var a Aturan
	var nominal int64
	if err := q.QueryRowContext(ctx, `SELECT poin_aktif, poin_tampil_karyawan, poin_tampil_toko, poin_per_nominal
		FROM stores WHERE id = ?`, storeID).Scan(&a.Aktif, &a.TampilKaryawan, &a.TampilToko, &nominal); err != nil {
		return a, err
	}
	a.lama = Lama(nominal)
	rows, err := q.QueryContext(ctx, `SELECT mulai, setelan FROM poin_aturan WHERE store_id = ? ORDER BY mulai`, storeID)
	if err != nil {
		return a, err
	}
	defer rows.Close()
	for rows.Next() {
		var v versi
		var raw []byte
		if err := rows.Scan(&v.mulai, &raw); err != nil {
			return a, err
		}
		if err := json.Unmarshal(raw, &v.setelan); err != nil {
			return a, err
		}
		a.versi = append(a.versi, v)
	}
	return a, rows.Err()
}

// Pada: setelan yang berlaku untuk nota pada waktu t.
func (a Aturan) Pada(t time.Time) Setelan {
	hari := time.Date(t.Year(), t.Month(), t.Day(), 0, 0, 0, 0, time.UTC)
	i := sort.Search(len(a.versi), func(i int) bool {
		m := a.versi[i].mulai
		return time.Date(m.Year(), m.Month(), m.Day(), 0, 0, 0, 0, time.UTC).After(hari)
	})
	if i == 0 {
		return a.lama
	}
	return a.versi[i-1].setelan
}

// Terkini: setelan yang berlaku hari ini (atau yang terjadwal paling akhir kalau sudah lewat), untuk form setting.
func (a Aturan) Terkini() (Setelan, *time.Time) {
	if len(a.versi) == 0 {
		return a.lama, nil
	}
	v := a.versi[len(a.versi)-1]
	return v.setelan, &v.mulai
}

// Hasil per karyawan (pembuat nota).
type Hasil struct {
	Barang float64
	Jasa   float64
}

func (h Hasil) Total() int64 { return int64(math.Floor(h.Barang + h.Jasa + 1e-9)) }

// PerKaryawan menghitung point tiap karyawan dari nota lunas/bon di [dari, sampai). kasirID kosong = semua.
// Sistem point dimatikan → peta kosong.
func (a Aturan) PerKaryawan(ctx context.Context, q Querier, storeID string, dari, sampai time.Time, kasirID string) (map[string]Hasil, error) {
	out := map[string]Hasil{}
	if !a.Aktif {
		return out, nil
	}
	filter, args := "", []any{storeID, dari, sampai}
	if kasirID != "" {
		filter, args = " AND pj.kasir_id = ?", append(args, kasirID)
	}
	rows, err := q.QueryContext(ctx, `
		SELECT pj.kasir_id, pj.created_at, pi.qty,
		       pi.qty - COALESCE((SELECT SUM(rc.qty) FROM retur_customer rc WHERE rc.penjualan_item_id = pi.id), 0),
		       pi.harga_satuan, pi.modal_total, COALESCE(pi.harga_pasaran, 0)
		FROM penjualan_item pi JOIN penjualan pj ON pj.id = pi.penjualan_id
		WHERE pi.deleted_at IS NULL AND pj.store_id = ? AND pj.deleted_at IS NULL AND pj.status IN ('lunas', 'bon')
		  AND pj.created_at >= ? AND pj.created_at < ?`+filter, args...)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var kasir string
		var waktu time.Time
		var qty, sisa, harga, modal, pasaran int64
		if err := rows.Scan(&kasir, &waktu, &qty, &sisa, &harga, &modal, &pasaran); err != nil {
			rows.Close()
			return nil, err
		}
		if sisa <= 0 || qty <= 0 {
			continue
		}
		h := out[kasir]
		h.Barang += a.Pada(waktu).Barang1(Item{Qty: sisa, Harga: harga, Modal: modal * sisa / qty, Pasaran: pasaran})
		out[kasir] = h
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return nil, err
	}

	rows, err = q.QueryContext(ctx, `SELECT pj.kasir_id, pj.created_at, pj.jasa FROM penjualan pj
		WHERE pj.jasa > 0 AND pj.store_id = ? AND pj.deleted_at IS NULL AND pj.status IN ('lunas', 'bon')
		  AND pj.created_at >= ? AND pj.created_at < ?`+filter, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var kasir string
		var waktu time.Time
		var jasa int64
		if err := rows.Scan(&kasir, &waktu, &jasa); err != nil {
			return nil, err
		}
		h := out[kasir]
		h.Jasa += a.Pada(waktu).Jasa1(jasa)
		out[kasir] = h
	}
	return out, rows.Err()
}
