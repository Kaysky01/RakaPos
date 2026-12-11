import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'routes/router.dart';
import 'services/api_service.dart';
import 'tampilan/zoom.dart';
import 'theme/app_theme.dart';

/// Installer Admin — menu utama (katalog, transaksi, order, laporan, pengaturan, akun).
/// Kasir ada di apps/kasir, komputer penjualan + layar pelanggan di apps/penjualan.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  ApiService.aplikasi = Aplikasi.admin;
  await ApiService.muatServer();
  runApp(const ProviderScope(child: MyApp()));
}

class MyApp extends ConsumerWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(goRouterProvider);

    return MaterialApp.router(
      title: 'RAKA POS - Admin',
      theme: AppTheme.lightTheme,
      routerConfig: router,
      builder: (context, child) => zoomBuilder(ref, context, child),
      debugShowCheckedModeBanner: false,
    );
  }
}
