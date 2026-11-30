package main

import (
	"context"
	"database/sql"
	"flag"
	"fmt"
	"log"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"time"

	"github.com/go-sql-driver/mysql"

	"github.com/rakapos/backend/internal/config"
)

var migrationsDir = filepath.Join("db", "migrations")

type Migration struct {
	Name string
	SQL  string
}

func main() {
	direction := flag.String("direction", "up", "Migration direction: up or down")
	dbURL := flag.String("db", "", "Database URL (or set DATABASE_URL env var)")
	flag.Parse()

	if p := config.LoadEnv(); p != "" {
		migrationsDir = filepath.Join(filepath.Dir(p), "db", "migrations")
	} else {
		log.Println("Warning: No .env file found, using environment variables")
	}

	if *dbURL == "" {
		*dbURL = os.Getenv("DATABASE_URL")
	}

	if *dbURL == "" {
		log.Fatal("DATABASE_URL not set. Run from backend/: go run ./cmd/migrate")
	}

	// File migrasi berisi banyak statement; driver MySQL menolaknya tanpa flag ini.
	if !strings.Contains(*dbURL, "multiStatements=") {
		sep := "?"
		if strings.Contains(*dbURL, "?") {
			sep = "&"
		}
		*dbURL += sep + "multiStatements=true"
	}

	// Instalasi baru: database belum ada, buat dulu.
	if err := buatDatabase(*dbURL); err != nil {
		log.Fatalf("Gagal membuat database: %v", err)
	}

	db, err := sql.Open("mysql", *dbURL)
	if err != nil {
		log.Fatalf("Failed to open database: %v", err)
	}
	defer db.Close()

	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()

	if err := db.PingContext(ctx); err != nil {
		log.Fatalf("Failed to ping database: %v", err)
	}

	log.Println("Connected to database")

	if err := createMigrationsTable(db); err != nil {
		log.Fatalf("Failed to create migrations table: %v", err)
	}

	migrations, err := loadMigrations(*direction)
	if err != nil {
		log.Fatalf("Failed to load migrations: %v", err)
	}

	log.Printf("Found %d migrations\n", len(migrations))

	for _, m := range migrations {
		if err := runMigration(db, m.Name, m.SQL, *direction); err != nil {
			log.Fatalf("Failed to run migration %s: %v", m.Name, err)
		}
	}

	log.Printf("Migrations %s completed successfully", *direction)

	if err := showStatus(db); err != nil {
		log.Printf("Warning: Failed to show status: %v", err)
	}
}

func createMigrationsTable(db *sql.DB) error {
	query := `
	CREATE TABLE IF NOT EXISTS migrations (
		id INT AUTO_INCREMENT PRIMARY KEY,
		name VARCHAR(255) NOT NULL UNIQUE,
		applied_at DATETIME DEFAULT CURRENT_TIMESTAMP
	)
	`
	_, err := db.Exec(query)
	return err
}

func loadMigrations(direction string) ([]Migration, error) {

	files, err := os.ReadDir(migrationsDir)
	if err != nil {
		return nil, err
	}

	var migrations []Migration
	suffix := ".up.sql"
	if direction == "down" {
		suffix = ".down.sql"
	}

	for _, file := range files {
		if !strings.HasSuffix(file.Name(), suffix) {
			continue
		}

		content, err := os.ReadFile(filepath.Join(migrationsDir, file.Name()))
		if err != nil {
			return nil, err
		}

		name := strings.TrimSuffix(file.Name(), suffix)
		migrations = append(migrations, Migration{
			Name: name,
			SQL:  string(content),
		})
	}

	if direction == "down" {
		sort.Slice(migrations, func(i, j int) bool {
			return migrations[i].Name > migrations[j].Name
		})
	} else {
		sort.Slice(migrations, func(i, j int) bool {
			return migrations[i].Name < migrations[j].Name
		})
	}

	return migrations, nil
}

func runMigration(db *sql.DB, name, sqlStr string, direction string) error {
	if direction == "up" {
		var exists int
		err := db.QueryRow("SELECT COUNT(*) FROM migrations WHERE name = ?", name).Scan(&exists)
		if err != nil {
			return err
		}

		if exists > 0 {
			log.Printf("Migration %s already applied, skipping", name)
			return nil
		}

		if _, err := db.Exec(sqlStr); err != nil {
			return fmt.Errorf("failed to execute SQL: %w", err)
		}

		if _, err := db.Exec("INSERT INTO migrations (name) VALUES (?)", name); err != nil {
			return fmt.Errorf("failed to record migration: %w", err)
		}

		log.Printf("Applied migration: %s", name)
	} else {
		if _, err := db.Exec(sqlStr); err != nil {
			return fmt.Errorf("failed to execute rollback SQL: %w", err)
		}

		if _, err := db.Exec("DELETE FROM migrations WHERE name = ?", name); err != nil {
			log.Printf("Warning: Failed to delete migration record: %v", err)
		}

		log.Printf("Rolled back migration: %s", name)
	}

	return nil
}

func showStatus(db *sql.DB) error {
	rows, err := db.Query(`
		SELECT name, applied_at
		FROM migrations
		ORDER BY name
	`)
	if err != nil {
		return err
	}
	defer rows.Close()

	fmt.Println("\nApplied Migrations:")
	fmt.Println("-----------------------------------------")
	for rows.Next() {
		var name string
		var appliedAt time.Time
		if err := rows.Scan(&name, &appliedAt); err != nil {
			return err
		}
		fmt.Printf("  %s (applied: %s)\n", name, appliedAt.Format("2006-01-02 15:04:05"))
	}

	return rows.Err()
}

// buatDatabase menjalankan CREATE DATABASE IF NOT EXISTS untuk nama database di DSN.
func buatDatabase(dsn string) error {
	cfg, err := mysql.ParseDSN(dsn)
	if err != nil {
		return err
	}
	nama := cfg.DBName
	if nama == "" || strings.Trim(nama, "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_") != "" {
		return fmt.Errorf("nama database %q tidak valid", nama)
	}
	cfg.DBName = ""
	db, err := sql.Open("mysql", cfg.FormatDSN())
	if err != nil {
		return err
	}
	defer db.Close()
	_, err = db.Exec("CREATE DATABASE IF NOT EXISTS `" + nama + "` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci")
	return err
}
