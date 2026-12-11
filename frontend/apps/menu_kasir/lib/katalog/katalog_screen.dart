import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../providers/auth_provider.dart';
import '../util/perangkat.dart';
import '../theme/app_theme.dart';
import '../util/export_excel.dart';
import '../util/format.dart';
import '../widgets/app_table.dart';
import '../widgets/dialogs.dart';
import '../widgets/widgets.dart';
import 'dialog_katalog.dart';
import 'import_katalog.dart';
import 'models.dart';
import 'ui.dart';

enum _Tampilan { ringkas, perjelas }

class KatalogScreen extends ConsumerStatefulWidget {
  const KatalogScreen({super.key});

  @override
  ConsumerState<KatalogScreen> createState() => _KatalogScreenState();
}

class _KatalogScreenState extends ConsumerState<KatalogScreen> {
  _Tampilan _tampilan = _Tampilan.ringkas;
  String _q = '';
  bool _loading = true;
  Object? _error;
  List<KatalogRow> _rows = const [];
  Ringkasan _ringkasan = const Ringkasan();

  /// Tampilan stok per lokasi: satu kolom stok untuk tiap toko satu regional (pusat + cabang).
  bool _perToko = false;
  List<({String id, String nama, String tipe})> _kolomToko = const [];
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
      final data = await ref.read(apiServiceProvider).get('/katalog',
          query: {'tampilan': _tampilan.name, 'q': _q, if (_perToko) 'stok': 'per-toko'}) as Map<String, dynamic>;
      if (!mounted) return;
      setState(() {
        _rows = (data['rows'] as List? ?? const []).map((e) => KatalogRow.fromJson(e as Map<String, dynamic>)).toList();
        _halaman = _halaman.clamp(0, Paginasi.jumlahHalaman(_rows.length, _perHalaman) - 1);
        _ringkasan = Ringkasan.fromJson(data['ringkasan'] as Map<String, dynamic>?);
        _kolomToko = [
          for (final t in (data['toko'] as List? ?? const []).cast<Map<String, dynamic>>())
            (id: t['id'] as String, nama: t['nama'] as String, tipe: t['tipe'] as String),
        ];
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

  Future<void> _buka(String path) async {
    await context.push(path);
    if (mounted) _muat();
  }

  Future<void> _import() async {
    if (await importKatalog(context, ref.read(apiServiceProvider)) && mounted) {
      tampilkanInfo(context, 'Import selesai, stok sudah masuk');
      _muat();
    }
  }

  Future<void> _template() async {
    try {
      final path = await unduhTemplateImport();
      if (mounted) tampilkanInfo(context, 'Template tersimpan: $path');
    } catch (e) {
      if (mounted) tampilkanError(context, 'Gagal membuat template: $e');
    }
  }

  Future<void> _export() async {
    final perjelas = _tampilan == _Tampilan.perjelas;
    try {
      final path = await exportExcel(
        nama: perjelas ? 'Katalog Perjelas' : 'Katalog Ringkas',
        header: [
          'Nama',
          'Mobil',
          if (perjelas) 'Merk',
          'Total Stok',
          'Total Stok Ideal',
          '% Kosong',
          if (!perjelas) 'Jumlah Merk',
          'Rak',
          'Barcode',
          if (_nilai) 'Total Nilai',
        ],
        rows: [
          for (final r in _rows)
            [
              r.nama,
              r.mobil,
              if (perjelas) r.merk,
              r.totalStok,
              r.stokIdeal,
              r.persenKosong,
              if (!perjelas) r.jumlahMerk,
              r.rak,
              r.barcode,
              if (_nilai) r.totalNilai,
            ],
        ],
        footer: [
          'Total Item',
          _ringkasan.totalItem,
          'Total Barang',
          _ringkasan.totalBarang,
          if (_nilai) ...['Total Nilai', _ringkasan.totalNilai],
        ],
      );
      if (mounted) tampilkanInfo(context, 'Tersimpan: $path');
    } catch (e) {
      if (mounted) tampilkanError(context, 'Gagal export: $e');
    }
  }

  Future<void> _tambahProduk() async {
    if (await dialogProduk(context, ref.read(apiServiceProvider))) _muat();
  }

  Future<void> _aksi(KatalogRow r, String aksi) async {
    final perjelas = _tampilan == _Tampilan.perjelas;
    final api = ref.read(apiServiceProvider);
    try {
      switch (aksi) {
        case 'buka':
          // Dari tampilan Perjelas langsung ke merk/kelompok itu saja (PDF hal. 29).
          final fokus = !perjelas
              ? ''
              : r.isKelompok
                  ? '?kelompok=${r.kelompokId}'
                  : r.produkMerkId == null
                      ? ''
                      : '?merk=${r.produkMerkId}';
          await _buka('/katalog/produk/${r.produkId}$fokus');
        case 'edit':
          final p = ProdukDetail.fromJson(await api.get('/produk/${r.produkId}') as Map<String, dynamic>);
          if (mounted && await dialogProduk(context, api, produk: p)) _muat();
        case 'hapus':
          final ok = perjelas
              ? await konfirmasiHapus(context, pesan: 'Merk ${r.merk} beserta stoknya akan dihapus dari ${r.nama}.')
              : await konfirmasiHapus(context, pesan: '${r.nama} beserta semua merk dan stoknya akan dihapus.');
          if (!ok) return;
          await api.delete(perjelas ? '/produk-merk/${r.produkMerkId}' : '/produk/${r.produkId}');
          _muat();
      }
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    }
  }

  String? get _tokoIni => ref.read(authProvider).user?.storeId;

  /// Pengaturan Umum "Hilangkan semua total nilai barang di katalog produk".
  bool get _nilai => ref.read(tokoProvider).valueOrNull?.tampilNilaiKatalog ?? true;

  List<Kolom> get _kolom => _perToko
      ? [
          const Kolom('Nama', flex: 4),
          const Kolom('Mobil', flex: 3),
          if (_tampilan == _Tampilan.perjelas) const Kolom('Merk', flex: 2),
          for (final t in _kolomToko)
            Kolom(t.id == _tokoIni ? '${t.nama} (ini)' : t.nama, flex: 2, align: TextAlign.right),
          const Kolom('Total', flex: 2, align: TextAlign.right),
          const Kolom('Aksi', flex: 2, align: TextAlign.center),
        ]
      : _kolomBiasa;

  List<Kolom> get _kolomBiasa => [
        const Kolom('Nama', flex: 4),
        const Kolom('Mobil', flex: 4),
        if (_tampilan == _Tampilan.perjelas) const Kolom('Merk', flex: 2),
        const Kolom('Total Stok', flex: 2, align: TextAlign.right),
        const Kolom('Stok Ideal', flex: 2, align: TextAlign.right),
        const Kolom('% Kosong', flex: 2, align: TextAlign.center),
        if (_tampilan == _Tampilan.ringkas) const Kolom('Jml Merk', flex: 2, align: TextAlign.center),
        const Kolom('Rak', flex: 2),
        const Kolom('Barcode', flex: 2),
        if (_nilai) const Kolom('Total Nilai', flex: 3, align: TextAlign.right),
        const Kolom('Aksi', flex: 3, align: TextAlign.center),
      ];

  Widget _selMerk(KatalogRow r) => r.isKelompok
      ? Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Sel(r.merk),
            Text('Kelompok ${r.kelompok}', style: const TextStyle(fontSize: 11.5, color: Color(0xFFB45309))),
          ],
        )
      : Sel(r.merk.isEmpty ? '-' : r.merk);

  List<Widget> _sel(KatalogRow r, int i) => _perToko ? _selPerToko(r) : _selBiasa(r, i);

  /// Baris tampilan stok per toko: stok kosong di suatu toko diberi warna merah supaya mudah dilihat
  /// toko mana yang perlu dikirimi barang.
  List<Widget> _selPerToko(KatalogRow r) => [
        Sel(r.nama, tebal: true),
        Sel(r.mobil.isEmpty ? '-' : r.mobil),
        if (_tampilan == _Tampilan.perjelas) _selMerk(r),
        for (final t in _kolomToko)
          Sel(angka(r.stokToko[t.id] ?? 0),
              tebal: t.id == _tokoIni,
              warna: (r.stokToko[t.id] ?? 0) == 0 ? AppColors.error : (t.id == _tokoIni ? AppColors.accent : null)),
        Sel(angka(r.stokToko.values.fold(0, (a, b) => a + b)), tebal: true),
        TombolAksi(onBuka: () => _aksi(r, 'buka')),
      ];

  List<Widget> _selBiasa(KatalogRow r, int _) => [
        Sel(r.nama, tebal: true),
        Sel(r.mobil.isEmpty ? '-' : r.mobil),
        if (_tampilan == _Tampilan.perjelas) _selMerk(r),
        Sel(angka(r.totalStok)),
        Sel(angka(r.stokIdeal)),
        BadgePersen(r.persenKosong),
        if (_tampilan == _Tampilan.ringkas) Sel('${r.jumlahMerk}'),
        Sel(r.rak.isEmpty ? '-' : r.rak),
        Sel(r.barcode),
        if (_nilai) Sel(rupiah(r.totalNilai), tebal: true, warna: AppColors.accent),
        TombolAksi(
          onBuka: () => _aksi(r, 'buka'),
          onEdit: _tampilan == _Tampilan.ringkas ? () => _aksi(r, 'edit') : null,
          // Baris kelompok mewakili beberapa merk; hapus dilakukan per merk dari halaman Buka.
          onHapus: r.isKelompok || (_tampilan == _Tampilan.perjelas && r.produkMerkId == null)
              ? null
              : () => _aksi(r, 'hapus'),
        ),
      ];

  @override
  Widget build(BuildContext context) {
    ref.watch(tokoProvider); // saklar total nilai
    return AppScaffold(
      breadcrumb: const AppBreadcrumb(items: [
        BreadcrumbItem(label: 'Inventaris'),
        BreadcrumbItem(label: 'Master Katalog'),
        BreadcrumbItem(label: 'Katalog Produk'),
      ]),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Expanded(child: KatalogTabs(aktif: 0)),
              const SizedBox(width: 16),
              IconButton(
                tooltip: 'Download template Excel untuk import',
                onPressed: _template,
                icon: const Icon(Icons.description_outlined, size: 20),
              ),
              const SizedBox(width: 4),
              OutlinedButton.icon(
                onPressed: _import,
                icon: const Icon(Icons.file_upload_outlined, size: 18),
                label: const Text('Import Excel'),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                onPressed: _rows.isEmpty ? null : _export,
                icon: const Icon(Icons.file_download_outlined, size: 18),
                label: const Text('Export Excel'),
                style: FilledButton.styleFrom(backgroundColor: const Color(0xFF15803D)),
              ),
            ],
          ),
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
                        const Text('Pilih tampilan', style: TextStyle(fontSize: 13, color: AppColors.textSecondary)),
                        const SizedBox(width: 10),
                        SegmentedButton<_Tampilan>(
                          showSelectedIcon: false,
                          segments: const [
                            ButtonSegment(value: _Tampilan.ringkas, label: Text('Ringkas')),
                            ButtonSegment(value: _Tampilan.perjelas, label: Text('Perjelas')),
                          ],
                          selected: {_tampilan},
                          onSelectionChanged: (s) {
                            setState(() {
                              _tampilan = s.first;
                              _halaman = 0;
                            });
                            _muat();
                          },
                        ),
                        const SizedBox(width: 10),
                        // Stok per lokasi: pusat + semua cabang satu regional berdampingan.
                        FilterChip(
                          avatar: const Icon(Icons.store_mall_directory_outlined, size: 16),
                          label: const Text('Stok per toko'),
                          selected: _perToko,
                          onSelected: (v) {
                            setState(() => _perToko = v);
                            _muat();
                          },
                        ),
                        const SizedBox(width: 16),
                        KotakCari(
                          hint: 'Cari nama, mobil, merk, barcode, SKU...',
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
                        if (_tampilan == _Tampilan.ringkas)
                          FilledButton.icon(
                            onPressed: _tambahProduk,
                            icon: const Icon(Icons.add, size: 18),
                            label: const Text('Tambah Produk'),
                          ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: _error != null
                        ? MuatGagal(error: _error!, onUlang: _muat)
                        : _loading && _rows.isEmpty
                            ? const Memuat()
                            : AppTable<KatalogRow>(
                                kolom: _kolom,
                                rows: Paginasi.potong(_rows, _perHalaman, _halaman),
                                sel: _sel,
                                onTapRow: (r, _) => _aksi(r, 'buka'),
                                kosong: _q.isEmpty ? 'Belum ada produk.' : 'Tidak ada produk yang cocok',
                              ),
                  ),
                  _Footer(
                    ringkasan: _ringkasan,
                    tampilNilai: _nilai,
                    paginasi: Paginasi(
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

class _Footer extends StatelessWidget {
  final Ringkasan ringkasan;
  final Widget paginasi;
  final bool tampilNilai;

  const _Footer({required this.ringkasan, required this.paginasi, this.tampilNilai = true});

  @override
  Widget build(BuildContext context) {
    const label = TextStyle(fontSize: 13, color: AppColors.textSecondary);
    const nilai = TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.textPrimary);
    Widget item(String l, String v, {Color? warna}) => Text.rich(TextSpan(style: label, children: [
          TextSpan(text: '$l: '),
          TextSpan(text: v, style: warna == null ? nilai : nilai.copyWith(color: warna)),
        ]));
    const pemisah = Padding(padding: EdgeInsets.symmetric(horizontal: 16), child: Text('|', style: label));
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: const BoxDecoration(
        color: AppColors.accentLight,
        border: Border(top: BorderSide(color: AppColors.border)),
      ),
      child: Row(
        children: [
          paginasi,
          const Spacer(),
          item('Total Item', angka(ringkasan.totalItem)),
          pemisah,
          item('Total jumlah barang', angka(ringkasan.totalBarang)),
          if (tampilNilai) ...[
            pemisah,
            item('Total Nilai Produk', rupiah(ringkasan.totalNilai), warna: AppColors.accent),
          ],
        ],
      ),
    );
  }
}
