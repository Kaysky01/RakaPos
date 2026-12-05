package auth

import (
	"context"
	"database/sql"

	"github.com/rs/zerolog/log"
	"golang.org/x/crypto/bcrypt"
)

// passwordBawaan: password akun awal dari migrasi 000001.
const passwordBawaan = "admin123"

// PeringatanPasswordBawaan mencatat peringatan di log kalau ada akun aktif yang masih memakai password bawaan.
func PeringatanPasswordBawaan(ctx context.Context, db *sql.DB) {
	rows, err := db.QueryContext(ctx, `SELECT username, password FROM users WHERE is_active = 1 AND deleted_at IS NULL AND pemilik = 1`)
	if err != nil {
		return
	}
	defer rows.Close()
	for rows.Next() {
		var nama, hash string
		if rows.Scan(&nama, &hash) == nil && bcrypt.CompareHashAndPassword([]byte(hash), []byte(passwordBawaan)) == nil {
			log.Warn().Str("username", nama).Msg("Akun pemilik masih memakai password bawaan admin123 — segera ganti di aplikasi Admin")
		}
	}
}
