package api

import (
	"crypto/rand"
	"crypto/subtle"
	"encoding/hex"

	"github.com/gin-gonic/gin"
)

// HeaderPutarUlang: penanda request putar ulang transaksi offline (sinkron balik) dari dalam server sendiri.
const HeaderPutarUlang = "X-Putar-Ulang-Offline"

// rahasiaPutarUlang: acak per proses dan tidak pernah keluar dari server, jadi aplikasi tidak bisa memalsukan
// request putar ulang (mis. untuk menjual melebihi stok).
var rahasiaPutarUlang = func() string {
	b := make([]byte, 32)
	if _, err := rand.Read(b); err != nil {
		panic(err)
	}
	return hex.EncodeToString(b)
}()

// RahasiaPutarUlang: nilai header untuk request putar ulang internal.
func RahasiaPutarUlang() string { return rahasiaPutarUlang }

// PutarUlangOffline: request ini memutar ulang transaksi yang sudah terjadi saat offline. Barang sudah keluar
// dari toko, jadi penjualan tetap dicatat walau stok online kurang (stok jadi minus & ditandai untuk dicek).
func PutarUlangOffline(c *gin.Context) bool {
	h := c.GetHeader(HeaderPutarUlang)
	return h != "" && subtle.ConstantTimeCompare([]byte(h), []byte(rahasiaPutarUlang)) == 1
}
