package config

import (
	"os"
	"path/filepath"

	"github.com/joho/godotenv"
)

// LoadEnv memuat .env di samping executable (instalasi), atau .env terdekat
// dari folder kerja ke atas (saat `go run` dari subfolder mana pun).
// Mengembalikan path yang dimuat, atau "" kalau tidak ada.
func LoadEnv() string {
	var kandidat []string
	if exe, err := os.Executable(); err == nil {
		kandidat = append(kandidat, filepath.Join(filepath.Dir(exe), ".env"))
	}
	if dir, err := os.Getwd(); err == nil {
		for {
			kandidat = append(kandidat, filepath.Join(dir, ".env"))
			parent := filepath.Dir(dir)
			if parent == dir {
				break
			}
			dir = parent
		}
	}
	for _, p := range kandidat {
		if _, err := os.Stat(p); err == nil && godotenv.Load(p) == nil {
			return p
		}
	}
	return ""
}
