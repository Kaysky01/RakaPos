import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../hutang/hutang_customer_screen.dart';
import '../karyawan/karyawan_screen.dart';
import '../laporan/laporan_screen.dart';
import '../pembukuan/pembukuan_screen.dart';
import '../katalog/harga_pasaran_screen.dart';
import '../katalog/katalog_screen.dart';
import '../katalog/produk_detail_screen.dart';
import '../katalog/setting_nama_screen.dart';
import '../katalog/stok_ideal_screen.dart';
import '../katalog/stok_opname_screen.dart';
import '../akun/akun_screen.dart';
import '../antar_toko/antar_toko_screen.dart';
import '../semua_toko/semua_toko_screen.dart';
import '../order/nota_sales_screen.dart';
import '../order/order_produk_screen.dart';
import '../order/sudah_diorder_screen.dart';
import '../pengaturan/pengaturan_screen.dart';
import '../pengaturan/pengaturan_umum_screen.dart';
import '../pengaturan/kode_harga_screen.dart';
import '../pengaturan/kelola_toko_screen.dart';
import '../pengaturan/hapus_penjualan_screen.dart';
import '../pengaturan/history_login_screen.dart';
import '../pengaturan/recycle_bin_screen.dart';
import '../pengaturan/riwayat_screen.dart';
import '../pengaturan/server_lokal_screen.dart';
import '../pengaturan/data_offline_screen.dart';
import '../pengaturan/setting_penjualan_screen.dart';
import '../pengaturan/setting_print_screen.dart';
import '../providers/auth_provider.dart';
import '../screens/belum_dibuat_screen.dart';
import '../screens/login_screen.dart';
import '../shell/app_shell.dart';
import '../shell/menu.dart';
import '../transaksi/transaksi_screen.dart';

Page<void> _page(Widget child) => NoTransitionPage(child: child);

final goRouterProvider = Provider<GoRouter>((ref) {
  final authState = ref.watch(authProvider);

  return GoRouter(
    initialLocation: '/login',
    redirect: (context, state) {
      if (authState.isCheckingLogin) return '/loading';

      final loc = state.matchedLocation;
      final onAuthPage = loc == '/login' || loc == '/loading';

      if (!authState.isLoggedIn) return loc == '/login' ? null : '/login';
      final awal = halamanAwal(authState.user);
      if (onAuthPage) return awal;
      // Halaman yang panelnya tidak dimiliki di toko ini (mis. setelah pindah toko) → halaman pertama yang boleh.
      final m = menuForLocation(loc);
      if (m != null && !m.boleh(authState.user)) return awal;
      return null;
    },
    routes: [
      GoRoute(path: '/loading', builder: (_, __) => const _LoadingScreen()),
      GoRoute(path: '/login', builder: (_, __) => const LoginScreen()),
      ShellRoute(
        builder: (context, state, child) => AppShell(location: state.matchedLocation, child: child),
        routes: [
          GoRoute(path: '/pengaturan-umum', pageBuilder: (_, __) => _page(const PengaturanUmumScreen())),
          GoRoute(path: '/pengaturan', pageBuilder: (_, __) => _page(const PengaturanScreen())),
          GoRoute(path: '/setting-penjualan', pageBuilder: (_, __) => _page(const SettingPenjualanScreen())),
          GoRoute(path: '/setting-print', pageBuilder: (_, __) => _page(const SettingPrintScreen())),
          GoRoute(path: '/setting-akun', pageBuilder: (_, __) => _page(const AkunScreen())),
          GoRoute(path: '/data-offline', pageBuilder: (_, __) => _page(const DataOfflineScreen())),
          GoRoute(path: '/server-lokal', pageBuilder: (_, __) => _page(const ServerLokalScreen())),
          GoRoute(path: '/riwayat', pageBuilder: (_, __) => _page(const RiwayatScreen())),
          GoRoute(path: '/history-login', pageBuilder: (_, __) => _page(const HistoryLoginScreen())),
          GoRoute(path: '/recycle-bin', pageBuilder: (_, __) => _page(const RecycleBinScreen())),
          GoRoute(path: '/hapus-penjualan', pageBuilder: (_, __) => _page(const HapusPenjualanScreen())),
          GoRoute(path: '/kelola-toko', pageBuilder: (_, __) => _page(const KelolaTokoScreen())),
          GoRoute(path: '/semua-toko', pageBuilder: (_, __) => _page(const SemuaTokoScreen())),
          GoRoute(path: '/antar-toko', pageBuilder: (_, __) => _page(const AntarTokoScreen())),
          GoRoute(path: '/transaksi', pageBuilder: (_, __) => _page(const TransaksiScreen())),
          GoRoute(
            path: '/order-produk',
            pageBuilder: (_, s) {
              final cari = s.uri.queryParameters['q'] ?? '';
              return _page(OrderProdukScreen(key: ValueKey('order-$cari'), cari: cari));
            },
          ),
          GoRoute(path: '/sudah-diorder', pageBuilder: (_, __) => _page(const SudahDiorderScreen())),
          GoRoute(path: '/nota-sales', pageBuilder: (_, __) => _page(const NotaSalesScreen())),
          GoRoute(path: '/karyawan', pageBuilder: (_, __) => _page(const KaryawanScreen())),
          GoRoute(path: '/setting-kode', pageBuilder: (_, __) => _page(const SettingKodeScreen())),
          GoRoute(path: '/laporan', pageBuilder: (_, __) => _page(const LaporanScreen())),
          GoRoute(path: '/pembukuan', pageBuilder: (_, __) => _page(const PembukuanScreen())),
          GoRoute(path: '/hutang-customer', pageBuilder: (_, __) => _page(const HutangCustomerScreen())),
          GoRoute(
            path: '/katalog',
            pageBuilder: (_, __) => _page(const KatalogScreen()),
            routes: [
              GoRoute(path: 'setting-nama', pageBuilder: (_, __) => _page(const SettingNamaScreen())),
              GoRoute(path: 'harga-pasaran', pageBuilder: (_, __) => _page(const HargaPasaranScreen())),
              GoRoute(path: 'stok-ideal', pageBuilder: (_, __) => _page(const StokIdealScreen())),
              GoRoute(path: 'stok-opname', pageBuilder: (_, __) => _page(const StokOpnameScreen())),
              GoRoute(
                path: 'stok-opname/:id',
                pageBuilder: (_, s) => _page(StokOpnameDetailScreen(
                  key: ValueKey(s.pathParameters['id']),
                  id: s.pathParameters['id']!,
                )),
              ),
              GoRoute(
                path: 'produk/:id',
                pageBuilder: (_, s) => _page(ProdukDetailScreen(
                  key: ValueKey(s.uri.toString()),
                  produkId: s.pathParameters['id']!,
                  fokusMerk: s.uri.queryParameters['merk'],
                  fokusKelompok: s.uri.queryParameters['kelompok'],
                )),
              ),
            ],
          ),
          for (final m in allMenu)
            if (!const {
              '/pengaturan-umum',
              '/history-login',
              '/recycle-bin',
              '/hapus-penjualan',
              '/data-offline',
              '/server-lokal',
              '/riwayat',
              '/semua-toko',
              '/antar-toko',
              '/kelola-toko',
              '/pengaturan',
              '/setting-penjualan',
              '/setting-print',
              '/setting-akun',
              '/transaksi',
              '/katalog',
              '/order-produk',
              '/sudah-diorder',
              '/nota-sales',
              '/karyawan',
              '/setting-kode',
              '/laporan',
              '/pembukuan',
              '/hutang-customer'
            }.contains(m.path))
              GoRoute(path: m.path, pageBuilder: (_, __) => _page(BelumDibuatScreen(judul: m.label))),
        ],
      ),
    ],
    errorBuilder: (context, state) => Scaffold(
      body: Center(child: Text('Halaman tidak ditemukan: ${state.uri}')),
    ),
  );
});

class _LoadingScreen extends StatelessWidget {
  const _LoadingScreen();

  @override
  Widget build(BuildContext context) {
    return const Scaffold(body: Center(child: CircularProgressIndicator()));
  }
}
