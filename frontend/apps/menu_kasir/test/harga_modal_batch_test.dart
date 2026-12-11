import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:menu_kasir/katalog/dialog_katalog.dart';
import 'package:menu_kasir/katalog/models.dart';
import 'package:menu_kasir/services/api_service.dart';

class _ApiPalsu extends ApiService {
  final kirim = <String>[];

  @override
  Future<dynamic> get(String path, {Map<String, dynamic>? query}) async {
    if (path == '/produk/p1') {
      return {
        'id': 'p1',
        'merk': [
          {
            'id': 'pm1',
            'nama': 'Merk',
            'stok': [
              {
                'id': 's1',
                'sales': 'Marshal',
                'harga_modal': 120000,
                'jumlah': 20,
                'sisa': 20,
                'tanggal_masuk': '2026-12-11',
                'barcode': 'B1'
              },
              {
                'id': 's2',
                'sales': 'Marshal',
                'harga_modal': 90000,
                'jumlah': 20,
                'sisa': 20,
                'tanggal_masuk': '2026-12-11',
                'barcode': 'B2'
              },
            ],
          },
        ],
      };
    }
    return <dynamic>[];
  }

  @override
  Future<dynamic> put(String path, [Object? body]) async {
    kirim.add(path);
    return {};
  }
}

void main() {
  testWidgets('Setting Harga: modal per batch stok hanya ditampilkan, tidak bisa diedit', (tester) async {
    tester.view.physicalSize = const Size(1600, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = _ApiPalsu();
    final row =
        HargaPasaranRow.fromJson({'produk_merk_id': 'pm1', 'produk_id': 'p1', 'merk': 'Merk', 'harga_pasaran': 150000});
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
          body: Builder(
              builder: (c) => TextButton(onPressed: () => dialogHarga(c, api, row), child: const Text('buka')))),
    ));
    await tester.tap(find.text('buka'));
    await tester.pumpAndSettle();
    expect(find.text('Rp 120.000'), findsOneWidget);
    expect(find.text('Rp 90.000'), findsOneWidget);
    expect(find.widgetWithText(TextField, '90.000'), findsNothing);
    await tester.tap(find.text('Simpan'));
    await tester.pumpAndSettle();
    expect(api.kirim, ['/produk-merk/pm1'], reason: 'modal batch tidak ikut dikirim');
  });
}
