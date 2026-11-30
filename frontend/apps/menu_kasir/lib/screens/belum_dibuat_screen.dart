import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

class BelumDibuatScreen extends StatelessWidget {
  final String judul;

  const BelumDibuatScreen({super.key, required this.judul});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.construction_outlined, size: 40, color: AppColors.textMuted),
          const SizedBox(height: 12),
          Text(
            judul,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
          ),
          const SizedBox(height: 4),
          const Text('Halaman ini belum dibuat.', style: TextStyle(color: AppColors.textMuted)),
        ],
      ),
    );
  }
}
