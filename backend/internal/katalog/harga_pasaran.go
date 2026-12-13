package katalog

import (
	"context"
	"database/sql"
	"encoding/json"
	"fmt"
	"sort"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/rakapos/backend/internal/api"
	"github.com/rs/zerolog/log"
)

// Pembulatan: harga rata-rata di rentang [Dari, Sampai] dibulatkan ke atas ke kelipatan Bulat.
type Pembulatan struct {
	Dari   int64 `json:"dari"`
	Sampai int64 `json:"sampai"`
	Bulat  int64 `json:"bulat"`
}

// bulatkan: dibulatkan ke ATAS (harga jual tidak turun karena pembulatan).
// Celah antar rentang (mis. 20.001–20.999 pada 0–20.000 & 21.000–100.000) ikut rentang di bawahnya, supaya tidak
// ada harga yang lolos tanpa pembulatan. Di bawah rentang pertama / di atas rentang terakhir = apa adanya.
func bulatkan(harga int64, aturan []Pembulatan) int64 {
	var pakai *Pembulatan
	var atasTerakhir int64 = -1
	for i := range aturan {
		p := &aturan[i]
		if p.Bulat <= 0 {
			continue
		}
		// Rentang dengan "dari" terbesar yang ≤ harga.
		if p.Dari <= harga && (pakai == nil || p.Dari > pakai.Dari) {
			pakai = p
		}
		if p.Sampai > atasTerakhir {
			atasTerakhir = p.Sampai
		}
	}
	if pakai == nil || harga > atasTerakhir {
		return harga
	}
	return (harga + pakai.Bulat - 1) / pakai.Bulat * pakai.Bulat
}

func validasiPembulatan(list []Pembulatan) error {
	for i, p := range list {
		if p.Dari < 0 || p.Sampai < p.Dari || p.Bulat < 1 {
			return api.BadRequest(fmt.Sprintf("Pembulatan baris %d: harga 'sampai' harus ≥ 'dari' dan pembulatan minimal Rp 1", i+1))
		}
		for j := 0; j < i; j++ {
			if p.Dari <= list[j].Sampai && list[j].Dari <= p.Sampai {
				return api.BadRequest(fmt.Sprintf("Rentang harga baris %d bertumpuk dengan baris %d", i+1, j+1))
			}
		}
	}
	return nil
}

type settingHargaPasaran struct {
	PeriodeBulan     int          `json:"periode_bulan"`
	Pembulatan       []Pembulatan `json:"pembulatan"`
	TerakhirDihitung *string      `json:"terakhir_dihitung"`
}

// Pembulatan bawaan sesuai contoh mockup.
var pembulatanBawaan = []Pembulatan{{Dari: 0, Sampai: 20000, Bulat: 500}, {Dari: 21000, Sampai: 100000, Bulat: 5000}}

// bacaSettingHargaPasaran: belum pernah disimpan = periode setting stok ideal, bawaan 3 bulan.
func bacaSettingHargaPasaran(ctx context.Context, db *sql.DB, storeID string) (settingHargaPasaran, error) {
	var s settingHargaPasaran
	var t sql.NullTime
	var raw sql.NullString
	err := db.QueryRowContext(ctx, `
		SELECT COALESCE(sh.periode_bulan, IF(st.periode_satuan = 'bulan', st.periode_bulan, NULL), 3), sh.pembulatan, sh.terakhir_dihitung
		FROM stores x
		LEFT JOIN setting_harga_pasaran sh ON sh.store_id = x.id
		LEFT JOIN setting_stok_ideal st ON st.store_id = x.id
		WHERE x.id = ?`, storeID).Scan(&s.PeriodeBulan, &raw, &t)
	if err != nil {
		return s, err
	}
	s.Pembulatan = pembulatanBawaan
	if raw.Valid && raw.String != "" {
		var list []Pembulatan
		if json.Unmarshal([]byte(raw.String), &list) == nil {
			s.Pembulatan = list
		}
	}
	if t.Valid {
		v := t.Time.Format(time.RFC3339)
		s.TerakhirDihitung = &v
	}
	return s, nil
}

func (h *Handler) getSettingHargaPasaran(c *gin.Context) {
	storeID := api.KatalogID(c)
	s, err := bacaSettingHargaPasaran(c, h.db, storeID)
	if err != nil {
		api.Error(c, err)
		return
	}
	var otomatis, usulan int
	if err := h.db.QueryRowContext(c, `
		SELECT COUNT(*), COUNT(u.produk_merk_id) FROM produk_merk pm JOIN produk p ON p.id = pm.produk_id
		LEFT JOIN harga_pasaran_usulan u ON u.produk_merk_id = pm.id
		WHERE p.store_id = ? AND pm.harga_pasaran_otomatis = 1`, storeID).Scan(&otomatis, &usulan); err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{
		"periode_bulan": s.PeriodeBulan, "pembulatan": s.Pembulatan, "terakhir_dihitung": s.TerakhirDihitung,
		"jumlah_otomatis": otomatis, "jumlah_usulan": usulan,
	})
}

// putSettingHargaPasaran hanya menyimpan; hitung ulang lewat jadwal atau tombol "Update Harga Pasaran Sekarang".
// Simpan pertama kali memulai jadwal dari sekarang (update berikutnya N bulan lagi).
func (h *Handler) putSettingHargaPasaran(c *gin.Context) {
	var b settingHargaPasaran
	if !api.Bind(c, &b) {
		return
	}
	if b.PeriodeBulan < 1 {
		api.Error(c, api.BadRequest("Update minimal tiap 1 bulan"))
		return
	}
	if b.Pembulatan == nil {
		b.Pembulatan = []Pembulatan{}
	}
	sort.Slice(b.Pembulatan, func(i, j int) bool { return b.Pembulatan[i].Dari < b.Pembulatan[j].Dari })
	if err := validasiPembulatan(b.Pembulatan); err != nil {
		api.Error(c, err)
		return
	}
	raw, _ := json.Marshal(b.Pembulatan)
	if _, err := h.db.ExecContext(c, `
		INSERT INTO setting_harga_pasaran (store_id, periode_bulan, pembulatan, terakhir_dihitung) VALUES (?, ?, ?, NOW())
		ON DUPLICATE KEY UPDATE periode_bulan = VALUES(periode_bulan), pembulatan = VALUES(pembulatan)`,
		api.KatalogID(c), b.PeriodeBulan, string(raw)); err != nil {
		api.Error(c, err)
		return
	}
	h.getSettingHargaPasaran(c)
}

// HasilHargaPasaran: Naik = langsung dipakai; Usulan = harga baru lebih rendah, menunggu konfirmasi per produk.
type HasilHargaPasaran struct {
	Naik   int `json:"naik"`
	Usulan int `json:"usulan"`
}

// HitungHargaPasaran: merk dengan harga pasaran otomatis = rata-rata harga jual N bulan terakhir (semua toko satu
// kelompok), dibulatkan sesuai setting. Harga naik / harga pertama langsung dipakai; harga turun masuk usulan.
// Merk yang belum terjual dalam periode itu tidak diubah. storeID = pusat pemilik katalog.
func HitungHargaPasaran(ctx context.Context, db *sql.DB, storeID string) (HasilHargaPasaran, error) {
	var hasil HasilHargaPasaran
	s, err := bacaSettingHargaPasaran(ctx, db, storeID)
	if err != nil {
		return hasil, err
	}
	rows, err := db.QueryContext(ctx, `
		SELECT pm.id, pm.harga_pasaran, t.rata
		FROM produk_merk pm
		JOIN produk p ON p.id = pm.produk_id
		JOIN (
			SELECT pi.produk_merk_id, ROUND(SUM(pi.total) / SUM(pi.qty)) AS rata
			FROM penjualan_item pi
			JOIN penjualan pj ON pj.id = pi.penjualan_id
			WHERE pj.store_id IN (`+api.TokoKelompokSQL+`) AND pj.deleted_at IS NULL AND pi.deleted_at IS NULL
			  AND pj.status IN ('lunas', 'bon') AND pi.qty > 0
			  AND pj.created_at >= NOW() - INTERVAL ? MONTH
			GROUP BY pi.produk_merk_id
		) t ON t.produk_merk_id = pm.id
		WHERE p.store_id = ? AND pm.harga_pasaran_otomatis = 1`, storeID, s.PeriodeBulan, storeID)
	if err != nil {
		return hasil, err
	}
	type baris struct {
		id         string
		lama, baru int64
	}
	var list []baris
	for rows.Next() {
		var b baris
		var rata float64
		if err := rows.Scan(&b.id, &b.lama, &rata); err != nil {
			rows.Close()
			return hasil, err
		}
		b.baru = bulatkan(int64(rata), s.Pembulatan)
		list = append(list, b)
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return hasil, err
	}

	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		return hasil, err
	}
	defer tx.Rollback()
	for _, b := range list {
		switch {
		case b.baru == b.lama:
			_, err = tx.ExecContext(ctx, `DELETE FROM harga_pasaran_usulan WHERE produk_merk_id = ?`, b.id)
		case b.baru > b.lama || b.lama == 0:
			hasil.Naik++
			if _, err = tx.ExecContext(ctx, `UPDATE produk_merk SET harga_pasaran = ?, harga_pasaran_tanggal = CURDATE(), harga_pasaran_diubah = NOW() WHERE id = ?`,
				b.baru, b.id); err == nil {
				_, err = tx.ExecContext(ctx, `DELETE FROM harga_pasaran_usulan WHERE produk_merk_id = ?`, b.id)
			}
		default:
			hasil.Usulan++
			_, err = tx.ExecContext(ctx, `
				INSERT INTO harga_pasaran_usulan (produk_merk_id, harga_lama, harga_baru, dibuat_at) VALUES (?, ?, ?, NOW())
				ON DUPLICATE KEY UPDATE harga_lama = VALUES(harga_lama), harga_baru = VALUES(harga_baru), dibuat_at = NOW()`,
				b.id, b.lama, b.baru)
		}
		if err != nil {
			return hasil, err
		}
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO setting_harga_pasaran (store_id, periode_bulan, terakhir_dihitung) VALUES (?, ?, NOW())
		ON DUPLICATE KEY UPDATE terakhir_dihitung = NOW()`, storeID, s.PeriodeBulan); err != nil {
		return hasil, err
	}
	return hasil, tx.Commit()
}

// updateHargaPasaran: tombol "Update Harga Pasaran Sekarang (hari ini)".
func (h *Handler) updateHargaPasaran(c *gin.Context) {
	hasil, err := HitungHargaPasaran(c, h.db, api.KatalogID(c))
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, hasil)
}

func (h *Handler) listUsulanHargaPasaran(c *gin.Context) {
	storeID := api.KatalogID(c)
	rows, err := h.db.QueryContext(c, `
		SELECT u.produk_merk_id, p.id, np.nama, m.nama, u.harga_lama, u.harga_baru, u.dibuat_at,
		       pm.harga_pasaran_tanggal, pm.harga_pasaran_diubah
		FROM harga_pasaran_usulan u
		JOIN produk_merk pm ON pm.id = u.produk_merk_id
		JOIN produk p ON p.id = pm.produk_id
		JOIN nama_produk np ON np.id = p.nama_produk_id
		JOIN merk m ON m.id = pm.merk_id
		WHERE p.store_id = ?
		ORDER BY np.nama, m.nama`, storeID)
	if err != nil {
		api.Error(c, err)
		return
	}
	defer rows.Close()
	mobil, err := MobilTeksMap(c, h.db, storeID)
	if err != nil {
		api.Error(c, err)
		return
	}
	out := []gin.H{}
	for rows.Next() {
		var pmID, produkID, produk, merk string
		var lama, baru int64
		var dibuat time.Time
		var tglLama, waktuLama sql.NullTime
		if err := rows.Scan(&pmID, &produkID, &produk, &merk, &lama, &baru, &dibuat, &tglLama, &waktuLama); err != nil {
			api.Error(c, err)
			return
		}
		out = append(out, gin.H{
			"produk_merk_id": pmID, "produk": produk, "mobil": mobil[produkID], "merk": merk,
			"harga_lama": lama, "harga_baru": baru, "dibuat_at": dibuat.Format(time.RFC3339),
			// Kapan harga lama (harga pasaran sekarang) terakhir diubah.
			"harga_lama_tanggal": nullTanggal(tglLama), "harga_lama_diubah": nullWaktu(waktuLama),
		})
	}
	if err := rows.Err(); err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, out)
}

// putusUsulanHargaPasaran: Setujui = pakai harga baru (lebih rendah); Tolak = harga lama tetap. Keduanya menghapus usulan.
func (h *Handler) putusUsulanHargaPasaran(c *gin.Context) {
	var b struct {
		Setujui []string `json:"setujui"`
		Tolak   []string `json:"tolak"`
	}
	if !api.Bind(c, &b) {
		return
	}
	storeID := api.KatalogID(c)
	var diupdate int
	err := h.tx(c, func(tx *sql.Tx) error {
		milik := `produk_merk_id IN (SELECT pm.id FROM produk_merk pm JOIN produk p ON p.id = pm.produk_id WHERE p.store_id = ?)`
		for _, id := range b.Setujui {
			res, err := tx.ExecContext(c, `
				UPDATE produk_merk pm JOIN harga_pasaran_usulan u ON u.produk_merk_id = pm.id
				JOIN produk p ON p.id = pm.produk_id
				SET pm.harga_pasaran = u.harga_baru, pm.harga_pasaran_tanggal = CURDATE(), pm.harga_pasaran_diubah = NOW()
				WHERE pm.id = ? AND p.store_id = ?`, id, storeID)
			if err != nil {
				return err
			}
			if n, _ := res.RowsAffected(); n > 0 {
				diupdate++
			}
		}
		ids := append(append([]string{}, b.Setujui...), b.Tolak...)
		if len(ids) == 0 {
			return nil
		}
		args := []any{}
		for _, id := range ids {
			args = append(args, id)
		}
		args = append(args, storeID)
		_, err := tx.ExecContext(c, `DELETE FROM harga_pasaran_usulan WHERE produk_merk_id IN (?`+
			strings.Repeat(", ?", len(ids)-1)+`) AND `+milik, args...)
		return err
	})
	if err != nil {
		api.Error(c, err)
		return
	}
	api.OK(c, gin.H{"diupdate": diupdate})
}

// jadwalHargaPasaran: dipanggil tiap jam oleh JadwalStokIdeal; hitung ulang store yang sudah lewat N bulan.
func jadwalHargaPasaran(ctx context.Context, db *sql.DB) {
	rows, err := db.QueryContext(ctx, `
		SELECT store_id FROM setting_harga_pasaran
		WHERE terakhir_dihitung IS NULL OR terakhir_dihitung + INTERVAL periode_bulan MONTH <= NOW()`)
	if err != nil {
		log.Error().Err(err).Msg("cek jadwal harga pasaran")
		return
	}
	var stores []string
	for rows.Next() {
		var id string
		if rows.Scan(&id) == nil {
			stores = append(stores, id)
		}
	}
	rows.Close()
	for _, id := range stores {
		hasil, err := HitungHargaPasaran(ctx, db, id)
		if err != nil {
			log.Error().Err(err).Str("store", id).Msg("hitung harga pasaran")
			continue
		}
		log.Info().Str("store", id).Int("naik", hasil.Naik).Int("usulan_turun", hasil.Usulan).Msg("harga pasaran dihitung ulang")
	}
}
