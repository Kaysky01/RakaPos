package gambar

import (
	"bytes"
	"image"
	"image/color"
	"image/jpeg"
	"image/png"
	"math/rand"
	"testing"
)

func pngUji(w, h int) []byte {
	img := image.NewNRGBA(image.Rect(0, 0, w, h))
	for y := 0; y < h; y++ {
		for x := 0; x < w; x++ {
			img.Set(x, y, color.NRGBA{uint8(x), uint8(y), uint8(x + y), 255})
		}
	}
	var buf bytes.Buffer
	_ = png.Encode(&buf, img)
	return buf.Bytes()
}

// fotoUji: gambar mirip foto (gradasi + derau) sebagai JPEG kualitas tinggi.
func fotoUji(w, h int) []byte {
	rng := rand.New(rand.NewSource(1))
	img := image.NewRGBA(image.Rect(0, 0, w, h))
	for y := 0; y < h; y++ {
		for x := 0; x < w; x++ {
			n := uint8(rng.Intn(40))
			img.Set(x, y, color.RGBA{uint8(x/5) + n, uint8(y/3) + n, uint8((x+y)/7) + n, 255})
		}
	}
	var buf bytes.Buffer
	_ = jpeg.Encode(&buf, img, &jpeg.Options{Quality: 95})
	return buf.Bytes()
}

func TestKompresWebPPerkecilDanFormat(t *testing.T) {
	asli := fotoUji(1200, 600)
	hasil, tipe, err := KompresWebP(asli, Opsi{MaksSisi: 512, Kualitas: 80})
	if err != nil {
		t.Fatal(err)
	}
	if tipe != TipeWebP {
		t.Errorf("tipe = %s", tipe)
	}
	cfg, format, err := image.DecodeConfig(bytes.NewReader(hasil))
	if err != nil {
		t.Fatal(err)
	}
	if format != "webp" {
		t.Errorf("format = %s, mau webp", format)
	}
	if cfg.Width != 512 || cfg.Height != 256 {
		t.Errorf("ukuran = %dx%d, mau 512x256", cfg.Width, cfg.Height)
	}
	if len(hasil) >= len(asli) {
		t.Errorf("hasil %d byte tidak lebih kecil dari asli %d byte", len(hasil), len(asli))
	}
}

func TestKompresWebPTolakBukanGambar(t *testing.T) {
	if _, _, err := KompresWebP([]byte("<script>alert(1)</script>"), OpsiLogo); err == nil {
		t.Error("data bukan gambar harus ditolak")
	}
}

// Logo PNG kecil berwarna rata yang tidak perlu diperkecil: kalau WebP lebih besar, PNG asli dipakai.
func TestKompresWebPPakaiAsliKalauLebihKecil(t *testing.T) {
	asli := pngUji(200, 100)
	hasil, tipe, err := KompresWebP(asli, OpsiLogo)
	if err != nil {
		t.Fatal(err)
	}
	if len(hasil) > len(asli) {
		t.Errorf("hasil %d byte lebih besar dari asli %d byte (tipe %s)", len(hasil), len(asli), tipe)
	}
}
