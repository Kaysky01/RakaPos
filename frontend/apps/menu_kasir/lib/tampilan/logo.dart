import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/auth_provider.dart';
import '../theme/app_theme.dart';
import '../util/perangkat.dart';

/// Gambar logo toko dari server (diatur di Pengaturan Umum); null bila belum ada.
final logoProvider = FutureProvider<Uint8List?>((ref) async {
  final toko = await ref.watch(tokoProvider.future);
  if (!toko.adaLogo) return null;
  final d = await ref.read(apiServiceProvider).get('/toko/logo') as Map<String, dynamic>;
  return base64Decode(d['base64'] as String);
});

/// Kotak logo toko; memakai ikon bawaan bila logo belum diatur.
class LogoToko extends ConsumerWidget {
  final double ukuran;
  final IconData ikonCadangan;
  final Color warnaCadangan;

  const LogoToko({
    super.key,
    this.ukuran = 36,
    this.ikonCadangan = Icons.storefront_outlined,
    this.warnaCadangan = AppColors.accent,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final logo = ref.watch(logoProvider).valueOrNull;
    if (logo != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Container(
          width: ukuran,
          height: ukuran,
          color: Colors.white,
          child: Image.memory(logo, fit: BoxFit.contain, gaplessPlayback: true),
        ),
      );
    }
    return Container(
      width: ukuran,
      height: ukuran,
      decoration: BoxDecoration(color: warnaCadangan, borderRadius: BorderRadius.circular(8)),
      child: Icon(ikonCadangan, color: Colors.white, size: ukuran * 0.56),
    );
  }
}
