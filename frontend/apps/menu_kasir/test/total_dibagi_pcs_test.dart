import 'package:flutter_test/flutter_test.dart';
import 'package:menu_kasir/penjualan/keranjang_provider.dart';
import 'package:menu_kasir/penjualan/models.dart';

void main() {
  test('total diketik tidak habis dibagi pcs: harga dibulatkan, total tetap persis', () {
    final it = ItemJual.fromJson({'produk_merk_id': 'pm1', 'barcode': 'AB12345', 'stok': 10});
    final n = KeranjangNotifier();
    expect(n.tambahItem(it, jumlah: 3), isNull);
    final uid = n.state.sekarang.baris.single.uid;

    n.ubahTotal(uid, 100000);
    var b = n.state.sekarang.baris.single;
    expect(b.harga, 33333);
    expect(b.total, 100000); // bukan 99.999
    expect(n.state.sekarang.total, 100000);

    // Harga atau pcs diubah: total kembali pcs × harga.
    n.ubahQty(uid, 2);
    b = n.state.sekarang.baris.single;
    expect(b.total, 66666);

    n.ubahTotal(uid, 50001);
    b = n.state.sekarang.baris.single;
    expect((b.harga, b.total), (25001, 50001));
    n.ubahHarga(uid, 25000);
    expect(n.state.sekarang.baris.single.total, 50000);
  });

  test('totalSesuai: total diketik hanya dipakai kalau selisihnya < 1 rupiah per pcs', () {
    expect(totalSesuai(3, 33333, 100000), 100000);
    expect(totalSesuai(3, 33333, 100005), 99999);
    expect(totalSesuai(3, 33333, null), 99999);
  });

  test('jasa: total diketik tetap persis', () {
    final n = KeranjangNotifier();
    n.tambahJasa(const Jasa('Pasang', 10000, qty: 3));
    n.ubahJasa(0, total: 100000);
    final j = n.state.sekarang.jasa.single;
    expect((j.harga, j.nominal), (33333, 100000));
  });
}
