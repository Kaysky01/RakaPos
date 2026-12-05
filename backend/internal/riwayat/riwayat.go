// Package riwayat: catatan perubahan data (siapa, kapan, dari komputer mana, nilai lama -> baru).
//
// Dikerjakan sebagai middleware supaya handler tidak perlu diubah satu per satu: untuk route yang terdaftar
// di daftar sasaran, data dipotret sebelum handler jalan; kalau handler berhasil (2xx) dipotret lagi dan
// setiap kolom yang berbeda dicatat ke tabel riwayat_ubah. Route edit baru wajib didaftarkan (dicek test).
package riwayat

import (
	"context"
	"database/sql"
	"fmt"
	"sort"
	"strings"
	"unicode/utf8"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/rs/zerolog/log"

	"github.com/rakapos/backend/internal/api"
)

// HeaderPerangkat: nama komputer & aplikasi pengirim request (diisi aplikasi Flutter).
const HeaderPerangkat = "X-Perangkat"

// potret: isi data pada satu saat, kolom -> nilai (nil = NULL).
type potret map[string]*string

type queryer interface {
	QueryContext(ctx context.Context, query string, args ...any) (*sql.Rows, error)
	QueryRowContext(ctx context.Context, query string, args ...any) *sql.Row
}

// ambilBaris: SELECT * satu/lebih baris. pembeda != "" = beberapa baris, kolom diberi awalan nilai pembeda.
func ambilBaris(ctx context.Context, db queryer, tabel, kunci, id, pembeda string) (potret, error) {
	rows, err := db.QueryContext(ctx, "SELECT * FROM `"+tabel+"` WHERE `"+kunci+"` = ?", id)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	tipe, err := rows.ColumnTypes()
	if err != nil {
		return nil, err
	}
	kolom := make([]string, len(tipe))
	for i, t := range tipe {
		kolom[i] = t.Name()
	}
	var hasil potret
	for rows.Next() {
		nilai := make([]any, len(kolom))
		ptr := make([]any, len(kolom))
		for i := range nilai {
			ptr[i] = &nilai[i]
		}
		if err := rows.Scan(ptr...); err != nil {
			return nil, err
		}
		if hasil == nil {
			hasil = potret{}
		}
		awalan := ""
		if pembeda != "" {
			for i, k := range kolom {
				if k == pembeda {
					if v := api.NilaiTeks(nilai[i], tipe[i].DatabaseTypeName()); v != nil {
						awalan = *v + " · "
					}
				}
			}
		}
		for i, k := range kolom {
			if pembeda != "" && (k == pembeda || k == kunci) {
				continue
			}
			hasil[awalan+k] = api.NilaiTeks(nilai[i], tipe[i].DatabaseTypeName())
		}
	}
	return hasil, rows.Err()
}

// ambilKV: query 2 kolom (nama, nilai) -> potret. Dipakai untuk data yang tersebar di beberapa tabel.
func ambilKV(ctx context.Context, db queryer, query string, args ...any) (potret, error) {
	rows, err := db.QueryContext(ctx, query, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	hasil := potret{}
	for rows.Next() {
		var k string
		var v sql.NullString
		if err := rows.Scan(&k, &v); err != nil {
			return nil, err
		}
		if v.Valid {
			s := v.String
			hasil[k] = &s
		} else {
			hasil[k] = nil
		}
	}
	return hasil, rows.Err()
}

// ubahan: satu kolom yang berubah.
type ubahan struct {
	kolom      string
	lama, baru *string
}

// banding: kolom yang nilainya berbeda, urut nama kolom. Kolom yang diabaikan tidak dibandingkan.
func banding(lama, baru potret, abaikan map[string]bool) []ubahan {
	kunci := map[string]bool{}
	for k := range lama {
		kunci[k] = true
	}
	for k := range baru {
		kunci[k] = true
	}
	var out []ubahan
	for k := range kunci {
		if abaikan[k] || abaikan[kolomDasar(k)] {
			continue
		}
		a, b := lama[k], baru[k]
		if (a == nil) != (b == nil) || (a != nil && *a != *b) {
			out = append(out, ubahan{k, a, b})
		}
	}
	sort.Slice(out, func(i, j int) bool { return out[i].kolom < out[j].kolom })
	return out
}

// kolomDasar: nama kolom tanpa awalan pembeda ("modal · huruf" -> "huruf").
func kolomDasar(k string) string {
	if i := strings.LastIndex(k, " · "); i >= 0 {
		return k[i+len(" · "):]
	}
	return k
}

// abaikanUmum: kolom teknis yang tidak berguna di riwayat.
var abaikanUmum = map[string]bool{
	"created_at": true, "updated_at": true, "sesi_mulai": true, "logo": true, "logo_tipe": true, "gambar": true,
	"terakhir_dihitung": true, "sinkron_at": true,
}

// rahasia: nilainya tidak pernah disimpan, hanya dicatat bahwa berubah.
var rahasia = map[string]bool{"password": true}

const maksNilai = 300

func ringkas(kolom string, v *string) any {
	if v == nil {
		return nil
	}
	if rahasia[kolomDasar(kolom)] {
		return "(disembunyikan)"
	}
	s := *v
	if len(s) > maksNilai {
		// Potong di batas karakter utuh.
		n := maksNilai
		for n > 0 && !utf8.RuneStart(s[n]) {
			n--
		}
		s = s[:n] + "…"
	}
	return s
}

// perangkat: nama komputer & aplikasi dari header (dibatasi panjangnya; kosong kalau aplikasi lama).
func perangkat(c *gin.Context) string {
	p := strings.TrimSpace(c.GetHeader(HeaderPerangkat))
	if utf8.RuneCountInString(p) > 100 {
		p = string([]rune(p)[:100])
	}
	return p
}

// Middleware mencatat perubahan untuk route yang terdaftar di sasaran. Dipasang setelah Auth & Izin.
func Middleware(db *sql.DB) gin.HandlerFunc {
	return func(c *gin.Context) {
		s, ok := sasaran[c.Request.Method+" "+c.FullPath()]
		if !ok || db == nil {
			c.Next()
			return
		}
		tabel, jenis := s.tabel, s.jenis
		if s.dariParam != nil {
			if tabel, jenis = s.dariParam(c); tabel == "" {
				c.Next()
				return
			}
		}
		id := s.idDari(c)
		sebelum, judul, err := s.potret(c, db, tabel, id)
		if err != nil || sebelum == nil {
			// Data tidak ada / gagal dibaca: biarkan handler yang menjawab, riwayat dilewati.
			if err != nil {
				log.Warn().Err(err).Str("route", c.FullPath()).Msg("riwayat: gagal memotret data")
			}
			c.Next()
			return
		}
		c.Next()
		if st := c.Writer.Status(); st < 200 || st >= 300 {
			return
		}
		sesudah, _, err := s.potret(c, db, tabel, id)
		if err != nil {
			log.Warn().Err(err).Str("route", c.FullPath()).Msg("riwayat: gagal memotret data sesudah")
			return
		}
		if err := catat(context.WithoutCancel(c), db, c, s, tabel, jenis, id, judul, sebelum, sesudah); err != nil {
			log.Error().Err(err).Str("route", c.FullPath()).Msg("riwayat: gagal mencatat")
		}
	}
}

// catat menulis riwayat: data hilang / deleted_at terisi = satu baris hapus, selain itu satu baris per kolom berubah.
func catat(ctx context.Context, db *sql.DB, c *gin.Context, s target, tabel, jenis, id, judul string, sebelum, sesudah potret) error {
	grup := uuid.NewString()
	dasar := []any{grup, api.StoreID(c), jenis, tabel, id, potong(judul, 200)}
	pelaku := []any{api.UserID(c), c.GetString("nama"), perangkat(c)}
	tulis := func(aksi, kolom string, lama, baru any) error {
		args := append(append(append([]any{}, dasar...), aksi, kolom, labelKolom(kolom)), lama, baru)
		args = append(args, pelaku...)
		_, err := db.ExecContext(ctx, `
			INSERT INTO riwayat_ubah (grup, store_id, jenis, tabel, baris_id, judul, aksi, kolom, label_kolom,
			                          nilai_lama, nilai_baru, user_id, user_nama, perangkat)
			VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`, args...)
		return err
	}
	dihapus := sesudah == nil || (sesudah["deleted_at"] != nil && sebelum["deleted_at"] == nil)
	if dihapus {
		return tulis("hapus", "", ringkasan(sebelum, s.abaikan), nil)
	}
	for _, u := range banding(sebelum, sesudah, gabungAbaikan(s.abaikan)) {
		if err := tulis("ubah", u.kolom, ringkas(u.kolom, u.lama), ringkas(u.kolom, u.baru)); err != nil {
			return err
		}
	}
	return nil
}

func gabungAbaikan(tambahan []string) map[string]bool {
	m := map[string]bool{}
	for k := range abaikanUmum {
		m[k] = true
	}
	for _, k := range tambahan {
		m[k] = true
	}
	return m
}

// ringkasan: isi data sebelum dihapus dalam satu teks "Label: nilai; ...".
func ringkasan(p potret, abaikan []string) string {
	ab := gabungAbaikan(abaikan)
	ab["id"], ab["store_id"], ab["deleted_at"], ab["deleted_by"] = true, true, true, true
	var kunci []string
	for k, v := range p {
		if !ab[k] && !ab[kolomDasar(k)] && !strings.HasSuffix(k, "_id") && v != nil && *v != "" {
			kunci = append(kunci, k)
		}
	}
	sort.Strings(kunci)
	var b strings.Builder
	for i, k := range kunci {
		if i > 0 {
			b.WriteString("; ")
		}
		fmt.Fprintf(&b, "%s: %v", labelKolom(k), ringkas(k, p[k]))
	}
	return potong(b.String(), 2000)
}

func potong(s string, n int) string {
	if utf8.RuneCountInString(s) <= n {
		return s
	}
	return string([]rune(s)[:n-1]) + "…"
}

// DaftarRoute dipakai test: route yang dicatat riwayatnya.
func DaftarRoute() []string {
	out := make([]string, 0, len(sasaran))
	for k := range sasaran {
		out = append(out, k)
	}
	return out
}

// Dilewati dipakai test: route tulis yang sengaja TIDAK dicatat sebagai riwayat ubah, beserta alasannya.
func Dilewati() map[string]string { return dilewati }
