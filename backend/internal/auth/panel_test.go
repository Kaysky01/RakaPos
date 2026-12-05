package auth

import (
	"os"
	"regexp"
	"slices"
	"testing"
)

func TestPanelPeranValid(t *testing.T) {
	for _, peran := range []string{RoleAdmin, RoleKasir, RolePenjualan} {
		ps := PanelPeran(peran)
		if len(ps) == 0 {
			t.Fatalf("peran %s tanpa panel", peran)
		}
		for _, p := range ps {
			if !PanelValid(p) {
				t.Errorf("peran %s: panel %q tidak dikenal", peran, p)
			}
		}
	}
	if PanelValid("hapus_semua") {
		t.Error("panel asing dianggap valid")
	}
}

// Template panel di migrasi 000025 harus sama persis dengan PanelPeran.
func TestTemplateMigrasiSamaDenganPanelPeran(t *testing.T) {
	b, err := os.ReadFile("../../db/migrations/000025_akses_toko.up.sql")
	if err != nil {
		t.Fatal(err)
	}
	re := regexp.MustCompile(`SELECT '(\w+)'(?: AS peran)?, '(\w+)'`)
	dariMigrasi := map[string][]string{}
	for _, m := range re.FindAllStringSubmatch(string(b), -1) {
		dariMigrasi[m[1]] = append(dariMigrasi[m[1]], m[2])
	}
	for _, peran := range []string{RoleAdmin, RoleKasir, RolePenjualan} {
		if !slices.Equal(dariMigrasi[peran], PanelPeran(peran)) {
			t.Errorf("peran %s: migrasi %v, kode %v", peran, dariMigrasi[peran], PanelPeran(peran))
		}
	}
}
