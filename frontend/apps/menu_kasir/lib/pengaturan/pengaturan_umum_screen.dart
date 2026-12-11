import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../providers/auth_provider.dart';
import '../shell/menu.dart';
import '../theme/app_theme.dart';

/// Halaman Pengaturan Umum: daftar setelan (sesuai panel akun), klik salah satu untuk membukanya.
class PengaturanUmumScreen extends ConsumerWidget {
  const PengaturanUmumScreen({super.key});

  /// Kelompok & keterangan singkat tiap setelan (path dari [pengaturanUmumMenu]).
  static const _bagian = [
    ('Toko', ['/pengaturan', '/kelola-toko', '/setting-penjualan', '/setting-kode']),
    ('Akun', ['/setting-akun', '/riwayat', '/history-login']),
    ('Data', ['/recycle-bin', '/hapus-penjualan']),
    ('Offline', ['/server-lokal', '/data-offline']),
    ('Komputer ini', ['/setting-print']),
  ];

  static const _keterangan = {
    '/pengaturan': 'Identitas toko, gambar & iklan layar pelanggan, bintang modal, jumlah komputer',
    '/kelola-toko': 'Toko pusat & cabang, tambah toko baru',
    '/setting-penjualan': 'Tampilan total nilai & stok ideal, kunci Pcs, suara total, batas bon',
    '/setting-kode': 'Kode acak harga modal & pasaran, pembulatan tampilan modal',
    '/setting-akun': 'Akun pengguna, peran, dan akses panel per toko',
    '/riwayat': 'Siapa mengubah apa dan kapan',
    '/history-login': 'Siapa login, kapan, dari komputer mana, berhasil atau gagal',
    '/recycle-bin': 'Pulihkan produk, nota, customer, dan data lain yang terhapus',
    '/hapus-penjualan': 'Bersihkan data penjualan uji coba, stok dikembalikan',
    '/server-lokal': 'Kunci server cadangan saat internet mati',
    '/data-offline': 'Transaksi offline yang ditolak dan stok minus',
    '/setting-print': 'Printer nota dan stiker barcode di komputer ini',
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(authProvider).user;
    final boleh = {
      for (final m in pengaturanUmumMenu)
        if (m.boleh(user)) m.path: m
    };
    final bagian = [
      for (final (judul, paths) in _bagian)
        if (paths.any(boleh.containsKey))
          (
            judul,
            [
              for (final p in paths)
                if (boleh[p] != null) boleh[p]!
            ]
          ),
    ];

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (judul, isi) in bagian) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
                  child: Text(judul,
                      style:
                          const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textSecondary)),
                ),
                Container(
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    border: Border.all(color: AppColors.border),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    children: [
                      for (var i = 0; i < isi.length; i++) ...[
                        if (i > 0) const Divider(height: 1, indent: 64, color: AppColors.border),
                        _Baris(entry: isi[i], keterangan: _keterangan[isi[i].path] ?? ''),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 16),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _Baris extends StatelessWidget {
  final MenuEntry entry;
  final String keterangan;

  const _Baris({required this.entry, required this.keterangan});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => context.go(entry.path),
        hoverColor: AppColors.surfaceAlt,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: AppColors.accentLight,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(entry.icon, size: 19, color: AppColors.accent),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(entry.label,
                        style:
                            const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.textPrimary)),
                    if (keterangan.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(keterangan, style: const TextStyle(fontSize: 12.5, color: AppColors.textSecondary)),
                    ],
                  ],
                ),
              ),
              const Icon(Icons.chevron_right, size: 20, color: AppColors.textMuted),
            ],
          ),
        ),
      ),
    );
  }
}
