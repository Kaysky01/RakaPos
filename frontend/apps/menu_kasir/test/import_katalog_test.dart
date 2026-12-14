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

  test('template baru: urutan kolom dari pemilik, dikenali import, Tahun & Type berformat Teks', () {
    final bytes = isiTemplateImport();
    final e = Excel.decodeBytes(bytes);
    final s = e[e.getDefaultSheet()!];
    expect([
      for (final c in s.rows[3]) '${c?.value}'
    ], [
      'Nama', 'Kata Kunci', 'Mobil', 'Tahun', 'Type', 'Merk', 'Jumlah Stok', 'Stok Ideal', 'Stok Ideal Minimal', //
      'Sales', 'Modal', 'Harga Pasaran Umum', 'Harga Pasaran Lainnya', 'Harga Pasaran Per Mobil', 'Kode Barcode', //
      'SKU', 'No Rak', 'Note',
    ]);
    expect(barisTerbacaImport(bytes), isEmpty);
    File('build/template_uji.xlsx')
      ..createSync(recursive: true)
      ..writeAsBytesSync(bytes);

    final isi = ['Kampas Rem', 'Brake Pad, (Sepatu Rem)', 'Panther New, Avanza', '0, 2015', '2.5, 0'];
    for (var c = 0; c < isi.length; c++) {
      s.updateCell(CellIndex.indexByColumnRow(columnIndex: c, rowIndex: 4), isi[c]);
    }
    s.updateCell(CellIndex.indexByString('K5'), 300000);
    final b = barisTerbacaImport(e.encode()!).single;
    expect(b['nama_produk'], 'Kampas Rem');
    expect(b['kata_kunci'], 'Brake Pad, (Sepatu Rem)');
    expect(b['tahun_mobil'], '0, 2015');
    expect(b['tipe_mobil'], '2.5, 0');
    expect(b['harga_modal'], 300000);
  });

  test('nama kosong mengikuti nama barang di atasnya', () {
    final e = buatTemplateImport();
    final s = e[e.getDefaultSheet()!];
    void isi(int baris, String nama, String kunci, String mobil, [int? modal]) {
      s.updateCell(CellIndex.indexByString('A$baris'), nama);
      s.updateCell(CellIndex.indexByString('B$baris'), kunci);
      s.updateCell(CellIndex.indexByString('C$baris'), mobil);
      if (modal != null) s.updateCell(CellIndex.indexByString('K$baris'), modal);
    }

    isi(5, 'Lampu F', 'Headlamp', 'PTH 2,5 P.UP RH');
    isi(6, '', '', 'PTH UP P.UP LH');
    isi(8, '', '', 'PS135 RH'); // baris 7 kosong
    isi(9, 'Kampas Rem', '', 'Avanza');
    isi(10, '', '', 'Sigra');
    isi(11, '', '', '', 900000); // jumlah total: bukan barang, dibiarkan tanpa nama supaya ditolak
    final b = barisTerbacaImport(e.encode()!);
    expect(b.map((x) => x['nama_produk']), ['Lampu F', 'Lampu F', 'Lampu F', 'Kampas Rem', 'Kampas Rem', '']);
    expect(b.map((x) => x['kata_kunci']), ['Headlamp', '', '', '', '', '']);
    expect(b.map((x) => x['baris_excel']), [5, 6, 8, 9, 10, 11]);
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
