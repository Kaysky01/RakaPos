"""Membuat ikon Windows ketiga aplikasi (butuh Pillow): python installer/ikon/buat_ikon.py
Kalau nanti ada logo resmi, cukup ganti app_icon.ico di windows/runner/resources tiap aplikasi lalu build ulang."""
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

APPS = Path(__file__).resolve().parents[2] / 'frontend' / 'apps'
WARNA = {'menu_kasir': '#0F172A', 'kasir': '#16A34A', 'penjualan': '#4169E1'}
UKURAN = [16, 20, 24, 32, 40, 48, 64, 128, 256]
FONT = 'C:/Windows/Fonts/ariblk.ttf'
GARIS = [3, 1, 2, 1, 1, 3, 1, 2, 2, 1, 3]  # tebal garis barcode, diselingi jarak 1


def gambar(warna, n):
    s = n * 8 if n < 128 else n * 4
    im = Image.new('RGBA', (s, s), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    d.rounded_rectangle((0, 0, s - 1, s - 1), radius=int(s * 0.2), fill=warna)
    barcode = n >= 32  # di ukuran kecil garisnya jadi buram: cukup huruf R
    tinggi = s * (0.50 if barcode else 0.68)
    f = ImageFont.truetype(FONT, int(tinggi / 0.716))
    x0, y0, x1, y1 = d.textbbox((0, 0), 'R', font=f)
    atas = s * 0.15 if barcode else (s - (y1 - y0)) / 2
    d.text(((s - (x1 - x0)) / 2 - x0, atas - y0), 'R', font=f, fill='white')
    if barcode:
        satuan = s * 0.60 / (sum(GARIS) + len(GARIS) - 1)
        x = s * 0.20
        for g in GARIS:
            d.rectangle((x, s * 0.73, x + g * satuan - 1, s * 0.86), fill='white')
            x += (g + 1) * satuan
    return im.resize((n, n), Image.LANCZOS)


if __name__ == '__main__':
    for app, warna in WARNA.items():
        semua = [gambar(warna, n) for n in UKURAN]
        tujuan = APPS / app / 'windows' / 'runner' / 'resources' / 'app_icon.ico'
        semua[-1].save(tujuan, sizes=[(n, n) for n in UKURAN], append_images=semua[:-1])
        print(tujuan)
