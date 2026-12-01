import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:menu_kasir/pelanggan/layar_pelanggan.dart';
import 'package:menu_kasir/pengaturan/setting_print_screen.dart' show dialogSettingNota;
import 'package:menu_kasir/penjualan/penjualan_screen.dart';
import 'package:menu_kasir/providers/auth_provider.dart';
import 'package:menu_kasir/screens/login_screen.dart';
import 'package:menu_kasir/services/api_service.dart';
import 'package:menu_kasir/shell/app_shell.dart' show JamTanggal, StatusServer, TombolKeluar, konfirmasiKeluar;
import 'package:menu_kasir/tampilan/logo.dart';
import 'package:menu_kasir/tampilan/zoom.dart';
import 'package:menu_kasir/theme/app_theme.dart';
import 'package:menu_kasir/util/perangkat.dart';

/// Installer Penjualan — menyusun keranjang lalu Kirim ke Kasir. Login: akun peran penjualan (atau admin).
/// Dengan argumen `--pelanggan <terminal>` exe yang sama membuka Layar Pelanggan untuk monitor kedua.
Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  // Layar pelanggan (--pelanggan) memakai token aplikasi Penjualan yang sama.
  ApiService.aplikasi = Aplikasi.penjualan;
  await ApiService.muatServer();
  final i = args.indexOf('--pelanggan');
  if (i >= 0) {
    final terminal = i + 1 < args.length ? args[i + 1] : '1';
    if (!kunciLayarPelanggan(terminal)) exit(0); // sudah terbuka
    runApp(LayarPelangganApp(terminal: terminal));
    return;
  }
  runApp(const ProviderScope(child: PenjualanApp()));
}

class PenjualanApp extends ConsumerWidget {
  const PenjualanApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authProvider);
    return MaterialApp(
      title: 'RAKA POS - Penjualan',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      builder: (context, child) => zoomBuilder(ref, context, child),
      home: auth.isCheckingLogin
          ? const Scaffold(body: Center(child: CircularProgressIndicator()))
          : auth.isLoggedIn
              ? const _HalamanPenjualan()
              : LoginScreen(subjudul: Aplikasi.penjualan.subjudul),
    );
  }
}

class _HalamanPenjualan extends ConsumerWidget {
  const _HalamanPenjualan();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(authProvider).user;
    final namaToko = ref.watch(tokoProvider).valueOrNull?.nama ?? 'RAKA POS';
    final terminal = ref.watch(terminalProvider);
    return Scaffold(
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 60,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            decoration: const BoxDecoration(
              color: AppColors.sidebar,
            ),
            child: Row(
              children: [
                const LogoToko(ukuran: 34, ikonCadangan: Icons.point_of_sale_outlined, warnaCadangan: AppColors.accent),
                const SizedBox(width: 12),
                Text('$namaToko  ·  Penjualan  ·  Komputer $terminal',
                    style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700)),
                const SizedBox(width: 14),
                const StatusServer(),
                const Spacer(),
                // Setelan printer nota komputer penjualan ini (nota cash/transfer keluar di sini saat Kirim).
                IconButton(
                  tooltip: 'Setting printer nota',
                  onPressed: () => dialogSettingNota(context),
                  icon: const Icon(Icons.print_outlined, color: Colors.white),
                ),
                const SizedBox(width: 8),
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
          const Expanded(child: PenjualanScreen()),
        ],
      ),
    );
  }
}
