package auth

import (
	"context"
	"database/sql"
	"slices"
	"strings"
)

// TokoAkses: toko yang boleh dibuka akun beserta panelnya di toko itu.
type TokoAkses struct {
	ID           string   `json:"id"`
	Kode         string   `json:"kode"`
	Nama         string   `json:"nama"`
	Tipe         string   `json:"tipe"` // pusat | cabang
	KelompokID   string   `json:"kelompok_id"`
	KelompokNama string   `json:"kelompok_nama"`
	Peran        string   `json:"peran"` // admin | kasir | penjualan | khusus | pemilik
	Panel        []string `json:"panel"`
	// Aktif: false hanya muncul untuk pemilik (pemilik tetap bisa membuka toko nonaktif).
	Aktif bool `json:"aktif"`
}

type queryer interface {
	QueryContext(ctx context.Context, query string, args ...any) (*sql.Rows, error)
}

// DaftarTokoAkses: semua toko aktif yang boleh dibuka akun. Pemilik: seluruh toko (termasuk nonaktif) dengan semua
// panel.
// Urut per kelompok (regional), pusat dulu baru cabang.
func DaftarTokoAkses(ctx context.Context, db queryer, userID string, pemilik bool) ([]TokoAkses, error) {
	var rows *sql.Rows
	var err error
	if pemilik {
		rows, err = db.QueryContext(ctx, `
			SELECT s.id, s.kode, s.nama, s.tipe, COALESCE(k.id, ''), COALESCE(k.nama, ''), 'pemilik', '', s.aktif
			FROM stores s LEFT JOIN kelompok_toko k ON k.id = s.kelompok_id
			ORDER BY COALESCE(k.nama, s.nama), s.tipe = 'cabang', s.nama`)
	} else {
		rows, err = db.QueryContext(ctx, `
			SELECT s.id, s.kode, s.nama, s.tipe, COALESCE(k.id, ''), COALESCE(k.nama, ''), a.peran,
			       COALESCE((SELECT GROUP_CONCAT(ap.panel) FROM akses_panel ap
			                 WHERE ap.user_id = a.user_id AND ap.store_id = a.store_id), ''), s.aktif
			FROM akses_toko a
			JOIN stores s ON s.id = a.store_id AND s.aktif = 1
			LEFT JOIN kelompok_toko k ON k.id = s.kelompok_id
			WHERE a.user_id = ?
			ORDER BY COALESCE(k.nama, s.nama), s.tipe = 'cabang', s.nama`, userID)
	}
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []TokoAkses{}
	for rows.Next() {
		var t TokoAkses
		var panel string
		if err := rows.Scan(&t.ID, &t.Kode, &t.Nama, &t.Tipe, &t.KelompokID, &t.KelompokNama, &t.Peran, &panel,
			&t.Aktif); err != nil {
			return nil, err
		}
		if pemilik {
			t.Panel = PanelPeran(RoleAdmin)
		} else {
			t.Panel = UrutPanel(strings.Split(panel, ","))
		}
		out = append(out, t)
	}
	return out, rows.Err()
}

// UrutPanel: buang panel kosong/asing/dobel dan urutkan sesuai DaftarPanel.
func UrutPanel(ps []string) []string {
	out := []string{}
	for _, d := range DaftarPanel {
		if slices.Contains(ps, d.Kode) {
			out = append(out, d.Kode)
		}
	}
	return out
}

// PeranDariPanel: nama template kalau panel persis sama dengan template peran, selain itu "khusus".
func PeranDariPanel(panel []string) string {
	for _, p := range []string{RoleAdmin, RoleKasir, RolePenjualan} {
		if slices.Equal(UrutPanel(panel), PanelPeran(p)) {
			return p
		}
	}
	return PeranKhusus
}

// BolehAplikasi: panel yang dibutuhkan untuk membuka aplikasi. Kasir & Penjualan butuh panelnya sendiri;
// Menu Admin butuh minimal satu panel selain Kasir/Penjualan.
func BolehAplikasi(aplikasi string, panel []string) bool {
	switch aplikasi {
	case RoleKasir:
		return slices.Contains(panel, PanelKasir)
	case RolePenjualan:
		return slices.Contains(panel, PanelPenjualan)
	case RoleAdmin:
		for _, p := range panel {
			if p != PanelKasir && p != PanelPenjualan {
				return true
			}
		}
	}
	return false
}
