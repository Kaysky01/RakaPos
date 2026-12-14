package katalog

import (
	"fmt"
	"strings"
)

// Kata kunci produk dipisah koma. Kata kunci biasa bisa digabung dengan kata lain saat mencari ("brake pad avanza");
// yang ditulis dalam kurung, mis. "(Sepatu Rem)", hanya ketemu kalau dicari sendiri ("sepatu rem").

// KataKunciGabung / KataKunciSendiri: ekspresi SQL isi kolom kata kunci di luar / di dalam kurung.
// Polanya tidak boleh memuat tanda tanya (dihitung sebagai parameter).
func KataKunciGabung(kolom string) string {
	return `REGEXP_REPLACE(` + kolom + `, '[(][^)]*([)]|$)', '')`
}

func KataKunciSendiri(kolom string) string {
	return `REGEXP_REPLACE(CONCAT(')', ` + kolom + `, '('), '[)][^(]*[(]', '|')`
}

const maksKataCari = 8

// KondisiCari menyusun syarat SQL pencarian bebas: setiap kata di q harus cocok dengan perKata (kata boleh cocok di
// kolom yang berbeda), ATAU seluruh q cocok dengan sendiri. Semua "?" di kedua syarat diisi pola LIKE.
// Kata berbentuk tahun juga cocok dengan rentang tahun mobil. Query pemakai harus punya alias p = produk.
func KondisiCari(q, perKata, sendiri string) (string, []any) {
	kata := strings.Fields(q)
	if len(kata) == 0 {
		return "", nil
	}
	utuh := "%" + strings.Join(kata, " ") + "%"
	if len(kata) > maksKataCari {
		kata = append(kata[:maksKataCari-1:maksKataCari-1], strings.Join(kata[maksKataCari-1:], " "))
	}
	var args []any
	isi := func(syarat, pola string) string {
		for range strings.Count(syarat, "?") {
			args = append(args, pola)
		}
		return "(" + syarat + ")"
	}
	syarat := make([]string, len(kata))
	for i, k := range kata {
		syarat[i] = isi(perKata, "%"+k+"%")
		if th, a := syaratTahun(k, append(kata[:i:i], kata[i+1:]...)); th != "" {
			syarat[i] = "(" + syarat[i] + " OR " + th + ")"
			args = append(args, a...)
		}
	}
	return "((" + strings.Join(syarat, " AND ") + ") OR " + isi(sendiri, utuh) + ")", args
}

// syaratTahun: kata "2018", "18", atau "16-20" cocok dengan mobil yang rentang tahunnya mencakup tahun itu
// (Innova 2016-2020). Kalau kata lain menyebut mobil di produk yang sama, tahunnya harus milik mobil itu:
// "avanza 2018" tidak cocok dengan "Avanza 2015, Innova 2016-2020". Kosong = bukan tahun.
func syaratTahun(kata string, lain []string) (string, []any) {
	g := polaTahun.FindStringSubmatch(kata)
	if g == nil {
		return "", nil
	}
	dari := tahunPenuh(g[1])
	sampai := dari
	if g[2] != "" {
		sampai = tahunPenuh(g[2])
	}
	sql := fmt.Sprintf(`EXISTS (SELECT 1 FROM produk_mobil yt JOIN mobil ym ON ym.id = yt.mobil_id
		WHERE yt.produk_id = p.id AND yt.tahun_dari <= %d AND COALESCE(yt.tahun_sampai, yt.tahun_dari) >= %d`, dari, sampai)
	var args []any
	for _, k := range lain {
		if polaTahun.MatchString(k) {
			continue
		}
		sql += ` AND (ym.nama LIKE ? OR ym.nama_layar LIKE ? OR NOT EXISTS (
			SELECT 1 FROM produk_mobil zt JOIN mobil zm ON zm.id = zt.mobil_id
			WHERE zt.produk_id = p.id AND (zm.nama LIKE ? OR zm.nama_layar LIKE ?)))`
		pola := "%" + k + "%"
		args = append(args, pola, pola, pola, pola)
	}
	return sql + ")", args
}

// pisahKataKunci memecah per koma; koma di dalam kurung tetap satu kata kunci.
func pisahKataKunci(teks string) []string {
	var out []string
	dalam, mulai := 0, 0
	tambah := func(s string) {
		if s = strings.Join(strings.Fields(s), " "); s != "" {
			out = append(out, s)
		}
	}
	for i := 0; i < len(teks); i++ {
		switch teks[i] {
		case '(':
			dalam++
		case ')':
			dalam = max(0, dalam-1)
		case ',', ';', '\n':
			if dalam == 0 {
				tambah(teks[mulai:i])
				mulai = i + 1
			}
		}
	}
	tambah(teks[mulai:])
	return out
}

// gabungKataKunci menambahkan kata kunci baru ke yang lama tanpa dobel. Kata yang sama memakai bentuk terbaru,
// jadi kurungnya bisa ditambah / dihilangkan lewat import.
func gabungKataKunci(lama, baru string) string {
	polos := func(s string) string { return strings.ToLower(strings.TrimSpace(strings.Trim(s, "()"))) }
	out := pisahKataKunci(lama)
	for _, b := range pisahKataKunci(baru) {
		ketemu := false
		for i := range out {
			if polos(out[i]) == polos(b) {
				out[i], ketemu = b, true
			}
		}
		if !ketemu {
			out = append(out, b)
		}
	}
	return strings.Join(out, ", ")
}
