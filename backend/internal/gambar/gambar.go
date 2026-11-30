// Package gambar memproses gambar yang diupload (logo toko, iklan Layar Pelanggan):
// isi file benar-benar didekode (tidak percaya tipe dari client), diperkecil kalau terlalu besar,
// lalu dikompres ulang menjadi WebP supaya database dan sinkronisasi ke komputer toko tetap ringan.
package gambar

import (
	"bytes"
	"errors"
	"image"
	"image/draw"
	_ "image/gif" // daftarkan dekoder GIF
	_ "image/jpeg"
	_ "image/png"

	"github.com/gen2brain/webp" // dekoder + enkoder WebP murni Go (tanpa cgo)
	_ "golang.org/x/image/bmp"
	xdraw "golang.org/x/image/draw"
)

// TipeWebP: tipe MIME hasil kompresi.
const TipeWebP = "image/webp"

// maksPiksel: batas lebar×tinggi sebelum didekode, mencegah "bom dekompresi" (file kecil berukuran piksel raksasa).
const maksPiksel = 40_000_000

var ErrBukanGambar = errors.New("file bukan gambar PNG, JPG, WEBP, BMP, atau GIF yang valid")

// Opsi kompresi.
type Opsi struct {
	MaksSisi int // sisi terpanjang hasil (piksel); gambar lebih besar diperkecil proporsional
	Kualitas int // 1–100 (lossy)
}

var (
	// Logo: dicetak kecil di nota & tampil di header, 512 px sudah tajam.
	OpsiLogo = Opsi{MaksSisi: 512, Kualitas: 90}
	// Iklan: layar pelanggan Full HD.
	OpsiIklan = Opsi{MaksSisi: 1920, Kualitas: 80}
)

// KompresWebP mendekode data, memperkecil kalau perlu, lalu mengompres ke WebP. Mengembalikan data dan tipe MIME.
// Kalau gambar tidak perlu diperkecil dan WebP-nya justru lebih besar (mis. logo PNG warna rata yang sudah kecil),
// file asli yang sudah terbukti gambar valid dipakai.
func KompresWebP(data []byte, o Opsi) ([]byte, string, error) {
	cfg, format, err := image.DecodeConfig(bytes.NewReader(data))
	if err != nil {
		return nil, "", ErrBukanGambar
	}
	if cfg.Width <= 0 || cfg.Height <= 0 || cfg.Width*cfg.Height > maksPiksel {
		return nil, "", errors.New("resolusi gambar terlalu besar")
	}
	img, _, err := image.Decode(bytes.NewReader(data))
	if err != nil {
		return nil, "", ErrBukanGambar
	}
	kecil := perkecil(img, o.MaksSisi)
	diperkecil := kecil.Bounds().Dx() != cfg.Width || kecil.Bounds().Dy() != cfg.Height

	var buf bytes.Buffer
	if err := webp.Encode(&buf, kecil, webp.Options{Quality: o.Kualitas, Method: 4}); err != nil {
		return nil, "", err
	}
	if !diperkecil && buf.Len() >= len(data) && format != "bmp" {
		return data, "image/" + format, nil
	}
	return buf.Bytes(), TipeWebP, nil
}

func perkecil(img image.Image, maks int) image.Image {
	b := img.Bounds()
	w, h := b.Dx(), b.Dy()
	if maks <= 0 || (w <= maks && h <= maks) {
		return img
	}
	if w >= h {
		h = h * maks / w
		w = maks
	} else {
		w = w * maks / h
		h = maks
	}
	dst := image.NewNRGBA(image.Rect(0, 0, max(w, 1), max(h, 1)))
	xdraw.CatmullRom.Scale(dst, dst.Bounds(), img, b, draw.Over, nil)
	return dst
}
