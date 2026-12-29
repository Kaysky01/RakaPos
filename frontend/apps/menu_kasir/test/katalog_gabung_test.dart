import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:menu_kasir/katalog/katalog_screen.dart';
import 'package:menu_kasir/providers/auth_provider.dart';
import 'package:menu_kasir/services/api_service.dart';
import 'package:menu_kasir/widgets/app_table.dart';

class _ApiPalsu extends ApiService {
  final kirim = <(String, Object?)>[];
  Completer<void>? tahan;
  bool gagal = false, digabung = false;

  @override
  Future<dynamic> get(String path, {Map<String, dynamic>? query}) async {
    if (path != '/katalog') throw ApiException('tidak ada', 404);
    Map<String, Object?> b(String id, String nama, String mobil, int stok) => {
          'produk_id': id,
          'produk_merk_id': 'pm$id',
          'nama': nama,
          'mobil': mobil,
          'total_stok': stok,
          'jumlah_merk': 1
        };
    return {
      'rows': [
        if (!digabung) b('b', 'Hanger  Ekstra', 'NKR 71', 3),
        b('a', 'HANGER EKSTRA', 'NKR 71', digabung ? 6 : 3),
        b('c', 'Kaca', 'L300', 1),
      ],
      'ringkasan': {'total_item': 3, 'total_barang': 7, 'total_nilai': 0},
    };
  }

  @override
  Future<dynamic> post(String path, [Object? body, Duration? batasWaktu]) async {
    kirim.add((path, body));
    await tahan?.future;
    if (gagal) throw ApiException('sedang dihitung di stok opname OP1', 409);
    digabung = true;
    return null;
  }
}

void main() {
  late _ApiPalsu api;

  Future<void> buka(WidgetTester t) async {
    t.view.physicalSize = const Size(2200, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    api = _ApiPalsu();
    await t.pumpWidget(ProviderScope(
      overrides: [apiServiceProvider.overrideWithValue(api)],
      child: const MaterialApp(home: Scaffold(body: KatalogScreen())),
    ));
    await t.pumpAndSettle();
  }

  Future<void> centang(WidgetTester t, int i) async {
    await t.tap(find.byType(CentangSel).at(i)); // 0 = judul kolom
    await t.pumpAndSettle();
  }

  testWidgets('gabung barang dobel ke nama yang rapi; tombol mati selama proses', (t) async {
    await buka(t);
    await centang(t, 1);
    expect(find.textContaining('Gabungkan'), findsNothing); // satu barang tidak bisa digabung
    await centang(t, 2);
    await t.tap(find.text('Gabungkan (2)'));
    await t.pumpAndSettle();
    expect(find.text('Stok setelah digabung: 6 (3 + 3)'), findsOneWidget);
    expect(find.textContaining('barang ini berbeda'), findsNothing);
    api.tahan = Completer();
    await t.tap(find.text('Ya, Gabungkan'));
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Menggabungkan 2 barang...'), findsOneWidget);
    await t.tap(find.text('Gabungkan (2)'), warnIfMissed: false);
    await t.tap(find.text('Hapus (2)'), warnIfMissed: false);
    api.tahan!.complete();
    await t.pumpAndSettle();
    expect(api.kirim, hasLength(1));
    expect(api.kirim.single.$1, '/produk/a/gabung');
    expect(api.kirim.single.$2, {
      'produk': ['b']
    });
    expect(find.text('Hanger  Ekstra'), findsNothing);
    expect(find.textContaining('dicentang'), findsNothing);
  });

  testWidgets('barang beda diberi peringatan; tujuan bisa diganti; gagal = centang tetap', (t) async {
    await buka(t);
    await centang(t, 1);
    await centang(t, 3);
    await t.tap(find.text('Gabungkan (2)'));
    await t.pumpAndSettle();
    expect(find.textContaining('Nama dan Mobil barang ini berbeda'), findsOneWidget);
    await t.tap(find.text('Batal'));
    await t.pumpAndSettle();
    expect(api.kirim, isEmpty);

    api.gagal = true;
    await t.tap(find.text('Gabungkan (2)'));
    await t.pumpAndSettle();
    await t.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Hanger  Ekstra')));
    await t.pumpAndSettle();
    await t.tap(find.text('Ya, Gabungkan'));
    await t.pumpAndSettle();
    expect(api.kirim.single.$1, '/produk/b/gabung');
    expect(find.textContaining('stok opname OP1'), findsOneWidget);
    expect(find.text('2 barang dicentang'), findsOneWidget);
  });

  testWidgets('tampilan Perjelas tidak punya tombol gabung', (t) async {
    await buka(t);
    await t.tap(find.text('Perjelas'));
    await t.pumpAndSettle();
    await centang(t, 1);
    await centang(t, 2);
    expect(find.text('2 barang dicentang'), findsOneWidget);
    expect(find.textContaining('Gabungkan'), findsNothing);
  });
}
