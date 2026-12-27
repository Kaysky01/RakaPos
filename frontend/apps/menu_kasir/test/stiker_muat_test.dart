import 'package:flutter_test/flutter_test.dart';
import 'package:menu_kasir/util/cetak.dart';
import 'package:pdf/pdf.dart';

void main() {
  const mm = PdfPageFormat.mm;
  final dok = PdfDocument();
  final biasa = PdfFont.helvetica(dok);
  final tebal = PdfFont.helveticaBold(dok);

  double tinggiTotal(List<BagianStiker> bagian, Map<String, double> u, double lebar) {
    var t = (bagian.length - 1) * 1.0;
    for (final b in bagian) {
      t += b.huruf == null
          ? b.tinggi
          : tinggiTeks(b.isi, b.huruf!, u[b.kunci]!, lebar, baris: b.baris, spasi: b.spasi * u[b.kunci]! / b.ukuran)!;
    }
    return t;
  }

  test('teks dipecah per kata dan ditolak kalau butuh baris lebih banyak', () {
    final satuBaris = tinggiTeks('Kampas Rem Depan', tebal, 9, 200)!;
    expect(tinggiTeks('Kampas Rem Depan', tebal, 9, 60, baris: 2), closeTo(satuBaris * 2, 0.001));
    expect(tinggiTeks('Kampas Rem Depan', tebal, 9, 60), isNull);
    // Satu kata lebih lebar dari stiker = terpotong, jadi dianggap tidak muat.
    expect(tinggiTeks('KAMPASREMDEPANBELAKANG', tebal, 9, 40, baris: 2), isNull);
  });

  test('stiker 33x25: nama diperbesar tetap menyisakan tempat untuk nama mobil', () {
    // Ruang isi stiker 33 x 25 mm dengan tepi 1,5 mm.
    const lebar = 30 * mm, tinggi = 22 * mm;
    final bagian = [
      BagianStiker.teks('nama', 'Kampas Rem Depan', tebal, 12, baris: 2),
      BagianStiker.teks('kode', 'KY4H4J8 8J57', tebal, 6.5, spasi: 0.5),
      BagianStiker.barcode(6.6 * mm),
      BagianStiker.teks('mobil', 'SGR 10, AVZ', biasa, 6, baris: 2),
    ];
    final u = ukuranMuat(bagian, lebar: lebar, tinggi: tinggi);
    expect(u.keys, containsAll(['nama', 'kode', 'mobil']));
    expect(u['nama']!, lessThan(12));
    expect(tinggiTotal(bagian, u, lebar), lessThanOrEqualTo(tinggi + 0.001));
  });

  test('tulisan yang sudah muat tidak diubah ukurannya', () {
    final bagian = [
      BagianStiker.teks('nama', 'Kampas Rem Depan', tebal, 8, baris: 2),
      BagianStiker.teks('kode', 'KY4H4J8 8J57', tebal, 6.5, spasi: 0.5),
      BagianStiker.barcode(8 * mm),
      BagianStiker.teks('mobil', 'SGR 10, AVZ', biasa, 6, baris: 2),
    ];
    expect(ukuranMuat(bagian, lebar: 57 * mm, tinggi: 27 * mm), {'nama': 8, 'kode': 6.5, 'mobil': 6});
  });

  test('nama mobil panjang di stiker kecil dikecilkan, tidak dibuang', () {
    const lebar = 30 * mm, tinggi = 22 * mm;
    final bagian = [
      BagianStiker.teks('nama', 'Kampas Rem Depan Kiri Kanan', tebal, 10, baris: 2),
      BagianStiker.teks('kode', 'KY4H4J8 8J57', tebal, 6.5, spasi: 0.5),
      BagianStiker.barcode(6.6 * mm),
      BagianStiker.teks('mobil', 'AVANZA 2004-2011, XENIA, RUSH, TERIOS, GRAN MAX', biasa, 6, baris: 2),
    ];
    final u = ukuranMuat(bagian, lebar: lebar, tinggi: tinggi);
    expect(u['mobil']!, greaterThanOrEqualTo(ukuranHurufMin));
    expect(tinggiTotal(bagian, u, lebar), lessThanOrEqualTo(tinggi + 0.001));
  });

  test('pdf stiker 33x25 dengan nama besar tetap terbentuk', () async {
    final k = KalibrasiLabel.bawaan.salin({'lebar': 33, 'tinggi': 25, 'ukuran_nama': 12});
    final pdf = await pdfLabel(const [labelContoh], k);
    expect(pdf.length, greaterThan(500));
  });
}
