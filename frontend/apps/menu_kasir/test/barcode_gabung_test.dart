import 'package:flutter_test/flutter_test.dart';
import 'package:menu_kasir/penjualan/keranjang_provider.dart';
import 'package:menu_kasir/penjualan/models.dart';

void main() {
  test('barcode batch identik digabung: barcode utama + 4 kode belakang, dipisah koma', () {
    final it = ItemJual.fromJson({
      'produk_merk_id': 'pm1',
      'nama': 'Gas mobil',
      'barcode': 'GM7A7A3M5J4',
      'batch': [
        {'barcode': 'GM7A7A3M5J4', 'sisa': 19},
        {'barcode': 'GM7A7A3M5Q2', 'sisa': 20},
        {'barcode': 'GM7A7A3M5H7', 'sisa': 20},
        {'barcode': 'XX123', 'sisa': 1},
      ],
    });
    expect(it.barcodeGabung, 'GM7A7A3 M5J4, M5Q2, M5H7, XX123');
  });

  test('satu barcode saja tetap apa adanya', () {
    final it = ItemJual.fromJson({'produk_merk_id': 'pm1', 'barcode': 'GM7A7A3M5J4'});
    expect(it.barcodeGabung, 'GM7A7A3 M5J4');
  });

  test('barcode dipilih lewat popup lalu barcode identik lain ditambah: satu baris, 4 kode belakang + koma', () {
    final dasar = ItemJual.fromJson({
      'produk_merk_id': 'pm1',
      'barcode': 'GM7A7A3M5J4',
      'stok': 59,
      'batch': [
        {'barcode': 'GM7A7A3M5J4', 'sisa': 19, 'modal_angka': 100000, 'tanggal': '2026-12-11'},
        {'barcode': 'GM7A7A3M5Q2', 'sisa': 20, 'modal_angka': 50000, 'tanggal': '2026-12-10'},
        {'barcode': 'GM7A7A3M5H7', 'sisa': 20},
      ],
    });
    final satu = dasar.denganBarcode(['GM7A7A3M5Q2']);
    expect(satu.stok, 20);
    expect(satu.barcodeGabung, 'GM7A7A3 M5Q2');
    final dua = satu.gabung(dasar.denganBarcode(['GM7A7A3M5J4']));
    expect(dua.barcodeDipilih, ['GM7A7A3M5Q2', 'GM7A7A3M5J4']);
    expect(dua.stok, 39);
    expect(dua.barcodeGabung, 'GM7A7A3 M5Q2, M5J4');
    expect(satu.modalPerBarcode, isEmpty);
    expect(dua.modalPerBarcode, [('M5Q2', 50000, '2026-12-10'), ('M5J4', 100000, '2026-12-11')]);
  });

  test('popup jumlah per barcode: Pcs tiap barcode dicatat di satu baris keranjang', () {
    final dasar = ItemJual.fromJson({
      'produk_merk_id': 'pm1',
      'barcode': 'GM7A7A3M5J4',
      'batch': [
        {'barcode': 'GM7A7A3M5J4', 'sisa': 19},
        {'barcode': 'GM7A7A3M5Q2', 'sisa': 20},
      ],
    });
    final n = KeranjangNotifier();
    expect(n.tambahItem(dasar.denganBarcode(['GM7A7A3M5J4']), jumlah: 2), isNull);
    expect(n.tambahItem(dasar.denganBarcode(['GM7A7A3M5Q2']), jumlah: 3), isNull);
    final b = n.state.sekarang.baris.single;
    expect(b.qty, 5);
    expect(b.qtyBarcode, {'GM7A7A3M5J4': 2, 'GM7A7A3M5Q2': 3});
    // Melebihi sisa barcode itu ditolak.
    expect(n.tambahItem(dasar.denganBarcode(['GM7A7A3M5J4']), jumlah: 18), isNotNull);
    // Pcs diketik: selisih ke / dari barcode terakhir.
    expect(BarisKeranjang.sesuaikanQty(b.qtyBarcode, 7), {'GM7A7A3M5J4': 2, 'GM7A7A3M5Q2': 5});
    expect(BarisKeranjang.sesuaikanQty(b.qtyBarcode, 1), {'GM7A7A3M5J4': 1});
  });
}
