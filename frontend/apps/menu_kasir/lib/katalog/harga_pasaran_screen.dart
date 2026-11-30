import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/auth_provider.dart';
import '../theme/app_theme.dart';
import '../util/export_excel.dart';
import '../util/format.dart';
import '../widgets/app_table.dart';
import '../widgets/dialogs.dart';
import '../widgets/widgets.dart';
import 'models.dart';
import 'ui.dart';

class HargaPasaranScreen extends ConsumerStatefulWidget {
  const HargaPasaranScreen({super.key});

  @override
  ConsumerState<HargaPasaranScreen> createState() => _HargaPasaranScreenState();
}

class _HargaPasaranScreenState extends ConsumerState<HargaPasaranScreen> {
  List<HargaPasaranRow> _rows = const [];
  Object? _error;
  bool _loading = true;
  String _q = '';
  int _perHalaman = 25;
  int _halaman = 0;

  @override
  void initState() {
    super.initState();
    _muat();
  }

  Future<void> _muat() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await ref.read(apiServiceProvider).get('/harga-pasaran', query: {'q': _q});
      if (!mounted) return;
      setState(() {
        _rows = (data as List? ?? const []).map((e) => HargaPasaranRow.fromJson(e as Map<String, dynamic>)).toList();
        _halaman = _halaman.clamp(0, Paginasi.jumlahHalaman(_rows.length, _perHalaman) - 1);
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
          _loading = false;
        });
      }
    }
  }

  Future<bool> _simpan(HargaPasaranRow r, int harga) async {
    try {
      await ref.read(apiServiceProvider).put('/produk-merk/${r.produkMerkId}', {'harga_pasaran': harga});
      if (mounted) {
        tampilkanInfo(context, 'Harga pasaran ${r.produk} ${r.merk} disimpan');
        _muat();
      }
      return true;
    } catch (e) {
      if (mounted) tampilkanError(context, e);
      return false;
    }
  }


  Future<void> _export() async {
    try {
      final path = await exportExcel(
        nama: 'Harga Pasaran',
        header: ['Produk', 'Mobil', 'Merk', 'Harga Pasaran', 'Tanggal Update', 'Harga Rata-rata Penjualan'],
        rows: [
          for (final r in _rows)
            [r.produk, r.mobil, r.merk, r.hargaPasaran, tanggal(r.hargaPasaranTanggal), r.hargaRataJual],
        ],
      );
      if (mounted) tampilkanInfo(context, 'Tersimpan: $path');
    } catch (e) {
      if (mounted) tampilkanError(context, 'Gagal export: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return AppScaffold(
      breadcrumb: const AppBreadcrumb(items: [
        BreadcrumbItem(label: 'Inventaris'),
        BreadcrumbItem(label: 'Master Katalog'),
        BreadcrumbItem(label: 'Setting Harga Pasaran'),
      ]),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PageHeader(
            title: 'Setting Harga Pasaran',
            badge: 'Master Data & Barcode',
            action: FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: const Color(0xFF15803D)),
              onPressed: _rows.isEmpty ? null : _export,
              icon: const Icon(Icons.file_download_outlined, size: 18),
              label: const Text('Export Excel'),
            ),
          ),
          const SizedBox(height: 16),
          const KatalogTabs(aktif: 2),
          const SizedBox(height: 16),
          Expanded(
            child: Container(
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Row(
                      children: [
                        KotakCari(
                          hint: 'Cari produk, mobil, merk...',
                          lebar: 380,
                          onCari: (q) {
                            _q = q;
                            _halaman = 0;
                            _muat();
                          },
                        ),
                        if (_loading && _rows.isNotEmpty) ...[
                          const SizedBox(width: 12),
                          const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                        ],
                        const Spacer(),
                        const Icon(Icons.info_outline, size: 16, color: AppColors.textMuted),
                        const SizedBox(width: 6),
                        const Text('Klik harga pasaran untuk mengubah, Enter untuk menyimpan',
                            style: TextStyle(fontSize: 12.5, color: AppColors.textMuted)),
                      ],
                    ),
                  ),
                  Expanded(
                    child: _error != null
                        ? MuatGagal(error: _error!, onUlang: _muat)
                        : _loading && _rows.isEmpty
                            ? const Memuat()
                            : AppTable<HargaPasaranRow>(
                                kolom: const [
                                  Kolom('Produk', flex: 4),
                                  Kolom('Mobil', flex: 4),
                                  Kolom('Merk', flex: 3),
                                  Kolom('Harga Pasaran', flex: 3, align: TextAlign.right),
                                  Kolom('Harga Rata-rata Penjualan', flex: 3, align: TextAlign.right),
                                ],
                                rows: Paginasi.potong(_rows, _perHalaman, _halaman),
                                kosong: _q.isEmpty ? 'Belum ada merk di katalog' : 'Tidak ada hasil pencarian',
                                sel: (r, _) => [
                                  Sel(r.produk, tebal: true),
                                  Sel(r.mobil.isEmpty ? '-' : r.mobil),
                                  Sel(r.merk),
                                  SelEdit(
                                    key: ValueKey('hp-${r.produkMerkId}-${r.hargaPasaran}'),
                                    nilai: r.hargaPasaran,
                                    rupiah: true,
                                    onSimpan: (v) => _simpan(r, v),
                                    keterangan: r.hargaPasaranTanggal == null ? null : TeksKecil(tanggal(r.hargaPasaranTanggal)),
                                  ),
                                  Sel(
                                    r.hargaRataJual == 0 ? 'Belum terjual' : rupiah(r.hargaRataJual),
                                    warna: r.hargaRataJual == 0 ? AppColors.textMuted : null,
                                  ),
                                ],
                              ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                    decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.border))),
                    child: Paginasi(
                      total: _rows.length,
                      perHalaman: _perHalaman,
                      halaman: _halaman,
                      onPerHalaman: (v) => setState(() {
                        _perHalaman = v;
                        _halaman = 0;
                      }),
                      onHalaman: (h) => setState(() => _halaman = h),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}