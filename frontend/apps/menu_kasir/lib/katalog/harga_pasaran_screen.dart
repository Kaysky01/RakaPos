import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/auth_provider.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../util/export_excel.dart';
import '../util/format.dart';
import '../widgets/app_table.dart';
import '../widgets/dialogs.dart';
import '../widgets/widgets.dart';
import 'dialog_katalog.dart';
import 'harga_modal.dart';
import 'harga_pasaran_otomatis.dart';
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
  bool _lihatModal = false;

  /// Jumlah harga pasaran turun yang menunggu konfirmasi (dari update terjadwal / update sekarang).
  int _usulan = 0;

  ApiService get _api => ref.read(apiServiceProvider);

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
      final data = await _api.get('/harga-pasaran', query: {'q': _q});
      if (!mounted) return;
      final usulan = await _api.get('/harga-pasaran/usulan').catchError((_) => const []);
      if (!mounted) return;
      setState(() {
        _usulan = (usulan as List? ?? const []).length;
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

  /// Klik baris: popup edit harga pasaran, harga bengkel, dan harga per mobil.
  Future<void> _edit(HargaPasaranRow r) async {
    if (await dialogHarga(context, _api, r) && mounted) {
      tampilkanInfo(context, 'Harga ${r.produk} ${r.merk} disimpan');
      _muat();
    }
  }

  Future<void> _settingOtomatis() async {
    final (disimpan, hasil) = await dialogSettingHargaOtomatis(context, _api);
    if (!disimpan || !mounted) return;
    if (hasil == null) {
      tampilkanInfo(context, 'Setting harga pasaran otomatis disimpan');
    } else {
      tampilkanInfo(
        context,
        '${hasil.naik} harga pasaran diupdate'
        '${hasil.usulan > 0 ? ', ${hasil.usulan} harga turun perlu dikonfirmasi' : ''}',
      );
      if (hasil.usulan > 0) await dialogUsulanHarga(context, _api);
    }
    if (mounted) _muat();
  }

  Future<void> _settingModal() async {
    if (await dialogSettingHargaModal(context, _api) && mounted) {
      tampilkanInfo(context, 'Setting harga modal disimpan');
      _muat();
    }
  }

  Future<void> _konfirmasiUsulan() async {
    if (await dialogUsulanHarga(context, _api) && mounted) _muat();
  }

  Future<void> _export() async {
    try {
      final path = await exportExcel(
        nama: 'Harga Pasaran',
        header: [
          'Produk',
          'Mobil',
          'Merk',
          'Harga Pasaran',
          'Otomatis',
          'Tanggal Update',
          'Harga per Mobil',
          'Harga Tambahan',
          'Harga Rata-rata Penjualan',
        ],
        rows: [
          for (final r in _rows)
            [
              r.produk,
              r.mobil,
              r.merk,
              r.hargaPasaran,
              r.hargaPasaranOtomatis ? 'Ya' : 'Tidak',
              tanggal(r.hargaPasaranTanggal),
              r.hargaMobil.map((h) => '${h.mobil} ${angka(h.harga)}').join(', '),
              r.hargaLain.map((h) => '${h.nama} ${angka(h.harga)}').join(', '),
              r.hargaRataJual,
            ],
        ],
      );
      if (mounted) tampilkanInfo(context, 'Tersimpan: $path');
    } catch (e) {
      if (mounted) tampilkanError(context, 'Gagal export: $e');
    }
  }

  /// Total value (nilai stok) dan total untung kalau semua stok terjual di harga pasaran, plus rata-rata %.
  /// Untung & % hanya dari merk yang sudah punya harga pasaran.
  Widget _ringkasan() {
    var nilai = 0, untung = 0, basis = 0;
    for (final r in _rows) {
      nilai += r.totalNilai;
      if (r.hargaPasaran > 0 && r.totalStok > 0) {
        untung += r.hargaPasaran * r.totalStok - r.totalNilai;
        basis += r.totalNilai;
      }
    }
    final persen = basis == 0 ? 0.0 : untung * 100 / basis;
    Widget item(String label, String nilai, {Color? warna}) => Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(label, style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted)),
            Text(nilai,
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: warna ?? AppColors.textPrimary)),
          ],
        );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        item('Total Value', rupiah(nilai), warna: AppColors.accent),
        const SizedBox(width: 24),
        item(
          'Total Untung',
          '${rupiah(untung)} (${persen.toStringAsFixed(persen.abs() >= 10 || persen == persen.roundToDouble() ? 0 : 1)}%)',
          warna: untung < 0 ? const Color(0xFFDC2626) : const Color(0xFF15803D),
        ),
      ],
    );
  }

  Widget _selModal(HargaPasaranRow r) {
    if (r.hargaModal == 0) return const Sel('-', warna: AppColors.textMuted);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      mainAxisSize: MainAxisSize.min,
      children: [
        Sel(_lihatModal ? rupiah(r.hargaModal) : (r.modalKode.isEmpty ? '•••' : r.modalKode), tebal: !_lihatModal),
        TeksKecil([
          if (r.hargaModalTanggal != null) tanggal(r.hargaModalTanggal),
          r.modalOtomatis ? 'otomatis' : 'manual',
        ].join(' · ')),
      ],
    );
  }

  Widget _selPasaran(HargaPasaranRow r) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              r.hargaPasaran == 0 ? '-' : rupiah(r.hargaPasaran),
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.accent),
            ),
            const SizedBox(width: 6),
            const Icon(Icons.edit_outlined, size: 14, color: AppColors.textMuted),
          ],
        ),
        TeksKecil([
          if (r.hargaPasaranTanggal != null) tanggal(r.hargaPasaranTanggal),
          if (r.hargaPasaranOtomatis) 'otomatis',
        ].join(' · ')),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return AppScaffold(
      breadcrumb: const AppBreadcrumb(items: [
        BreadcrumbItem(label: 'Inventaris'),
        BreadcrumbItem(label: 'Master Katalog'),
        BreadcrumbItem(label: 'Setting Harga'),
      ]),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PageHeader(
            title: 'Setting Harga',
            badge: 'Master Data & Barcode',
            // IntrinsicWidth: header berupa Row tanpa batas lebar, tombol disamakan lebarnya dengan yang terpanjang.
            action: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(padding: const EdgeInsets.only(top: 2, right: 24), child: _ringkasan()),
                IntrinsicWidth(
                    child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    FilledButton.icon(
                      style: FilledButton.styleFrom(backgroundColor: const Color(0xFF15803D)),
                      onPressed: _rows.isEmpty ? null : _export,
                      icon: const Icon(Icons.file_download_outlined, size: 18),
                      label: const Text('Export Excel'),
                    ),
                    const SizedBox(height: 8),
                    FilledButton.icon(
                      onPressed: _settingOtomatis,
                      icon: const Icon(Icons.auto_fix_high, size: 18),
                      label: const Text('Setting Harga Pasaran Otomatis'),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: _settingModal,
                      icon: const Icon(Icons.price_change_outlined, size: 18),
                      label: const Text('Setting Harga Modal'),
                    ),
                  ],
                )),
              ],
            ),
          ),
          const SizedBox(height: 16),
          const KatalogTabs(aktif: 1),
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
                        const Text('Klik baris untuk mengubah harga pasaran, bengkel, dan harga per mobil',
                            style: TextStyle(fontSize: 12.5, color: AppColors.textMuted)),
                        const SizedBox(width: 8),
                        IconButton(
                          tooltip: _lihatModal ? 'Sembunyikan harga modal' : 'Tampilkan harga modal',
                          onPressed: () => setState(() => _lihatModal = !_lihatModal),
                          icon: Icon(_lihatModal ? Icons.visibility_off_outlined : Icons.visibility_outlined, size: 20),
                        ),
                      ],
                    ),
                  ),
                  if (_usulan > 0)
                    Container(
                      margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFFBEB),
                        border: Border.all(color: const Color(0xFFFCD34D)),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.trending_down, size: 18, color: Color(0xFFB45309)),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '$_usulan harga pasaran baru lebih rendah dari sebelumnya dan menunggu konfirmasi.',
                              style: const TextStyle(fontSize: 13),
                            ),
                          ),
                          TextButton(onPressed: _konfirmasiUsulan, child: const Text('Konfirmasi sekarang')),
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
                                  Kolom('Harga Modal', flex: 2, align: TextAlign.right),
                                  Kolom('Harga Pasaran', flex: 3, align: TextAlign.right),
                                  Kolom('Harga Rata-rata Penjualan', flex: 3, align: TextAlign.right),
                                ],
                                rows: Paginasi.potong(_rows, _perHalaman, _halaman),
                                kosong: _q.isEmpty ? 'Belum ada merk di katalog' : 'Tidak ada hasil pencarian',
                                onTapRow: (r, _) => _edit(r),
                                sel: (r, _) => [
                                  Sel(r.produk, tebal: true),
                                  Sel(r.mobil.isEmpty ? '-' : r.mobil),
                                  Sel(r.merk),
                                  _selModal(r),
                                  _selPasaran(r),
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
