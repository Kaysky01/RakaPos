import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:menu_kasir/penjualan/models.dart';
import 'package:menu_kasir/penjualan/penjualan_dialogs.dart';

ItemJual _item({int batch = 1, String? dipilih}) => ItemJual.fromJson({
      'produk_merk_id': 'pm1',
      'nama': 'Anting',
      'merk': 'GAP',
      'stok': 5 * batch,
      'barcode': 'AA3A8AE00S1',
      'batch': [
        for (var i = 1; i <= batch; i++) {'barcode': 'AA3A8AE00S$i', 'sisa': 5}
      ],
      if (dipilih != null) 'batch_dipilih': dipilih,
    });

void main() {
  late (ItemJual, int)? hasil;
  late bool selesai;

  Future<void> buka(WidgetTester t, ItemJual it, {required bool tanya}) async {
    selesai = false;
    await t.pumpWidget(MaterialApp(
      home: Builder(
        builder: (c) => TextButton(
          onPressed: () async {
            hasil = await pilihJumlahBarang(c, it, blurModal: false, tanyaJumlah: tanya);
            selesai = true;
          },
          child: const Text('buka'),
        ),
      ),
    ));
    await t.tap(find.text('buka'));
    await t.pumpAndSettle();
  }

  testWidgets('satu macam barcode dari Cari Item: jumlah ditanya dulu', (t) async {
    await buka(t, _item(), tanya: true);
    expect(selesai, isFalse);
    expect(find.text('Barcode AA3A8AE00S1 · stok 5'), findsOneWidget);
    await t.enterText(find.byType(TextField), '6');
    await t.tap(find.text('Masukkan'));
    await t.pumpAndSettle();
    expect(find.text('Isi 1 sampai 5'), findsOneWidget);
    await t.enterText(find.byType(TextField), '3');
    await t.tap(find.text('Masukkan'));
    await t.pumpAndSettle();
    expect(hasil!.$2, 3);
  });

  testWidgets('popup jumlah dibatalkan: barang tidak masuk', (t) async {
    await buka(t, _item(), tanya: true);
    await t.tap(find.text('Batal'));
    await t.pumpAndSettle();
    expect((selesai, hasil), (true, null));
  });

  testWidgets('scan barcode: langsung masuk 1 tanpa popup', (t) async {
    await buka(t, _item(), tanya: false);
    expect((selesai, hasil!.$2), (true, 1));
    await buka(t, _item(batch: 2, dipilih: 'AA3A8AE00S2'), tanya: false);
    expect((selesai, hasil!.$2), (true, 1));
    expect(hasil!.$1.barcodeDipilih, ['AA3A8AE00S2']);
  });

  testWidgets('beberapa barcode: pilih barcode lalu jumlah', (t) async {
    await buka(t, _item(batch: 2), tanya: true);
    await t.tap(find.text('stok 5').last);
    await t.pumpAndSettle();
    expect(find.text('Barcode AA3A8AE00S2 · stok 5'), findsOneWidget);
    await t.enterText(find.byType(TextField), '4');
    await t.tap(find.text('Masukkan'));
    await t.pumpAndSettle();
    expect((hasil!.$1.barcodeDipilih.single, hasil!.$2), ('AA3A8AE00S2', 4));
  });
}
