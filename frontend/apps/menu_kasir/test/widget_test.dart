import 'package:flutter_test/flutter_test.dart';

import 'package:menu_kasir/services/api_service.dart';
import 'package:menu_kasir/shell/menu.dart';

UserResponse _akun(Set<String> panel, {bool pemilik = false}) =>
    UserResponse(id: 'u', username: 'u', nama: 'U', storeId: 's', role: 'kasir', pemilik: pemilik, panel: panel);

void main() {
  group('Aplikasi.bolehPanel (sama dengan BolehAplikasi di server)', () {
    test('Kasir & Penjualan butuh panelnya sendiri', () {
      expect(Aplikasi.kasir.bolehPanel({'kasir'}), isTrue);
      expect(Aplikasi.kasir.bolehPanel({'penjualan', 'laporan'}), isFalse);
      expect(Aplikasi.penjualan.bolehPanel({'penjualan'}), isTrue);
      expect(Aplikasi.penjualan.bolehPanel({'kasir'}), isFalse);
    });

    test('Menu Admin butuh minimal satu panel selain Kasir/Penjualan', () {
      expect(Aplikasi.admin.bolehPanel({'kasir', 'penjualan'}), isFalse);
      expect(Aplikasi.admin.bolehPanel({'kasir', 'laporan'}), isTrue);
      expect(Aplikasi.admin.bolehPanel(<String>{}), isFalse);
    });
  });

  group('Menu mengikuti panel', () {
    test('akun Kasir + Laporan hanya melihat Laporan (dan Setting Print)', () {
      final u = _akun({'kasir', 'laporan'});
      final terlihat = [
        for (final m in allMenu)
          if (m.boleh(u)) m.path
      ];
      expect(terlihat, ['/laporan', '/setting-print', '/pengaturan-umum']);
      expect(halamanAwal(u), '/laporan');
    });

    test('menu khusus pemilik tersembunyi untuk admin toko', () {
      final admin = _akun({
        'penjualan',
        'kasir',
        'laporan',
        'pembukuan',
        'transaksi',
        'hutang_customer',
        'katalog',
        'order',
        'nota_sales',
        'antar_toko',
        'karyawan',
        'pengaturan',
        'kelola_akun',
      });
      expect(menuForLocation('/semua-toko')!.boleh(admin), isFalse);
      expect(menuForLocation('/kelola-toko')!.boleh(admin), isFalse);
      expect(menuForLocation('/katalog/produk/x')!.boleh(admin), isTrue);
      expect(halamanAwal(admin), '/transaksi');
    });

    test('pemilik melihat semua menu', () {
      final p = _akun(const {}, pemilik: true);
      expect(allMenu.every((m) => m.boleh(p)), isTrue);
    });

    test('Pengaturan Umum tampil kalau ada salah satu isinya', () {
      final grup = pengaturanMenu.firstWhere((m) => m.anak.isNotEmpty);
      expect(grup.boleh(_akun({'kelola_akun'})), isTrue);
      // Setting Print terbuka untuk semua akun Menu Admin.
      expect(grup.boleh(_akun({'laporan'})), isTrue);
    });

    test('isi Pengaturan Umum punya induk untuk tombol kembali di topbar', () {
      expect(indukDari(menuForLocation('/setting-kode'))?.path, '/pengaturan-umum');
      expect(indukDari(menuForLocation('/laporan')), isNull);
      expect(menuForLocation('/pengaturan-umum')?.label, 'Pengaturan Umum');
      expect(menuForLocation('/pengaturan')?.label, 'Umum');
    });
  });

  test('UserResponse membaca panel, pemilik, dan toko aktif dari /auth/me', () {
    final u = UserResponse.fromJson({
      'id': 'u1',
      'username': 'budi',
      'nama': 'Budi',
      'store_id': 't1',
      'role': 'kasir',
      'pemilik': false,
      'panel': ['kasir', 'laporan'],
      'toko_nama': 'Cabang A1',
      'tipe_toko': 'cabang',
    });
    expect(u.punya('laporan'), isTrue);
    expect(u.punya('katalog'), isFalse);
    expect(u.tokoNama, 'Cabang A1');
    expect(u.labelPeran, 'Kasir');
  });
}
