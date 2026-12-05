import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:menu_kasir/kasir/kasir_screen.dart';
import 'package:menu_kasir/providers/auth_provider.dart';
import 'package:menu_kasir/screens/login_screen.dart';
import 'package:menu_kasir/services/api_service.dart';
import 'package:menu_kasir/shell/app_shell.dart' show JamTanggal, StatusServer, TombolKeluar, konfirmasiKeluar;
import 'package:menu_kasir/shell/pemilih_toko.dart';
import 'package:menu_kasir/tampilan/logo.dart';
import 'package:menu_kasir/tampilan/zoom.dart';
import 'package:menu_kasir/theme/app_theme.dart';

/// Installer Kasir — menerima nota dari komputer penjualan, pembayaran, batal nota, pengeluaran.
/// Login: akun peran kasir (atau admin). Menu katalog/transaksi/order ada di aplikasi Admin.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  ApiService.aplikasi = Aplikasi.kasir;
  await ApiService.muatServer();
  runApp(const ProviderScope(child: KasirApp()));
}

class KasirApp extends ConsumerWidget {
  const KasirApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authProvider);
    return MaterialApp(
      title: 'RAKA POS - Kasir',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      builder: (context, child) => zoomBuilder(ref, context, child),
      home: auth.isCheckingLogin
          ? const Scaffold(body: Center(child: CircularProgressIndicator()))
          : auth.isLoggedIn
              ? const _HalamanKasir()
              : LoginScreen(subjudul: Aplikasi.kasir.subjudul),
    );
  }
}

class _HalamanKasir extends ConsumerWidget {
  const _HalamanKasir();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(authProvider).user;
    return Scaffold(
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 60,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            color: AppColors.sidebar,
            child: Row(
              children: [
                const LogoToko(ukuran: 34, ikonCadangan: Icons.payments_outlined, warnaCadangan: AppColors.success),
                const SizedBox(width: 12),
                const Text('Kasir', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700)),
                const SizedBox(width: 14),
                // Toko yang sedang dilayani; bisa pindah kalau akun punya panel Kasir di beberapa toko.
                const PemilihToko(gelap: true),
                const SizedBox(width: 14),
                const StatusServer(),
                const Spacer(),
                const TombolZoom(gelap: true),
                const SizedBox(width: 16),
                const JamTanggal(),
                const SizedBox(width: 16),
                Text(user?.nama ?? '-', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                const SizedBox(width: 4),
                const SizedBox(width: 8),
                TombolKeluar(
                  onPressed: () async {
                    if (await konfirmasiKeluar(context)) ref.read(authProvider.notifier).logout();
                  },
                ),
              ],
            ),
          ),
          // Kunci per toko: antrian, polling cetak bon, dan form pengeluaran mulai ulang untuk toko baru.
          Expanded(child: KeyedSubtree(key: ValueKey(user?.storeId), child: const KasirScreen())),
        ],
      ),
    );
  }
}
