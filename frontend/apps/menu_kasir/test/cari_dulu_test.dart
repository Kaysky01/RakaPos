import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:menu_kasir/hutang/hutang_customer_screen.dart';
import 'package:menu_kasir/pembukuan/dialog_retur_customer.dart';
import 'package:menu_kasir/providers/auth_provider.dart';
import 'package:menu_kasir/services/api_service.dart';

class _ApiPalsu extends ApiService {
  final dicari = <String>[];

  @override
  Future<dynamic> get(String path, {Map<String, dynamic>? query}) async {
    if (path != '/retur-customer' && path != '/hutang-customer') throw ApiException('tidak ada', 404);
    dicari.add('${query?['q']}');
    if (path == '/retur-customer') {
      return [
        {
          'penjualan_item_id': 'i1', 'nama': 'GAS', 'mobil': 'PANTHER', 'merk': 'YG', 'harga_satuan': 140000, //
          'bisa_retur': 1, 'qty': 1, 'barcode': 'AS7P9Y3', 'customer': 'Reguler', 'waktu': '2026-12-12T02:48:00+07:00',
        }
      ];
    }
    return {
      'jumlah_hutang': 90000,
      'nota': [
        {
          'id': 'n1', 'no_nota': 'N-1', 'customer': 'Budi', 'total_hutang': 90000, 'sisa_hutang': 90000, //
          'waktu': '2026-12-12T02:48:00+07:00', 'jumlah_barang': 1,
        }
      ],
    };
  }
}

void main() {
  late _ApiPalsu api;

  Future<void> tampil(WidgetTester t, Widget Function(BuildContext c) isi) async {
    t.view.physicalSize = const Size(1600, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    api = _ApiPalsu();
    await t.pumpWidget(ProviderScope(
      overrides: [apiServiceProvider.overrideWithValue(api)],
      child: MaterialApp(
        // Huruf tes kira-kira dua kali lebih lebar dari huruf asli.
        builder: (c, anak) =>
            MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: const TextScaler.linear(0.5)), child: anak!),
        home: Scaffold(body: Builder(builder: isi)),
      ),
    ));
    await t.pumpAndSettle();
  }

  Future<void> buka(WidgetTester t, void Function(BuildContext c) f) async {
    await tampil(t, (c) => TextButton(onPressed: () => f(c), child: const Text('buka')));
    await t.tap(find.text('buka'));
    await t.pumpAndSettle();
  }

  Future<void> cari(WidgetTester t, String q) async {
    await t.enterText(find.byType(TextField).first, q);
    await t.pumpAndSettle(const Duration(milliseconds: 400));
  }

  testWidgets('Retur Barang: barang baru muncul setelah dicari, yang sudah diceklis tetap terlihat', (t) async {
    await buka(t, (c) => dialogMintaRetur(c, api, terminal: '1'));
    expect(find.text('GAS'), findsNothing);
    expect(find.textContaining('Cari dulu barang'), findsOneWidget);
    await cari(t, 'p');
    expect(find.text('GAS'), findsNothing);
    expect(api.dicari, isEmpty);

    await cari(t, 'panther');
    expect(find.text('GAS'), findsOneWidget);
    await cari(t, '');
    expect(find.text('GAS'), findsNothing);

    await cari(t, 'panther');
    await t.tap(find.byType(Checkbox));
    await cari(t, '');
    expect(find.text('GAS'), findsOneWidget);
    expect(api.dicari, ['panther', 'panther']);
  });

  testWidgets('Bayar Bon: nota & jumlah hutang baru muncul setelah dicari', (t) async {
    await buka(t, dialogBayarBon);
    expect(find.text('Budi'), findsNothing);
    expect(find.textContaining('Jumlah Hutang'), findsNothing);
    expect(find.textContaining('Cari dulu customer'), findsOneWidget);
    expect(api.dicari, isEmpty);
    await cari(t, 'budi');
    expect(find.text('Budi'), findsOneWidget);
    await cari(t, '');
    expect(find.text('Budi'), findsNothing);
  });

  testWidgets('menu Admin Hutang Customer tetap langsung tampil', (t) async {
    await tampil(t, (_) => const HutangCustomerScreen());
    expect(find.text('Budi'), findsOneWidget);
  });
}
