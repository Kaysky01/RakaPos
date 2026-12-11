import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:menu_kasir/antar_toko/orderan_proses.dart';

void main() {
  test('CSV dengan judul: kolom dikenali, jumlah kosong = 1', () {
    final b = bacaFileOrderan('o.csv', utf8.encode('﻿Nama;Barcode;Jumlah\nKampas;KO123;3\nBusi;BO9;\n\n'));
    expect(b.map((x) => '${x.kode}:${x.qty}'), ['KO123:3', 'BO9:1']);
  });

  test('CSV tanpa judul: kolom 1 kode, kolom 2 jumlah', () {
    final b = bacaFileOrderan('o.csv', utf8.encode('A1,2\n"B2",10\n'));
    expect(b.map((x) => '${x.kode}:${x.qty}'), ['A1:2', 'B2:10']);
  });

  test('teksLaba', () {
    expect(teksLaba(0, 10), '10%');
    expect(teksLaba(1500, 0), '1.500');
    expect(teksLaba(0, 0), '');
  });
}
