import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:menu_kasir/pelanggan/layar_pelanggan.dart';
import 'package:menu_kasir/pengaturan/setting_print_screen.dart' show dialogSettingNota;
import 'package:menu_kasir/penjualan/penjualan_screen.dart';
import 'package:menu_kasir/providers/auth_provider.dart';
import 'package:menu_kasir/screens/login_screen.dart';
import 'package:menu_kasir/services/api_service.dart';
import 'package:menu_kasir/shell/app_shell.dart' show StatusServer, konfirmasiKeluar;
import 'package:menu_kasir/tampilan/mode_gelap.dart';
import 'package:menu_kasir/tampilan/logo.dart';
import 'package:menu_kasir/tampilan/zoom.dart';
import 'package:menu_kasir/theme/app_theme.dart';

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
    return Scaffold(
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Bar atas bergaya "RAKA ePOS": status, printer nota, zoom, Mode Terang/Gelap, Barcode, Point, akun.
          HeaderPenjualan(
            nama: user?.nama ?? '-',
            logo: const LogoToko(ukuran: 40, ikonCadangan: Icons.point_of_sale_outlined, warnaCadangan: AppColors.accent),
            status: const StatusServer(),
            zoom: TombolZoom(gelap: ref.watch(modeGelapProvider)),
            onPrinter: () => dialogSettingNota(context),
            onKeluar: () async {
              if (await konfirmasiKeluar(context)) ref.read(authProvider.notifier).logout();
            },
          ),
          // Kunci per toko: pencarian, scanner, dan keranjang mulai ulang untuk toko baru.
          Expanded(child: KeyedSubtree(key: ValueKey(user?.storeId), child: const PenjualanScreen())),
        ],
      ),
    );
  }
}
