import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../providers/auth_provider.dart';
import '../services/api_service.dart';
import '../util/perangkat.dart';
import '../theme/app_theme.dart';
import '../util/export_excel.dart';
import '../util/format.dart';
import '../widgets/app_table.dart';
import '../widgets/dialogs.dart';
import '../widgets/widgets.dart';
import 'dialog_katalog.dart';
import 'gabung_katalog.dart';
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

  /// Baris yang dicentang untuk dihapus / digabung sekaligus (kunci = [_kunci]). Selalu bagian dari hasil yang sedang tampil:
  /// barang yang tersaring pencarian ikut lepas, supaya tidak ada yang terhapus tanpa terlihat.
  final Map<String, KatalogRow> _dipilih = {};

  /// Sedang menghapus: (selesai, jumlah).
  (int, int)? _menghapus;
  bool _menggabung = false;

  bool get _sibuk => _menghapus != null || _menggabung;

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
        final ada = _perKunci(_rows);
        _dipilih.removeWhere((k, _) => !ada.containsKey(k));
        _dipilih.updateAll((k, _) => ada[k]!);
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

  /// Tombol Import Excel mati sejak ditekan sampai importnya selesai / dibatalkan.
  bool _mengimport = false;

  Future<void> _import() async {
    if (_mengimport) return;
    setState(() => _mengimport = true);
    try {
      if (await importKatalog(context, ref.read(apiServiceProvider)) && mounted) {
        tampilkanInfo(context, 'Import selesai, stok sudah masuk');
        _muat();
      }
    } finally {
      if (mounted) setState(() => _mengimport = false);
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

  /// Id yang dihapus kalau baris ini dicentang; null = tidak bisa dihapus dari sini. Baris kelompok mewakili beberapa
  /// merk; hapus dilakukan per merk dari halaman Buka.
  String? _kunci(KatalogRow r) => switch (_tampilan) {
        _Tampilan.ringkas => r.produkId,
        _Tampilan.perjelas => r.isKelompok ? null : r.produkMerkId,
      };

  Map<String, KatalogRow> _perKunci(List<KatalogRow> rows) => {
        for (final r in rows)
          if (_kunci(r) case final k?) k: r,
      };

  List<KatalogRow> get _barisHalaman => Paginasi.potong(_rows, _perHalaman, _halaman);

  void _centang(KatalogRow r) {
    final k = _kunci(r);
    if (k == null || _sibuk) return;
    setState(() => _dipilih.remove(k) == null ? _dipilih[k] = r : null);
  }

  /// Centang di judul kolom: semua baris di halaman ini saja.
  void _centangHalaman() {
    if (_sibuk) return;
    final halaman = _perKunci(_barisHalaman);
    setState(() =>
        halaman.keys.every(_dipilih.containsKey) ? halaman.keys.forEach(_dipilih.remove) : _dipilih.addAll(halaman));
  }

  Kolom get _kolomCentang {
    final kunci = _perKunci(_barisHalaman).keys;
    final n = kunci.where(_dipilih.containsKey).length;
    return Kolom('',
        lebar: 48,
        judul: CentangSel(
          nilai: n == 0 ? false : (n == kunci.length ? true : null),
          onTap: kunci.isEmpty || _sibuk ? null : _centangHalaman,
        ));
  }

  Future<void> _hapusDipilih() async {
    if (_sibuk || _dipilih.isEmpty) return;
    final perjelas = _tampilan == _Tampilan.perjelas;
    final hapus = Map.of(_dipilih);
    String teks(KatalogRow r) =>
        '${[r.nama, if (r.mobil.isNotEmpty) r.mobil, if (perjelas) r.merk].join(' · ')} (stok ${angka(r.totalStok)})';
    const maks = 8;
    final ok = await konfirmasiHapus(context,
        judul: 'Hapus ${hapus.length} ${perjelas ? 'merk' : 'produk'} yang dicentang?',
        pesan: '${hapus.values.take(maks).map((r) => '• ${teks(r)}').join('\n')}'
            '${hapus.length > maks ? '\n…dan ${hapus.length - maks} lainnya' : ''}\n\n'
            '${perjelas ? 'Semua stoknya' : 'Semua merk dan stoknya'} ikut terhapus. '
            'Bisa dikembalikan dari Recycle Bin.');
    if (!ok || !mounted) return;
    final api = ref.read(apiServiceProvider);
    var selesai = 0;
    final gagal = <String>[];
    setState(() => _menghapus = (0, hapus.length));
    for (final MapEntry(key: id, value: r) in hapus.entries) {
      try {
        await api.delete(perjelas ? '/produk-merk/$id' : '/produk/$id');
        selesai++;
        _dipilih.remove(id);
      } on ApiException catch (e) {
        gagal.add('${r.nama}: ${e.message}');
        if (e.status == null) break; // koneksi putus: sisanya pasti gagal juga
      }
      if (!mounted) return;
      setState(() => _menghapus = (selesai + gagal.length, hapus.length));
    }
    if (!mounted) return;
    setState(() => _menghapus = null);
    final sisa = hapus.length - selesai;
    if (sisa == 0) {
      tampilkanInfo(context, '$selesai barang dihapus');
    } else {
      tampilkanError(context, '$selesai barang dihapus, $sisa belum terhapus. ${gagal.first}');
    }
    await _muat();
  }

  /// Barang yang tercatat dobel dijadikan satu (tampilan Ringkas saja: yang digabung barangnya, bukan merk-nya).
  Future<void> _gabungDipilih() async {
    if (_sibuk || _dipilih.length < 2) return;
    final barang = _dipilih.values.toList();
    final tujuan = await dialogGabung(context, barang);
    if (tujuan == null || !mounted || _sibuk) return;
    setState(() => _menggabung = true);
    try {
      await ref.read(apiServiceProvider).post('/produk/$tujuan/gabung', {
        'produk': [
          for (final r in barang)
            if (r.produkId != tujuan) r.produkId,
        ],
      });
      if (!mounted) return;
      setState(_dipilih.clear);
      tampilkanInfo(context, '${barang.length} barang sudah jadi satu');
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    } finally {
      if (mounted) setState(() => _menggabung = false);
    }
    if (mounted) await _muat();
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
        _kolomCentang,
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
        // Baris yang tidak bisa dihapus dari sini (kelompok) tanpa kotak centang.
        _kunci(r) == null
            ? const SizedBox()
            : CentangSel(
                nilai: _dipilih.containsKey(_kunci(r)),
                onTap: _sibuk ? null : () => _centang(r),
              ),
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
        BreadcrumbItem(label: 'Daftar Produk'),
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
                onPressed: _mengimport ? null : _import,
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
                            if (_sibuk) return;
                            setState(() {
                              _tampilan = s.first;
                              _dipilih.clear();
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
                            if (_sibuk) return;
                            setState(() {
                              _perToko = v;
                              _dipilih.clear();
                            });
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
                                rows: _barisHalaman,
                                sel: _sel,
                                onTapRow: (r, _) => _aksi(r, 'buka'),
                                warnaBaris: (r) => _dipilih.containsKey(_kunci(r)) ? AppColors.accentLight : null,
                                kosong: _q.isEmpty ? 'Belum ada produk.' : 'Tidak ada produk yang cocok',
                              ),
                  ),
                  if (_dipilih.isNotEmpty || _menghapus != null)
                    _BarPilihan(
                      jumlah: _dipilih.length,
                      menghapus: _menghapus,
                      onLepas: () => setState(_dipilih.clear),
                      onHapus: _hapusDipilih,
                      menggabung: _menggabung,
                      onGabung: _tampilan == _Tampilan.ringkas && _dipilih.length > 1 ? _gabungDipilih : null,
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

/// Bar di bawah tabel saat ada barang dicentang: jumlah, batal pilih, gabungkan, hapus sekaligus.
class _BarPilihan extends StatelessWidget {
  final int jumlah;
  final (int, int)? menghapus;
  final bool menggabung;
  final VoidCallback onLepas, onHapus;

  /// null = tidak bisa digabung (kurang dari 2 barang / tampilan Perjelas), tombolnya disembunyikan.
  final VoidCallback? onGabung;

  const _BarPilihan({
    required this.jumlah,
    required this.menghapus,
    required this.menggabung,
    required this.onLepas,
    required this.onHapus,
    required this.onGabung,
  });

  @override
  Widget build(BuildContext context) {
    final m = menghapus;
    final sibuk = m != null || menggabung;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: const BoxDecoration(
        color: AppColors.surface,
        border: Border(top: BorderSide(color: AppColors.border)),
      ),
      child: Row(
        children: [
          Text(
              menggabung
                  ? 'Menggabungkan $jumlah barang...'
                  : m == null
                      ? '$jumlah barang dicentang'
                      : 'Menghapus ${m.$1} dari ${m.$2}...',
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
          const SizedBox(width: 8),
          if (!sibuk) TextButton(onPressed: onLepas, child: const Text('Batal pilih')),
          const Spacer(),
          if (onGabung != null) ...[
            OutlinedButton.icon(
              onPressed: sibuk ? null : onGabung,
              icon: const Icon(Icons.merge, size: 18),
              label: Text('Gabungkan ($jumlah)'),
            ),
            const SizedBox(width: 8),
          ],
          FilledButton.icon(
            onPressed: sibuk ? null : onHapus,
            icon: const Icon(Icons.delete_outline, size: 18),
            label: Text('Hapus ($jumlah)'),
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFDC2626)),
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
