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
        {'barcode': 'GM7A7A3M5J4', 'sisa': 19, 'modal_kode': 'AM', 'tanggal': '2026-12-11'},
        {'barcode': 'GM7A7A3M5Q2', 'sisa': 20, 'modal_kode': 'ELJ', 'tanggal': '2026-12-10'},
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
    expect(dua.modalPerBarcode, [('M5Q2', 'ELJ', '2026-12-10'), ('M5J4', 'AM', '2026-12-11')]);
  });

  test('popup modal = modal asli barcode yang dijual, bukan modal acuan (tertinggi) merk', () {
    final json = {
      'produk_merk_id': 'pm1',
      'barcode': 'FBM000900C6',
      'modal_kode': 'ACUAN33500',
      'modal_tanggal': '2026-12-30',
      'batch': [
        {'barcode': 'FBM000900C6', 'sisa': 1, 'modal_kode': 'ASLI27500', 'tanggal': '2026-12-28'},
        {'barcode': 'FBM000900N3', 'sisa': 3, 'modal_kode': 'ASLI33500', 'tanggal': '2026-12-30'},
      ],
    };
    final scan = ItemJual.fromJson({...json, 'batch_dipilih': 'FBM000900C6'});
    expect(scan.modalAsli, ('ASLI27500', '2026-12-28'));
    expect(scan.modalKode, 'ACUAN33500', reason: 'kotak di keranjang tetap modal acuan');
    final dasar = ItemJual.fromJson(json);
    expect(dasar.denganBarcode(['FBM000900N3']).modalAsli, ('ASLI33500', '2026-12-30'));
    // FIFO dengan beberapa batch: semua barcode ditampilkan.
    expect(dasar.modalPerBarcode, [('00C6', 'ASLI27500', '2026-12-28'), ('00N3', 'ASLI33500', '2026-12-30')]);
    // Satu macam barcode tanpa dipilih: modal batch itu (modal acuan bisa beda karena manual / kenaikan massal).
    final satu = ItemJual.fromJson({
      ...json,
      'batch': [(json['batch'] as List).first]
    });
    expect(satu.modalPerBarcode, isEmpty);
    expect(satu.modalAsli, ('ASLI27500', '2026-12-28'));
    // Stok habis / server lama: modal acuan.
    expect(ItemJual.fromJson({...json, 'batch': const []}).modalAsli, ('ACUAN33500', '2026-12-30'));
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
