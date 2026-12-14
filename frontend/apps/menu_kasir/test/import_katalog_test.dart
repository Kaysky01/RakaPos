import 'dart:io';

import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:menu_kasir/katalog/import_katalog.dart';
import 'package:menu_kasir/katalog/template_import.dart';
import 'package:menu_kasir/util/angka_excel.dart';

void main() {
  test('harga dibaca sesuai yang tampil di Excel', () {
    final b = barisTerbacaImport(File('test/data/import_harga.xlsx').readAsBytesSync());
    expect(b.map((x) => x['harga_modal']), [300000, 62500, 300000, 300000, 300]);
    expect(b.map((x) => x['baris_excel']), [5, 6, 7, 8, 9]);
    expect(b.first['mobil'], 'PTH 2,5 P.UP RH');
    expect(b.first['stok_ideal_minimal'], null);
  });

  test('harga pasaran umum, lainnya, per mobil, dan stok ideal minimal', () {
    final b = barisTerbacaImport(File('test/data/import_harga.xlsx').readAsBytesSync());
    expect(b[2]['harga_pasaran'], 400000);
    expect(b[2]['stok_ideal_minimal'], 4);
    expect(b[2]['harga_lain'], [
      {'nama': 'Bengkel', 'harga': 380000},
      {'nama': 'Grosir Besar', 'harga': 350000},
    ]);
    expect(b[2]['harga_mobil'], [
      {'nama': 'Sigra 10-15', 'harga': 80000},
      {'nama': 'PTH 2,5 P.UP RH', 'harga': 410000},
    ]);
    // Satu angka saja = harga untuk mobil di baris itu.
    expect(b[3]['harga_mobil'], [
      {'nama': 'PTH 2,5 P.UP RH', 'harga': 410000},
    ]);
  });

  test('template lama (Tahun Mobil terpisah, Harga Pasaran) tetap terbaca', () {
    final b = barisTerbacaImport(File('test/data/import_lama.xlsx').readAsBytesSync());
    expect(b.first['tahun_mobil'], '10-15, 12');
    expect(b.first['harga_pasaran'], 80000);
  });

  test('template baru: kolomnya dikenali import, tanpa Tahun Mobil', () {
    final e = buatTemplateImport();
    final s = e[e.getDefaultSheet()!];
    final judul = [for (final c in s.rows[3]) '${c?.value}'];
    expect(judul, isNot(contains('Tahun Mobil')));
    expect(judul,
        containsAll(['Harga Pasaran Umum', 'Harga Pasaran Lainnya', 'Harga Pasaran Per Mobil', 'Stok Ideal Minimal']));
    s.updateCell(CellIndex.indexByString('A5'), 'Lampu');
    s.updateCell(CellIndex.indexByString('F5'), 300000);
    final b = barisTerbacaImport(e.encode()!);
    expect(b.single['nama_produk'], 'Lampu');
    expect(b.single['harga_modal'], 300000);
  });

  test('format ribuan & pasangan nama harga', () {
    expect(formatRibuan('#,##0'), false);
    expect(formatRibuan('0,000'), false);
    expect(formatRibuan('#,##0.00'), false);
    expect(formatRibuan('#,##0.000'), true);
    expect(formatRibuan('#,##0",000"'), true);
    expect(bacaNamaHarga('Bengkel'), null);
    expect(bacaNamaHarga('75000'), null);
  });
}
