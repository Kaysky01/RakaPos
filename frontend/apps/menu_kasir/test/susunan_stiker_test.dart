import 'package:flutter_test/flutter_test.dart';
import 'package:menu_kasir/util/cetak.dart';

void main() {
  test('data lama tanpa susunan memakai urutan bawaan', () {
    final k = KalibrasiLabel.fromJson({'lebar': 50, 'tinggi': 30});
    expect(k.susunan, ['nama', 'kode', 'barcode', 'mobil']);
  });

  test('susunan disimpan & dibaca ulang; bagian asing dan dobel dibuang', () {
    final k = KalibrasiLabel.bawaan.salin({
      'susunan': ['mobil', 'barcode', 'mobil', 'xxx', 'nama'],
    });
    expect(k.susunan, ['mobil', 'barcode', 'nama']);
    expect(KalibrasiLabel.fromJson(k.toJson()).susunan, ['mobil', 'barcode', 'nama']);
  });

  test('garis barcode wajib ada', () {
    expect(bacaSusunanStiker(['nama', 'kode', 'mobil']), ['nama', 'kode', 'barcode', 'mobil']);
    expect(bacaSusunanStiker(<String>[]), ['barcode']);
  });

  test('pdf stiker tetap terbentuk untuk berbagai susunan', () async {
    for (final s in [
      ['barcode'],
      ['mobil', 'barcode', 'kode', 'nama'],
      ['nama', 'barcode'],
    ]) {
      for (final tinggi in [0.0, 8.0]) {
        final k = KalibrasiLabel.bawaan.salin({'susunan': s, 'tinggi_barcode': tinggi, 'kolom': 2});
        final pdf = await pdfLabel(const [labelContoh], k);
        expect(pdf.length, greaterThan(500), reason: '$s / $tinggi');
      }
    }
  });
}
