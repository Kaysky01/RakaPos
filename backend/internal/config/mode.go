package config

import (
	"os"
	"strconv"
	"strings"
	"time"
)

// ModeLokal: server ini adalah server lokal toko (cadangan offline) yang menyalin data dari server online.
// Diatur di .env: MODE=lokal, SINKRON_URL=https://..., SINKRON_KUNCI=RKS-..., SINKRON_DETIK=120 (opsional).
func ModeLokal() bool { return strings.EqualFold(strings.TrimSpace(os.Getenv("MODE")), "lokal") }

// Sinkron: alamat server online, kunci server lokal, dan jeda antar sinkron.
func Sinkron() (server, kunci string, jeda time.Duration) {
	jeda = 2 * time.Minute
	if d, err := strconv.Atoi(os.Getenv("SINKRON_DETIK")); err == nil && d >= 15 {
		jeda = time.Duration(d) * time.Second
	}
	return strings.TrimSpace(os.Getenv("SINKRON_URL")), strings.TrimSpace(os.Getenv("SINKRON_KUNCI")), jeda
}
