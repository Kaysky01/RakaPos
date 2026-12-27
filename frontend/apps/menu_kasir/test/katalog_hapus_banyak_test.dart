import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:menu_kasir/katalog/katalog_screen.dart';
import 'package:menu_kasir/providers/auth_provider.dart';
import 'package:menu_kasir/services/api_service.dart';
import 'package:menu_kasir/widgets/app_table.dart';

class _ApiPalsu extends ApiService {
  final ada = [for (var i = 0; i < 30; i++) i];
  final dihapus = <String>[];

  @override
  Future<dynamic> get(String path, {Map<String, dynamic>? query}) async {
    if (path != '/katalog') throw ApiException('tidak ada', 404);
    final perjelas = query?['tampilan'] == 'perjelas';
    final q = '${query?['q'] ?? ''}';
    return {
      'rows': [
        for (final i in ada)
          if ('Barang $i'.contains(q))
            {
              'produk_id': 'p$i',
              'nama': 'Barang $i',
              'mobil': 'PS',
              'total_stok': 2,
              if (perjelas) 'produk_merk_id': i == 1 ? null : 'pm$i',
              if (perjelas) 'merk': 'GAP',
              if (perjelas && i == 0) ...{'kelompok_id': 'k', 'kelompok': 'A'},
            }
      ],
      'ringkasan': {'total_item': ada.length, 'total_barang': 0, 'total_nilai': 0},
    };
  }

  @override
  Future<dynamic> delete(String path, [Object? body]) async {
    if (path == '/produk/p2') throw ApiException('masih dipakai', 409);
    dihapus.add(path);
    ada.removeWhere((i) => path == '/produk/p$i');
    return null;
  }
}

void main() {
  late _ApiPalsu api;

  Future<void> buka(WidgetTester t) async {
    t.view.physicalSize = const Size(2200, 900);
    t.view.devicePixelRatio = 1; // lebar: huruf tes lebih lebar dari huruf asli
    addTearDown(t.view.reset);
    api = _ApiPalsu();
    await t.pumpWidget(ProviderScope(
      overrides: [apiServiceProvider.overrideWithValue(api)],
      child: const MaterialApp(home: Scaffold(body: KatalogScreen())),
    ));
    await t.pumpAndSettle();
  }

  // Indeks 0 = centang di judul kolom.
  Finder centang(int i) => find.byType(CentangSel).at(i);

  testWidgets('centang beberapa barang lalu hapus sekaligus; yang gagal tetap tercentang', (t) async {
    await buka(t);
    expect(find.textContaining('barang dicentang'), findsNothing);
    await t.tap(centang(1));
    await t.tap(centang(2));
    await t.tap(centang(3));
    await t.pumpAndSettle();
    expect(find.text('3 barang dicentang'), findsOneWidget);
    await t.tap(find.text('Hapus (3)'));
    await t.pumpAndSettle();
    expect(find.text('Hapus 3 produk yang dicentang?'), findsOneWidget);
    expect(find.textContaining('• Barang 0 · PS (stok 2)'), findsOneWidget);
    expect(api.dihapus, isEmpty);
    await t.tap(find.text('Ya, Hapus'));
    await t.pumpAndSettle();
    expect(api.dihapus, ['/produk/p0', '/produk/p1']);
    expect(find.textContaining('2 barang dihapus, 1 belum terhapus. Barang 2: masih dipakai'), findsOneWidget);
    expect(find.text('1 barang dicentang'), findsOneWidget);
    expect(find.text('Barang 0'), findsNothing);
  });

  testWidgets('centang judul = satu halaman saja; pencarian melepas yang tidak tampil; batal tidak menghapus',
      (t) async {
    await buka(t);
    await t.tap(centang(0));
    await t.pumpAndSettle();
    expect(find.text('25 barang dicentang'), findsOneWidget);
    await t.tap(find.text('Hapus (25)'));
    await t.pumpAndSettle();
    expect(find.textContaining('…dan 17 lainnya'), findsOneWidget);
    await t.tap(find.text('Batal'));
    await t.pumpAndSettle();
    expect(api.dihapus, isEmpty);

    await t.enterText(find.byType(TextField), 'Barang 7');
    await t.pumpAndSettle(const Duration(seconds: 1));
    expect(find.text('1 barang dicentang'), findsOneWidget);
    await t.tap(find.text('Batal pilih'));
    await t.pumpAndSettle();
    expect(find.textContaining('barang dicentang'), findsNothing);
  });

  testWidgets('Perjelas: yang dihapus merk-nya; baris kelompok / tanpa merk tidak bisa dicentang', (t) async {
    await buka(t);
    await t.tap(find.text('Perjelas'));
    await t.pumpAndSettle();
    await t.tap(centang(1)); // Barang 2 (Barang 0 kelompok, Barang 1 tanpa merk)
    await t.pumpAndSettle();
    await t.tap(find.text('Hapus (1)'));
    await t.pumpAndSettle();
    await t.tap(find.text('Ya, Hapus'));
    await t.pumpAndSettle();
    expect(api.dihapus, ['/produk-merk/pm2']);
  });
}
