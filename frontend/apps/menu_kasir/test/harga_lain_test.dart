import 'package:flutter_test/flutter_test.dart';
import 'package:menu_kasir/katalog/harga_per_mobil.dart';
import 'package:menu_kasir/katalog/models.dart';
import 'package:menu_kasir/penjualan/models.dart';

void main() {
  test('DaftarHargaLain: json, pilihan terpakai, validasi', () {
    final d = DaftarHargaLain(const [HargaLain('Bengkel', 90000), HargaLain('Nol', 0)]);
    expect(d.baris.length, 1, reason: 'harga 0 tidak dimuat');
    d.tambah(); // nama dipilih dari Daftar Nama > Pasaran
    d.baris.last.$1.text = 'Grosir';
    d.baris.last.$2.text = '85.000';
    expect(d.terpakaiSelain(1), {'bengkel'});
    d.tambah(); // baris kosong diabaikan
    expect(d.salah, isNull);
    expect(d.json, [
      {'nama': 'Bengkel', 'harga': 90000},
      {'nama': 'Grosir', 'harga': 85000},
    ]);
    d.baris.last.$1.text = ' grosir ';
    d.baris.last.$2.text = '1';
    expect(d.salah, contains('dobel'));
    d.baris.last.$1.text = '';
    expect(d.salah, contains('belum dipilih'));
    d.hapus(2);
    d.hapus(0);
    expect(d.json, [
      {'nama': 'Grosir', 'harga': 85000},
    ]);
    d.dispose();
  });

  test('ItemJual.hargaTambahan: harga_lain, fallback harga_bengkel', () {
    final baru = ItemJual.fromJson({
      'produk_merk_id': 'a',
      'harga_bengkel': 90000,
      'harga_lain': [
        {'nama': 'Bengkel', 'harga': 90000},
        {'nama': 'Oper toko', 'harga': 80000},
      ],
    });
    expect(baru.hargaTambahan, [('Bengkel', 90000), ('Oper toko', 80000)]);
    final lama = ItemJual.fromJson({'produk_merk_id': 'b', 'harga_bengkel': 70000});
    expect(lama.hargaTambahan, [('Bengkel', 70000)]);
    expect(ItemJual.fromJson({'produk_merk_id': 'c'}).hargaTambahan, isEmpty);
  });
}
