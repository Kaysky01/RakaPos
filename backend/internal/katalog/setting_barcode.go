package katalog

import (
	"fmt"
	"strings"

	"github.com/gin-gonic/gin"
	"github.com/rakapos/backend/internal/api"
)

func (h *Handler) getAturanBarcode(c *gin.Context) {
	a, err := LoadAturan(c, h.db, api.KatalogID(c))
	if err != nil {
		api.Error(c, err)
		return
	}
	h.kirimAturan(c, a)
}

func (h *Handler) kirimAturan(c *gin.Context, a AturanBarcode) {
	tidakPas, err := h.hitungKodeTidakPas(c, a)
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{"aturan": a, "total": a.Total(), "nota": a.Nota(), "kode_tidak_pas": tidakPas})
}

func (h *Handler) putAturanBarcode(c *gin.Context) {
	// Nilai lama jadi dasar: klien lama yang tidak mengirim huruf_asli tetap memakai huruf yang tersimpan.
	a, err := LoadAturan(c, h.db, api.KatalogID(c))
	if err != nil {
		api.Error(c, err)
		return
	}
	if !api.Bind(c, &a) {
		return
	}
	a.HurufAsli = strings.ToUpper(strings.TrimSpace(a.HurufAsli))
	if err := a.Validasi(); err != nil {
		api.Error(c, api.BadRequest(err.Error()))
		return
	}
	if _, err := h.db.ExecContext(c, `UPDATE stores SET panjang_kode_produk = ?, panjang_kode_mobil = ?,
		panjang_kode_merk = ?, panjang_kode_sales = ?, panjang_kode_acak = ?, huruf_kode_asli = ? WHERE id = ?`,
		a.Produk, a.Mobil, a.Merk, a.Sales, a.Acak, a.HurufAsli, api.KatalogID(c)); err != nil {
		api.Error(c, err)
		return
	}
	h.kirimAturan(c, a)
}

var jenisBerkode = []string{"produk", "mobil", "merk", "sales"}

// hitungKodeTidakPas: jumlah nama per jenis yang kodenya belum sesuai panjang aturan.
func (h *Handler) hitungKodeTidakPas(c *gin.Context, a AturanBarcode) (map[string]int, error) {
	out := map[string]int{}
	for _, j := range jenisBerkode {
		def := masters[j]
		var n int
		if err := h.db.QueryRowContext(c, fmt.Sprintf(
			`SELECT COUNT(*) FROM %s WHERE store_id = ? AND (CHAR_LENGTH(%s) <> ? OR NOT REGEXP_LIKE(%s, '^[A-Z0-9]+$', 'c'))`,
			def.table, def.kode, def.kode), api.KatalogID(c), a.panjangMaster(j)).Scan(&n); err != nil {
			return nil, err
		}
		out[j] = n
	}
	// Kode yang panjangnya sudah pas tetapi huruf awal asli/ori merk-nya salah (asli/ori tanpa huruf itu, atau bukan asli diawali huruf itu).
	for _, j := range jenisBerkode {
		def := masters[j]
		rows, err := h.db.QueryContext(c, fmt.Sprintf(`SELECT nama, %s FROM %s WHERE store_id = ? AND CHAR_LENGTH(%s) = ?
			AND REGEXP_LIKE(%s, '^[A-Z0-9]+$', 'c')`, def.kode, def.table, def.kode, def.kode), api.KatalogID(c), a.panjangMaster(j))
		if err != nil {
			return nil, err
		}
		for rows.Next() {
			var nama, kode string
			if err := rows.Scan(&nama, &kode); err != nil {
				rows.Close()
				return nil, err
			}
			if !kodeBolehJenis(j, nama, kode, a.huruf()) {
				out[j]++
			}
		}
		err = rows.Err()
		rows.Close()
		if err != nil {
			return nil, err
		}
	}
	return out, nil
}

// samakanKode membuat ulang kode barcode nama yang panjangnya belum sesuai aturan.
// Kode yang sudah pas tidak diubah; barcode stok yang sudah tercetak juga tidak ikut berubah.
func (h *Handler) samakanKode(c *gin.Context) {
	storeID := api.KatalogID(c)
	a, err := LoadAturan(c, h.db, storeID)
	if err != nil {
		api.Error(c, err)
		return
	}
	diubah := map[string]int{}
	for _, j := range jenisBerkode {
		def := masters[j]
		n := a.panjangMaster(j)
		rows, err := h.db.QueryContext(c, fmt.Sprintf(`SELECT id, nama, %s FROM %s WHERE store_id = ? ORDER BY nama`, def.kode, def.table), storeID)
		if err != nil {
			api.Error(c, err)
			return
		}
		type baris struct{ id, nama, kode string }
		var semua []baris
		for rows.Next() {
			var b baris
			if err := rows.Scan(&b.id, &b.nama, &b.kode); err != nil {
				rows.Close()
				api.Error(c, err)
				return
			}
			semua = append(semua, b)
		}
		rows.Close()

		// Kode yang sudah pas & tidak kembar dipertahankan; sisanya dibuat ulang.
		terpakai := map[string]bool{}
		var ulang []baris
		for _, b := range semua {
			if string(bersih(b.kode)) == b.kode && len(b.kode) == n && !terpakai[b.kode] && kodeBolehJenis(j, b.nama, b.kode, a.huruf()) {
				terpakai[b.kode] = true
			} else {
				ulang = append(ulang, b)
			}
		}
		for _, b := range ulang {
			kode, err := kodeBebas(kodeDasarJenis(j, b.nama, n, a.huruf()), func(k string) bool { return !terpakai[k] && kodeBolehJenis(j, b.nama, k, a.huruf()) })
			if err != nil {
				api.Error(c, api.Conflict(fmt.Sprintf("Kode %s habis untuk panjang %d, tambah panjang kodenya", j, n)))
				return
			}
			terpakai[kode] = true
			if _, err := h.db.ExecContext(c, fmt.Sprintf(`UPDATE %s SET %s = ? WHERE id = ?`, def.table, def.kode), kode, b.id); err != nil {
				api.Error(c, err)
				return
			}
		}
		diubah[j] = len(ulang)
	}
	api.OK(c, gin.H{"diubah": diubah})
}

// kodeBebas mencoba tiap kode dasar berurutan beserta variasinya; dasar berikutnya dipakai kalau
// semua variasi dasar sebelumnya tidak bebas (giliran huruf asli merk).
func kodeBebas(dasar []string, bebas func(string) bool) (string, error) {
	for _, d := range dasar {
		for i := 0; ; i++ {
			kode := d
			if i > 0 {
				var ok bool
				if kode, ok = varianKode(d, i); !ok {
					break
				}
			}
			if bebas(kode) {
				return kode, nil
			}
		}
	}
	return "", fmt.Errorf("habis")
}
