import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:menu_kasir/katalog/import_katalog.dart';
import 'package:menu_kasir/penjualan/models.dart';
import 'package:menu_kasir/penjualan/penjualan_dialogs.dart';
import 'package:menu_kasir/services/api_service.dart';

final _json = {
  'produk_merk_id': 'pm1',
  'nama': 'Handle Luar RH',
  'merk': 'DNY',
  'mobil': 'LOHAN',
  'stok': 3,
  'barcode': 'HL7LE09007R',
  'barcode_nota': 'HL7LE09',
  'harga_pasaran': 75000,
  'harga_pasaran_kode': 'GEM',
  'modal_kode': 'DWITXL',
  'modal_angka': 49000,
  'modal_tanggal': '2026-12-27',
  'rak': 'D3.2',
  'harga_mobil': [
    {'mobil': 'Lohan', 'harga': 80000, 'kode': 'HMN'}
  ],
  'harga_lain': [
    {'nama': 'Bengkel', 'harga': 70000, 'kode': 'GMN'}
  ],
};

class _ApiPalsu extends ApiService {
  int kiriman = 0;
  final jawaban = Completer<void>();

  @override
  Future<dynamic> get(String path, {Map<String, dynamic>? query}) async => [_json];

  @override
  Future<dynamic> post(String path, [Object? body, Duration? batasWaktu]) async {
    kiriman++;
    await jawaban.future;
    throw ApiException('Baris 5: contoh gagal');
  }
}

void main() {
  test('harga pasaran berbentuk kode; angka hanya kalau kode belum diatur', () {
    final it = ItemJual.fromJson(_json);
    expect(it.teksPasaran(it.hargaPasaran), 'GEM');
    expect(it.teksPasaran(it.hargaMobil.single.$2), 'HMN');
    expect(it.denganBarcode(const []).teksPasaran(it.hargaTambahan.single.$2), 'GMN');
    expect(it.teksPasaran(0), '-');
    expect(ItemJual.fromJson({'produk_merk_id': 'a', 'harga_pasaran': 5000}).teksPasaran(5000), 'Rp 5.000');
  });

  testWidgets('Cari Item: kolom No Rak di samping Pasaran, harga berbentuk kode', (t) async {
    t.view.physicalSize = const Size(1280, 720);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(ProviderScope(
      child: MaterialApp(
        home: Builder(
          builder: (c) => TextButton(
              onPressed: () => cariItemDialog(c, _ApiPalsu(), blurModal: false), child: const Text('buka')),
        ),
      ),
    ));
    await t.tap(find.text('buka'));
    await t.pumpAndSettle();
    expect(find.text('GEM'), findsOneWidget);
    expect(find.text('D3.2'), findsOneWidget);
    expect(find.textContaining('75.000'), findsNothing);
    expect(t.getTopLeft(find.text('No Rak')).dx, greaterThanOrEqualTo(t.getTopRight(find.text('Pasaran')).dx));
    expect(t.takeException(), isNull);
  });

  testWidgets('Import: ada konfirmasi yakin, tombol mati sampai selesai, hanya terkirim sekali', (t) async {
    t.view.physicalSize = const Size(1280, 720);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final api = _ApiPalsu();
    await t.pumpWidget(MaterialApp(home: Scaffold(body: dialogImportUji(api))));
    FilledButton tombol() => t.widget(find.byWidgetPredicate((w) => w is FilledButton).first);

    await t.tap(find.text('Input stok & Print Barcode'));
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    expect(find.text('Apakah yakin ingin import?'), findsOneWidget);
    expect(api.kiriman, 0);
    await t.tap(find.widgetWithText(TextButton, 'Batal'));
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    expect(tombol().onPressed, isNotNull, reason: 'batal: tombol hidup lagi');

    await t.tap(find.text('Input stok & Print Barcode'));
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    await t.tap(find.text('Ya, input stok & Print Barcode'));
    await t.pump(const Duration(seconds: 1));
    expect(find.text('Sedang import, mohon tunggu...'), findsOneWidget);
    expect(tombol().onPressed, isNull);
    await t.tap(find.text('Sedang import, mohon tunggu...'), warnIfMissed: false);
    await t.pump();
    expect(api.kiriman, 1);

    api.jawaban.complete();
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    expect(find.text('Baris 5: contoh gagal'), findsOneWidget);
    expect(tombol().onPressed, isNotNull);
  });
}
