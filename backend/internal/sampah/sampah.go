// Package sampah: Recycle bin untuk data yang dihapus permanen.
//
// Simpan dipanggil di dalam transaksi tepat sebelum DELETE: baris induk, semua turunannya lewat foreign key
// ON DELETE CASCADE (rekursif), dan baris yang rujukannya akan dikosongkan (ON DELETE SET NULL) dipotret ke tabel
// recycle_bin. Relasi dibaca dari information_schema, jadi tabel baru otomatis ikut tanpa perlu didaftarkan.
// Pulihkan memasukkan lagi baris-baris itu (induk dulu) dan mengisi ulang rujukan yang dikosongkan.
package sampah

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"strings"

	"github.com/go-sql-driver/mysql"
	"github.com/google/uuid"
)

type Tabel struct {
	Nama  string      `json:"nama"`
	Kolom []string    `json:"kolom"`
	Baris [][]*string `json:"baris"`
}

// Rujukan: baris yang kolomnya di-NULL-kan oleh penghapusan (diisi lagi saat pulih).
type Rujukan struct {
	Tabel string   `json:"tabel"`
	Kolom string   `json:"kolom"`
	PK    string   `json:"pk"`
	ID    []string `json:"id"`
	Nilai []string `json:"nilai"`
}

type Paket struct {
	Tabel   []Tabel   `json:"tabel"`
	Rujukan []Rujukan `json:"rujukan"`
}

func (p Paket) JumlahBaris() int {
	n := 0
	for _, t := range p.Tabel {
		n += len(t.Baris)
	}
	return n
}

type fk struct {
	tabel, kolom, induk, aturan string
}

type DB interface {
	QueryContext(ctx context.Context, query string, args ...any) (*sql.Rows, error)
	ExecContext(ctx context.Context, query string, args ...any) (sql.Result, error)
	QueryRowContext(ctx context.Context, query string, args ...any) *sql.Row
}

func anak(ctx context.Context, q DB, tabel string) ([]fk, error) {
	rows, err := q.QueryContext(ctx, `
		SELECT k.TABLE_NAME, k.COLUMN_NAME, k.REFERENCED_COLUMN_NAME, r.DELETE_RULE
		FROM information_schema.KEY_COLUMN_USAGE k
		JOIN information_schema.REFERENTIAL_CONSTRAINTS r
		  ON r.CONSTRAINT_SCHEMA = k.CONSTRAINT_SCHEMA AND r.CONSTRAINT_NAME = k.CONSTRAINT_NAME
		WHERE k.TABLE_SCHEMA = DATABASE() AND k.REFERENCED_TABLE_SCHEMA = DATABASE() AND k.REFERENCED_TABLE_NAME = ?
		ORDER BY k.TABLE_NAME, k.COLUMN_NAME`, tabel)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []fk
	for rows.Next() {
		var f fk
		if err := rows.Scan(&f.tabel, &f.kolom, &f.induk, &f.aturan); err != nil {
			return nil, err
		}
		out = append(out, f)
	}
	return out, rows.Err()
}

func pkTunggal(ctx context.Context, q DB, tabel string) (string, error) {
	rows, err := q.QueryContext(ctx, `SELECT COLUMN_NAME FROM information_schema.KEY_COLUMN_USAGE
		WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = ? AND CONSTRAINT_NAME = 'PRIMARY'`, tabel)
	if err != nil {
		return "", err
	}
	defer rows.Close()
	var kolom []string
	for rows.Next() {
		var k string
		if err := rows.Scan(&k); err != nil {
			return "", err
		}
		kolom = append(kolom, k)
	}
	if len(kolom) != 1 {
		return "", fmt.Errorf("sampah: tabel %s tidak punya primary key tunggal", tabel)
	}
	return kolom[0], rows.Err()
}

func kutip(nama string) string { return "`" + strings.ReplaceAll(nama, "`", "") + "`" }

func tanda(n int) string { return strings.TrimSuffix(strings.Repeat("?,", n), ",") }

func ambil(ctx context.Context, q DB, tabel, kolom string, nilai []any) (Tabel, error) {
	t := Tabel{Nama: tabel}
	rows, err := q.QueryContext(ctx, "SELECT * FROM "+kutip(tabel)+" WHERE "+kutip(kolom)+" IN ("+tanda(len(nilai))+")", nilai...)
	if err != nil {
		return t, err
	}
	defer rows.Close()
	if t.Kolom, err = rows.Columns(); err != nil {
		return t, err
	}
	for rows.Next() {
		raw := make([]sql.RawBytes, len(t.Kolom))
		ptr := make([]any, len(raw))
		for i := range raw {
			ptr[i] = &raw[i]
		}
		if err := rows.Scan(ptr...); err != nil {
			return t, err
		}
		baris := make([]*string, len(raw))
		for i, r := range raw {
			if r != nil {
				s := string(r)
				baris[i] = &s
			}
		}
		t.Baris = append(t.Baris, baris)
	}
	return t, rows.Err()
}

func nilaiKolom(t Tabel, kolom string) []any {
	idx := -1
	for i, k := range t.Kolom {
		if k == kolom {
			idx = i
		}
	}
	var out []any
	sudah := map[string]bool{}
	for _, b := range t.Baris {
		if idx >= 0 && b[idx] != nil && !sudah[*b[idx]] {
			sudah[*b[idx]] = true
			out = append(out, *b[idx])
		}
	}
	return out
}

// Potret: baris tabel dengan PK id beserta turunannya.
func Potret(ctx context.Context, q DB, tabel, id string) (Paket, error) {
	var p Paket
	pk, err := pkTunggal(ctx, q, tabel)
	if err != nil {
		return p, err
	}
	akar, err := ambil(ctx, q, tabel, pk, []any{id})
	if err != nil {
		return p, err
	}
	if len(akar.Baris) == 0 {
		return p, sql.ErrNoRows
	}
	type antri struct {
		t     Tabel
		depth int
	}
	p.Tabel = append(p.Tabel, akar)
	daftar := []antri{{akar, 0}}
	for len(daftar) > 0 {
		cur := daftar[0]
		daftar = daftar[1:]
		if cur.depth > 8 {
			return p, errors.New("sampah: relasi data terlalu dalam")
		}
		relasi, err := anak(ctx, q, cur.t.Nama)
		if err != nil {
			return p, err
		}
		for _, f := range relasi {
			nilai := nilaiKolom(cur.t, f.induk)
			if len(nilai) == 0 {
				continue
			}
			switch f.aturan {
			case "CASCADE":
				t, err := ambil(ctx, q, f.tabel, f.kolom, nilai)
				if err != nil {
					return p, err
				}
				if len(t.Baris) > 0 {
					p.Tabel = append(p.Tabel, t)
					daftar = append(daftar, antri{t, cur.depth + 1})
				}
			case "SET NULL":
				pkAnak, err := pkTunggal(ctx, q, f.tabel)
				if err != nil {
					return p, err
				}
				rows, err := q.QueryContext(ctx, "SELECT "+kutip(pkAnak)+", "+kutip(f.kolom)+" FROM "+kutip(f.tabel)+
					" WHERE "+kutip(f.kolom)+" IN ("+tanda(len(nilai))+")", nilai...)
				if err != nil {
					return p, err
				}
				r := Rujukan{Tabel: f.tabel, Kolom: f.kolom, PK: pkAnak}
				for rows.Next() {
					var a, b string
					if err := rows.Scan(&a, &b); err != nil {
						rows.Close()
						return p, err
					}
					r.ID, r.Nilai = append(r.ID, a), append(r.Nilai, b)
				}
				rows.Close()
				if len(r.ID) > 0 {
					p.Rujukan = append(p.Rujukan, r)
				}
			}
		}
	}
	return p, nil
}

// Info: siapa yang menghapus & untuk tampilan.
type Info struct {
	StoreID, Jenis, Judul, UserID, UserNama string
}

// Simpan memotret lalu menyimpan ke recycle_bin (panggil di transaksi yang sama sebelum DELETE).
func Simpan(ctx context.Context, q DB, info Info, tabel, id string) error {
	p, err := Potret(ctx, q, tabel, id)
	if err != nil {
		return err
	}
	data, err := json.Marshal(p)
	if err != nil {
		return err
	}
	judul := []rune(info.Judul)
	if len(judul) > 200 {
		judul = judul[:200]
	}
	_, err = q.ExecContext(ctx, `INSERT INTO recycle_bin (id, store_id, jenis, judul, tabel, baris_id, data, user_id, user_nama)
		VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)`, uuid.NewString(), info.StoreID, info.Jenis, string(judul), tabel, id, data,
		kosongNil(info.UserID), info.UserNama)
	return err
}

func kosongNil(s string) any {
	if s == "" {
		return nil
	}
	return s
}

// ErrBentrok: data tidak bisa dipulihkan (nama/kode sudah dipakai lagi, atau induknya sudah tidak ada).
type ErrBentrok struct{ Pesan string }

func (e *ErrBentrok) Error() string { return e.Pesan }

// kolomDilewati: diisi ulang oleh MySQL (sinkron_at harus baru supaya server lokal menarik baris yang dipulihkan).
var kolomDilewati = map[string]bool{"sinkron_at": true}

// Pulihkan memasukkan kembali isi paket. Jalankan di dalam transaksi.
func Pulihkan(ctx context.Context, q DB, p Paket) error {
	for _, t := range p.Tabel {
		var kolom []string
		var idx []int
		for i, k := range t.Kolom {
			if !kolomDilewati[k] {
				kolom, idx = append(kolom, kutip(k)), append(idx, i)
			}
		}
		perintah := "INSERT INTO " + kutip(t.Nama) + " (" + strings.Join(kolom, ", ") + ") VALUES (" + tanda(len(kolom)) + ")"
		for _, b := range t.Baris {
			args := make([]any, len(idx))
			for j, i := range idx {
				if b[i] != nil {
					args[j] = *b[i]
				}
			}
			if _, err := q.ExecContext(ctx, perintah, args...); err != nil {
				return terjemah(err, t.Nama)
			}
		}
	}
	for _, r := range p.Rujukan {
		perintah := "UPDATE " + kutip(r.Tabel) + " SET " + kutip(r.Kolom) + " = ? WHERE " + kutip(r.PK) + " = ? AND " + kutip(r.Kolom) + " IS NULL"
		for i := range r.ID {
			if _, err := q.ExecContext(ctx, perintah, r.Nilai[i], r.ID[i]); err != nil {
				return terjemah(err, r.Tabel)
			}
		}
	}
	return nil
}

func terjemah(err error, tabel string) error {
	var me *mysql.MySQLError
	if errors.As(err, &me) {
		switch me.Number {
		case 1062:
			return &ErrBentrok{"Tidak bisa dipulihkan: sudah ada data dengan nama/kode yang sama (" + tabel + ")"}
		case 1452:
			return &ErrBentrok{"Tidak bisa dipulihkan: data induknya sudah tidak ada (mis. nama produk, merk, atau toko sudah dihapus)"}
		}
	}
	return err
}
