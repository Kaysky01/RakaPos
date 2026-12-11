import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../katalog/models.dart';
import '../katalog/ui.dart';
import '../providers/auth_provider.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../util/format.dart';
import '../widgets/app_table.dart';
import '../widgets/dialogs.dart';

/// Halaman Semua Toko (khusus pemilik): data seluruh toko pusat & cabang dalam satu layar —
/// ringkasan keuangan & stok per toko, stok barang per lokasi, dan kiriman antar toko.
class SemuaTokoScreen extends ConsumerStatefulWidget {
  const SemuaTokoScreen({super.key});

  @override
  ConsumerState<SemuaTokoScreen> createState() => _SemuaTokoScreenState();
}

DateTime _hari(DateTime d) => DateTime(d.year, d.month, d.day);

class _SemuaTokoScreenState extends ConsumerState<SemuaTokoScreen> with SingleTickerProviderStateMixin {
  late final _tab = TabController(length: 3, vsync: this);
  DateTimeRange _rentang = DateTimeRange(start: _hari(DateTime.now()), end: _hari(DateTime.now()));
  String _preset = 'hari';
  String? _regional; // null = semua regional

  Map<String, dynamic>? _data;
  List<Map<String, dynamic>> _regionalList = const [];
  bool _loading = true;
  Object? _error;

  ApiService get _api => ref.read(apiServiceProvider);

  @override
  void initState() {
    super.initState();
    _muat();
  }

  @override
  void dispose() {
    _tab.dispose();
    super.dispose();
  }

  Future<void> _muat() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final d = await _api.get('/semua-toko/ringkasan', query: {
        'dari': isoTanggal(_rentang.start),
        'sampai': isoTanggal(_rentang.end),
        'regional': _regional,
      }) as Map<String, dynamic>;
      if (!mounted) return;
      setState(() {
        _data = d;
        _regionalList = (d['regional'] as List).cast<Map<String, dynamic>>();
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _pakaiPreset(String p) {
    final now = _hari(DateTime.now());
    _preset = p;
    _rentang = switch (p) {
      '7hari' => DateTimeRange(start: now.subtract(const Duration(days: 6)), end: now),
      'bulan' => DateTimeRange(start: DateTime(now.year, now.month, 1), end: now),
      'bulanlalu' => DateTimeRange(start: DateTime(now.year, now.month - 1, 1), end: DateTime(now.year, now.month, 0)),
      _ => DateTimeRange(start: now, end: now),
    };
    _muat();
  }

  Future<void> _pilihTanggal() async {
    final r = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
      initialDateRange: _rentang,
    );
    if (r == null) return;
    _preset = '';
    _rentang = DateTimeRange(start: _hari(r.start), end: _hari(r.end));
    _muat();
  }

  /// Pindah ke toko itu lalu buka laporannya.
  Future<void> _bukaToko(Map<String, dynamic> t) async {
    // Router diambil dulu: setelah pindah toko halaman ini dibuang (isi halaman dikunci per toko).
    final router = GoRouter.of(context);
    try {
      await ref.read(authProvider.notifier).gantiToko(t['id'] as String);
      router.go('/laporan');
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    }
  }

  String get _labelPeriode {
    final r = _rentang;
    return r.start == r.end ? tanggal(r.start) : '${tanggal(r.start)} – ${tanggal(r.end)}';
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    final toko = d == null ? const <Map<String, dynamic>>[] : (d['toko'] as List).cast<Map<String, dynamic>>();
    final total = d?['total'] as Map<String, dynamic>? ?? const {};
    final pusat = toko.where((t) => t['tipe'] != 'cabang').length;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Text('Semua Toko',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
              const SizedBox(width: 12),
              if (d != null)
                Text('$pusat pusat · ${toko.length - pusat} cabang · ${_regionalList.length} regional',
                    style: const TextStyle(fontSize: 13, color: AppColors.textSecondary)),
              const Spacer(),
              if (_loading && d != null)
                const Padding(
                  padding: EdgeInsets.only(right: 10),
                  child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                ),
              IconButton(tooltip: 'Muat ulang', onPressed: _muat, icon: const Icon(Icons.refresh)),
            ],
          ),
          const SizedBox(height: 10),
          _barFilter(),
          const SizedBox(height: 14),
          if (_error != null)
            Expanded(child: Center(child: TextButton(onPressed: _muat, child: Text('$_error  ·  Coba lagi'))))
          else if (d == null)
            const Expanded(child: Center(child: CircularProgressIndicator()))
          else ...[
            _KartuAngka(total: total, periode: _labelPeriode),
            const SizedBox(height: 14),
            Align(
              alignment: Alignment.centerLeft,
              child: TabBar(
                controller: _tab,
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                labelStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                tabs: [
                  const Tab(text: 'Per Toko'),
                  const Tab(text: 'Stok Barang'),
                  Tab(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text('Kiriman Antar Toko'),
                        if (((total['kirim_masuk'] as num?) ?? 0) > 0) ...[
                          const SizedBox(width: 6),
                          _Angka('${total['kirim_masuk']}'),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Expanded(
              child: TabBarView(
                controller: _tab,
                children: [
                  _TabPerToko(toko: toko, total: total, onBuka: _bukaToko),
                  _TabStok(regional: _regionalList, regionalAwal: _regional),
                  const _TabKiriman(),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _barFilter() {
    Widget preset(String kode, String label) => Padding(
          padding: const EdgeInsets.only(right: 6),
          child: ChoiceChip(
            label: Text(label),
            selected: _preset == kode,
            onSelected: (_) => _pakaiPreset(kode),
          ),
        );
    return Row(
      children: [
        preset('hari', 'Hari ini'),
        preset('7hari', '7 hari'),
        preset('bulan', 'Bulan ini'),
        preset('bulanlalu', 'Bulan lalu'),
        const SizedBox(width: 4),
        OutlinedButton.icon(
          onPressed: _pilihTanggal,
          icon: const Icon(Icons.calendar_today_outlined, size: 16),
          label: Text(_labelPeriode),
        ),
        const SizedBox(width: 16),
        const Text('Regional', style: TextStyle(fontSize: 13, color: AppColors.textSecondary)),
        const SizedBox(width: 8),
        SizedBox(
          width: 240,
          child: DropdownButtonFormField<String?>(
            initialValue: _regional,
            isDense: true,
            isExpanded: true,
            items: [
              const DropdownMenuItem<String?>(value: null, child: Text('Semua regional')),
              for (final r in _regionalList)
                DropdownMenuItem<String?>(value: r['id'] as String, child: Text('${r['nama']}')),
            ],
            onChanged: (v) {
              _regional = v;
              _muat();
            },
          ),
        ),
      ],
    );
  }
}

class _Angka extends StatelessWidget {
  final String teks;

  const _Angka(this.teks);

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
        decoration: BoxDecoration(color: const Color(0xFFB45309), borderRadius: BorderRadius.circular(10)),
        child: Text(teks, style: const TextStyle(fontSize: 11.5, color: Colors.white, fontWeight: FontWeight.w700)),
      );
}

/// Enam angka utama gabungan. Yang bertanda "sekarang" adalah posisi saat ini, sisanya untuk periode terpilih.
class _KartuAngka extends StatelessWidget {
  final Map<String, dynamic> total;
  final String periode;

  const _KartuAngka({required this.total, required this.periode});

  int _n(String k) => (total[k] as num?)?.toInt() ?? 0;

  @override
  Widget build(BuildContext context) {
    final kartu = [
      ('Pendapatan', rupiah(_n('pendapatan')), '${angka(_n('jumlah_nota'))} nota · $periode', AppColors.accent, null),
      (
        'Laba Bersih',
        rupiah(_n('laba_bersih')),
        'Laba kotor ${rupiah(_n('laba_kotor'))}',
        _n('laba_bersih') < 0 ? AppColors.error : AppColors.success,
        null
      ),
      ('Saldo Kas', rupiah(_n('saldo_kas')), 'Cash + rekening, sekarang', AppColors.textPrimary, null),
      (
        'Nilai Stok',
        rupiah(_n('nilai_stok')),
        '${angka(_n('stok_pcs'))} barang, sekarang',
        AppColors.textPrimary,
        null
      ),
      ('Bon Customer', rupiah(_n('piutang_bon')), 'Penjualan bon periode ini', const Color(0xFFB45309), null),
      ('Hutang ke Sales', rupiah(_n('hutang_sales')), 'Nota sales belum lunas, sekarang', AppColors.error, null),
    ];
    return Row(
      children: [
        for (final (i, k) in kartu.indexed) ...[
          if (i > 0) const SizedBox(width: 10),
          Expanded(
            child: Container(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppColors.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(k.$1,
                      style:
                          const TextStyle(fontSize: 12.5, color: AppColors.textSecondary, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(k.$2,
                        style: TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w800,
                            color: k.$4,
                            fontFeatures: const [FontFeature.tabularFigures()])),
                  ),
                  const SizedBox(height: 4),
                  Text(k.$3,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted)),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

// ---------------------------------------------------------------- Per toko

class _TabPerToko extends StatelessWidget {
  final List<Map<String, dynamic>> toko;
  final Map<String, dynamic> total;
  final void Function(Map<String, dynamic>) onBuka;

  const _TabPerToko({required this.toko, required this.total, required this.onBuka});

  @override
  Widget build(BuildContext context) {
    final rows = [
      ...toko,
      if (toko.length > 1) {...total, 'nama': 'Total semua toko', '_total': true}
    ];
    int n(Map<String, dynamic> m, String k) => (m[k] as num?)?.toInt() ?? 0;
    Widget uang(Map<String, dynamic> m, String k, {bool tanda = false, Color? warna}) {
      final v = n(m, k);
      return Sel(rupiah(v),
          tebal: m['_total'] == true || tanda,
          warna: tanda ? (v < 0 ? AppColors.error : AppColors.success) : (v == 0 ? AppColors.textMuted : warna));
    }

    return Panel(
      child: AppTable<Map<String, dynamic>>(
        kosong: 'Belum ada toko',
        warnaBaris: (m) => m['_total'] == true ? AppColors.accentLight : null,
        kolom: const [
          Kolom('Toko', flex: 4),
          Kolom('Pendapatan', flex: 3, align: TextAlign.right),
          Kolom('Laba bersih', flex: 3, align: TextAlign.right),
          Kolom('Nota', flex: 1, align: TextAlign.right),
          Kolom('Saldo kas', flex: 3, align: TextAlign.right),
          Kolom('Nilai stok', flex: 3, align: TextAlign.right),
          Kolom('Stok (pcs)', flex: 2, align: TextAlign.right),
          Kolom('Bon customer', flex: 3, align: TextAlign.right),
          Kolom('Hutang sales', flex: 3, align: TextAlign.right),
          Kolom('Kiriman masuk', flex: 2, align: TextAlign.center),
          Kolom('', flex: 2, align: TextAlign.center),
        ],
        rows: rows,
        sel: (m, _) {
          final tot = m['_total'] == true;
          return [
            tot
                ? Sel('${m['nama']}', tebal: true)
                : Padding(
                    padding: EdgeInsets.only(left: m['tipe'] == 'cabang' ? 18 : 0),
                    child: Row(
                      children: [
                        Icon(m['tipe'] == 'cabang' ? Icons.subdirectory_arrow_right : Icons.storefront,
                            size: 16, color: AppColors.accent),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text('${m['nama']}',
                                  overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
                              Text(m['tipe'] == 'cabang' ? 'Cabang' : 'Pusat · ${m['kelompok']}',
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted)),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
            uang(m, 'pendapatan'),
            uang(m, 'laba_bersih', tanda: true),
            Sel(angka(n(m, 'jumlah_nota')), tebal: tot),
            uang(m, 'saldo_kas'),
            uang(m, 'nilai_stok'),
            Sel(angka(n(m, 'stok_pcs')), tebal: tot),
            uang(m, 'piutang_bon', warna: const Color(0xFFB45309)),
            uang(m, 'hutang_sales', warna: AppColors.error),
            Center(child: n(m, 'kirim_masuk') > 0 ? _Angka('${n(m, 'kirim_masuk')}') : const Text('-')),
            tot ? const SizedBox.shrink() : TextButton(onPressed: () => onBuka(m), child: const Text('Buka toko')),
          ];
        },
      ),
    );
  }
}

// ---------------------------------------------------------------- Stok

class _TabStok extends ConsumerStatefulWidget {
  final List<Map<String, dynamic>> regional;
  final String? regionalAwal;

  const _TabStok({required this.regional, this.regionalAwal});

  @override
  ConsumerState<_TabStok> createState() => _TabStokState();
}

class _TabStokState extends ConsumerState<_TabStok> with AutomaticKeepAliveClientMixin {
  String? _pusat;
  bool _perjelas = false;
  bool _kosongSaja = false;
  String _q = '';
  List<KatalogRow> _rows = const [];
  List<({String id, String nama, String tipe})> _toko = const [];
  bool _loading = false;
  Object? _error;
  int _halaman = 0;
  int _perHalaman = 50;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    final awal =
        widget.regional.where((r) => r['id'] == widget.regionalAwal).firstOrNull ?? widget.regional.firstOrNull;
    final p = awal?['pusat_id'] as String?;
    _pusat = (p == null || p.isEmpty) ? null : p;
    if (_pusat != null) _muat();
  }

  Future<void> _muat() async {
    if (_pusat == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final d = await ref.read(apiServiceProvider).get('/semua-toko/stok', query: {
        'pusat': _pusat,
        'q': _q,
        'tampilan': _perjelas ? 'perjelas' : 'ringkas',
      }) as Map<String, dynamic>;
      if (!mounted) return;
      setState(() {
        _rows = [for (final r in (d['rows'] as List).cast<Map<String, dynamic>>()) KatalogRow.fromJson(r)];
        _toko = [
          for (final t in (d['toko'] as List? ?? const []).cast<Map<String, dynamic>>())
            (id: t['id'] as String, nama: t['nama'] as String, tipe: t['tipe'] as String),
        ];
        _halaman = 0;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final tampil = _kosongSaja ? _rows.where((r) => _toko.any((t) => (r.stokToko[t.id] ?? 0) == 0)).toList() : _rows;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            SizedBox(
              width: 240,
              child: DropdownButtonFormField<String>(
                initialValue: _pusat,
                isDense: true,
                isExpanded: true,
                hint: const Text('Pilih regional'),
                items: [
                  for (final r in widget.regional)
                    if ('${r['pusat_id']}'.isNotEmpty)
                      DropdownMenuItem(value: r['pusat_id'] as String, child: Text('${r['nama']}')),
                ],
                onChanged: (v) {
                  _pusat = v;
                  _muat();
                },
              ),
            ),
            const SizedBox(width: 10),
            SegmentedButton<bool>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: false, label: Text('Per produk')),
                ButtonSegment(value: true, label: Text('Per merk')),
              ],
              selected: {_perjelas},
              onSelectionChanged: (s) {
                _perjelas = s.first;
                _muat();
              },
            ),
            const SizedBox(width: 10),
            KotakCari(
              hint: 'Cari nama, mobil, merk, barcode...',
              lebar: 320,
              onCari: (q) {
                _q = q;
                _muat();
              },
            ),
            const SizedBox(width: 10),
            FilterChip(
              label: const Text('Ada toko yang kosong'),
              selected: _kosongSaja,
              onSelected: (v) => setState(() {
                _kosongSaja = v;
                _halaman = 0;
              }),
            ),
            if (_loading) ...[
              const SizedBox(width: 12),
              const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
            ],
          ],
        ),
        const SizedBox(height: 10),
        Expanded(
          child: Panel(
            child: Column(
              children: [
                Expanded(
                  child: _error != null
                      ? Center(child: TextButton(onPressed: _muat, child: Text('$_error  ·  Coba lagi')))
                      : _pusat == null
                          ? const Center(child: Text('Belum ada regional dengan toko pusat aktif'))
                          : AppTable<KatalogRow>(
                              kolom: [
                                const Kolom('Nama', flex: 4),
                                const Kolom('Mobil', flex: 3),
                                if (_perjelas) const Kolom('Merk', flex: 2),
                                for (final t in _toko) Kolom(t.nama, flex: 2, align: TextAlign.right),
                                const Kolom('Total', flex: 2, align: TextAlign.right),
                                const Kolom('Nilai (modal)', flex: 3, align: TextAlign.right),
                              ],
                              rows: Paginasi.potong(tampil, _perHalaman, _halaman),
                              kosong: _loading ? 'Memuat...' : 'Tidak ada barang',
                              sel: (r, _) => [
                                Sel(r.nama, tebal: true),
                                Sel(r.mobil.isEmpty ? '-' : r.mobil),
                                if (_perjelas) Sel(r.merk.isEmpty ? '-' : r.merk),
                                for (final t in _toko)
                                  Sel(angka(r.stokToko[t.id] ?? 0),
                                      warna: (r.stokToko[t.id] ?? 0) == 0 ? AppColors.error : null,
                                      tebal: (r.stokToko[t.id] ?? 0) == 0),
                                Sel(angka(r.totalStok), tebal: true),
                                Sel(rupiah(r.totalNilai)),
                              ],
                            ),
                ),
                Paginasi(
                  total: tampil.length,
                  perHalaman: _perHalaman,
                  halaman: _halaman,
                  onPerHalaman: (v) => setState(() {
                    _perHalaman = v;
                    _halaman = 0;
                  }),
                  onHalaman: (v) => setState(() => _halaman = v),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------- Kiriman

class _TabKiriman extends ConsumerStatefulWidget {
  const _TabKiriman();

  @override
  ConsumerState<_TabKiriman> createState() => _TabKirimanState();
}

class _TabKirimanState extends ConsumerState<_TabKiriman> with AutomaticKeepAliveClientMixin {
  List<Map<String, dynamic>> _list = const [];
  bool _loading = true;
  Object? _error;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _muat();
  }

  Future<void> _muat() async {
    try {
      final d = await ref.read(apiServiceProvider).get('/semua-toko/kiriman') as List;
      if (mounted) setState(() => _list = d.cast<Map<String, dynamic>>());
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (_error != null) return Center(child: TextButton(onPressed: _muat, child: Text('$_error  ·  Coba lagi')));
    if (_loading) return const Center(child: CircularProgressIndicator());
    return Panel(
      child: AppTable<Map<String, dynamic>>(
        kosong: 'Belum ada kiriman antar toko',
        kolom: const [
          Kolom('No Kirim', flex: 3),
          Kolom('Tanggal', flex: 3),
          Kolom('Dari → Ke', flex: 5),
          Kolom('Jenis', flex: 1, align: TextAlign.center),
          Kolom('Kirim / Terima', flex: 2, align: TextAlign.center),
          Kolom('Nilai modal', flex: 3, align: TextAlign.right),
          Kolom('Status', flex: 3, align: TextAlign.center),
        ],
        rows: _list,
        sel: (k, _) {
          final status = k['status'] as String;
          final kurang = status == 'diterima' && k['jumlah_kirim'] != k['jumlah_terima'];
          final (teks, warna) = switch (status) {
            'dikirim' => ('Dalam perjalanan', const Color(0xFFB45309)),
            'diterima' when kurang => ('Diterima (kurang)', AppColors.error),
            'diterima' => ('Diterima', AppColors.success),
            _ => ('Dibatalkan', AppColors.textMuted),
          };
          return [
            Sel('${k['no_kirim']}', tebal: true),
            Sel('${k['tanggal']}'),
            Sel('${k['dari']}  →  ${k['ke']}'),
            Sel('${k['jumlah_jenis']}'),
            Sel(status == 'diterima' ? '${k['jumlah_kirim']} / ${k['jumlah_terima']}' : '${k['jumlah_kirim']}'),
            Sel(rupiah((k['nilai_modal'] as num).toInt())),
            Center(child: Text(teks, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, color: warna))),
          ];
        },
      ),
    );
  }
}
