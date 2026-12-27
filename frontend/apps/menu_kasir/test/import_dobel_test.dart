import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:menu_kasir/katalog/import_katalog.dart';

void main() {
  final dobel = [
    for (var i = 0; i < 80; i++)
      {'baris': i + 5, 'nama': 'Lampu $i', 'mobil': '', 'merk': 'DNY', 'jumlah': 2, 'kapan': '15/12/2026 13.09'}
  ];

  for (final jumlah in [2, 80]) {
    for (final (tombol, hasil) in [
      ('Lewati yang sudah masuk', 'lewati'),
      ('Barang datang lagi, tambah semua', 'tambah'),
      ('Batal', null),
    ]) {
      testWidgets('$jumlah barang sudah masuk: $tombol', (t) async {
        t.view.physicalSize = const Size(1280, 720);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        String? pilih = 'belum';
        await t.pumpWidget(MaterialApp(
          home: Builder(
            builder: (c) => TextButton(
              onPressed: () async => pilih = await showDialog<String>(
                  context: c,
                  builder: (_) => DialogSudahMasuk(dobel: dobel.take(jumlah).toList(), berStok: jumlah + 3)),
              child: const Text('buka'),
            ),
          ),
        ));
        await t.tap(find.text('buka'));
        await t.pumpAndSettle();
        expect(find.text('$jumlah barang sudah pernah masuk'), findsOneWidget);
        expect(find.textContaining('3 barang lainnya tetap dimasukkan'), findsOneWidget);
        expect(find.text('Lampu 0'), findsOneWidget);
        await t.tap(find.text(tombol));
        await t.pumpAndSettle();
        expect(pilih, hasil);
      });
    }
  }
}
