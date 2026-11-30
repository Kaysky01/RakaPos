import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Kerangka halaman di dalam shell: breadcrumb di atas, isi mengisi sisa tinggi.
/// Isi yang butuh scroll mengatur scroll-nya sendiri (tabel memakai Expanded).
class AppScaffold extends StatelessWidget {
  final Widget breadcrumb;
  final Widget body;

  const AppScaffold({super.key, required this.breadcrumb, required this.body});

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: AppColors.bg,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 16, 24, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            breadcrumb,
            const SizedBox(height: 12),
            Expanded(child: body),
          ],
        ),
      ),
    );
  }
}
