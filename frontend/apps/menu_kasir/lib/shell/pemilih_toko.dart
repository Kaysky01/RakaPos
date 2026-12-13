import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/auth_provider.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/dialogs.dart';

/// Toko yang sedang dibuka + pindah toko (bar atas). Pilihan dikelompokkan per regional, pusat dulu.
/// Tampil sebagai label biasa kalau akun hanya punya satu toko.
class PemilihToko extends ConsumerStatefulWidget {
  /// Untuk bar atas berlatar gelap (Kasir, Penjualan Mode Gelap).
  final bool gelap;

  /// Dipanggil sebelum pindah; kembalikan false untuk batal (mis. keranjang penjualan masih berisi).
  final Future<bool> Function()? sebelumPindah;

  /// Menu Admin: pemilik bisa memilih "Semua Toko" (halaman data seluruh toko) dari daftar ini.
  final VoidCallback? onSemuaToko;

  /// Sedang membuka halaman Semua Toko: label menampilkan "Semua Toko", dan memilih toko mana pun
  /// (termasuk toko yang sedang aktif) membuka toko itu.
  final bool semuaAktif;

  /// Dipanggil setelah toko dipilih (sesudah pindah, atau toko yang sama dari halaman Semua Toko).
  final VoidCallback? sesudahPilih;

  const PemilihToko({
    super.key,
    this.gelap = false,
    this.sebelumPindah,
    this.onSemuaToko,
    this.semuaAktif = false,
    this.sesudahPilih,
  });

  @override
  ConsumerState<PemilihToko> createState() => _PemilihTokoState();
}

class _PemilihTokoState extends ConsumerState<PemilihToko> {
  bool _pindah = false;

  static const _semua = TokoAkses(
      id: '#semua', kode: '', nama: 'Semua Toko', tipe: '', kelompokId: '', kelompokNama: '', peran: '', panel: []);

  Future<void> _ganti(TokoAkses t) async {
    if (t.id == _semua.id) return widget.onSemuaToko?.call();
    // Dari halaman Semua Toko memilih toko yang sedang aktif: cukup buka tokonya.
    if (t.id == ref.read(authProvider).user?.storeId) return widget.sesudahPilih?.call();
    if (widget.sebelumPindah != null && !await widget.sebelumPindah!()) return;
    if (!mounted) return;
    setState(() => _pindah = true);
    try {
      await ref.read(authProvider.notifier).gantiToko(t.id);
      widget.sesudahPilih?.call();
      if (mounted) tampilkanInfo(context, 'Sekarang membuka ${t.nama}');
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    } finally {
      if (mounted) setState(() => _pindah = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authProvider);
    final user = auth.user;
    if (user == null) return const SizedBox.shrink();
    final daftar = auth.daftarToko;
    final adaSemua = user.pemilik && widget.onSemuaToko != null;
    final bisaPilih = daftar.length > 1 || adaSemua;
    final semua = widget.semuaAktif && adaSemua;
    final gelap = widget.gelap;
    final teks = gelap ? Colors.white : AppColors.textPrimary;
    final redup = gelap ? Colors.white70 : AppColors.textSecondary;

    final isi = Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: gelap ? Colors.white.withValues(alpha: 0.08) : AppColors.bg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
            color: bisaPilih ? (gelap ? Colors.white.withValues(alpha: 0.18) : AppColors.border) : Colors.transparent),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
              semua
                  ? Icons.space_dashboard_outlined
                  : (user.tipeToko == 'cabang' ? Icons.store_outlined : Icons.storefront),
              size: 17,
              color: gelap ? Colors.white : AppColors.accent),
          const SizedBox(width: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 220),
            child: Text(semua ? 'Semua Toko' : user.tokoNama,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: teks)),
          ),
          if (!semua) ...[
            const SizedBox(width: 6),
            _LabelTipe(user.tipeToko),
          ],
          if (bisaPilih) ...[
            const SizedBox(width: 4),
            _pindah
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : Icon(Icons.expand_more, size: 18, color: redup),
          ],
        ],
      ),
    );
    if (!bisaPilih) return isi;

    final items = <PopupMenuEntry<TokoAkses>>[
      if (adaSemua) ...[
        PopupMenuItem<TokoAkses>(
          value: _semua,
          enabled: !semua,
          child: Row(
            children: [
              Icon(Icons.space_dashboard_outlined, size: 17, color: semua ? AppColors.accent : AppColors.textSecondary),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('Semua Toko',
                        style: TextStyle(
                            fontWeight: FontWeight.w700, color: semua ? AppColors.accent : AppColors.textPrimary)),
                    const Text('Data seluruh pusat & cabang',
                        style: TextStyle(fontSize: 11.5, color: AppColors.textMuted)),
                  ],
                ),
              ),
              if (semua) const Icon(Icons.check, size: 16, color: AppColors.accent),
            ],
          ),
        ),
      ],
    ];
    String? kelompok;
    for (final t in daftar) {
      if (t.kelompokNama != kelompok) {
        kelompok = t.kelompokNama;
        if (items.isNotEmpty) items.add(const PopupMenuDivider());
        items.add(PopupMenuItem<TokoAkses>(
          enabled: false,
          height: 28,
          child: Text(kelompok.isEmpty ? 'Toko' : kelompok,
              style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: AppColors.textMuted)),
        ));
      }
      final ini = t.id == user.storeId && !semua;
      items.add(PopupMenuItem<TokoAkses>(
        value: t,
        enabled: !ini,
        child: Padding(
          padding: EdgeInsets.only(left: t.pusat ? 0 : 16),
          child: Row(
            children: [
              Icon(t.pusat ? Icons.storefront : Icons.subdirectory_arrow_right,
                  size: 16, color: ini ? AppColors.accent : AppColors.textSecondary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(t.aktif ? t.nama : '${t.nama}  (nonaktif)',
                    style: TextStyle(
                        fontWeight: ini ? FontWeight.w700 : FontWeight.w500,
                        color: ini ? AppColors.accent : (t.aktif ? AppColors.textPrimary : AppColors.textMuted))),
              ),
              _LabelTipe(t.tipe),
              if (ini) ...[
                const SizedBox(width: 6),
                const Icon(Icons.check, size: 16, color: AppColors.accent),
              ],
            ],
          ),
        ),
      ));
    }
    return PopupMenuButton<TokoAkses>(
      tooltip: 'Pindah toko',
      enabled: !_pindah,
      position: PopupMenuPosition.under,
      constraints: const BoxConstraints(minWidth: 280, maxWidth: 360),
      onSelected: _ganti,
      itemBuilder: (_) => items,
      child: isi,
    );
  }
}

class _LabelTipe extends StatelessWidget {
  final String tipe;

  const _LabelTipe(this.tipe);

  @override
  Widget build(BuildContext context) {
    final pusat = tipe != 'cabang';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: pusat ? AppColors.accentLight : const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(pusat ? 'Pusat' : 'Cabang',
          style: TextStyle(
              fontSize: 11, fontWeight: FontWeight.w700, color: pusat ? AppColors.accent : AppColors.textSecondary)),
    );
  }
}
