import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:menu_kasir/widgets/app_table.dart';

AppTable<int> _tabel(int n, {bool shrinkWrap = true}) => AppTable<int>(
      shrinkWrap: shrinkWrap,
      kolom: const [Kolom('No')],
      rows: List.generate(n, (i) => i),
      sel: (x, _) => [Sel('baris $x')],
    );

/// Bentuk popup import / Lokasi Barang: tabel di antara judul dan tombol.
Widget _popup(Widget tabel) => MaterialApp(
      home: Scaffold(
        body: AlertDialog(
          title: const Text('Lokasi Barang'),
          content: SizedBox(
            width: 600,
            child: Column(mainAxisSize: MainAxisSize.min, children: [Flexible(child: tabel)]),
          ),
          actions: [TextButton(onPressed: () {}, child: const Text('Selesai'))],
        ),
      ),
    );

void main() {
  for (final ringkas in [true, false]) {
    testWidgets('tabel panjang di popup bisa digulir sampai baris terakhir (shrinkWrap $ringkas)', (t) async {
      await t.pumpWidget(_popup(_tabel(80, shrinkWrap: ringkas)));
      expect(t.takeException(), isNull);
      final batas = t.getTopLeft(find.text('Selesai')).dy;
      await t.drag(find.text('baris 2'), const Offset(0, -10000));
      await t.pumpAndSettle();
      expect(t.getBottomLeft(find.text('baris 79')).dy, lessThan(batas));
      expect(find.text('NO').hitTestable(), findsOneWidget); // judul kolom tetap di atas
    });
  }

  testWidgets('tabel pendek setinggi isinya', (t) async {
    await t.pumpWidget(_popup(_tabel(2)));
    expect(t.takeException(), isNull);
    expect(t.getSize(find.byType(AppTable<int>)).height, lessThan(200));
  });

  testWidgets('di dalam halaman yang sudah bergulir tetap tampil penuh', (t) async {
    await t.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: _tabel(60)))));
    expect(t.takeException(), isNull);
    await t.drag(find.text('baris 2'), const Offset(0, -10000));
    await t.pumpAndSettle();
    expect(find.text('baris 59').hitTestable(), findsOneWidget);
  });
}
