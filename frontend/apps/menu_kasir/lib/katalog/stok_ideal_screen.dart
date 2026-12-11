import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../providers/auth_provider.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../util/export_excel.dart';
import '../util/format.dart';
import '../widgets/dialogs.dart';
import '../widgets/widgets.dart';
import 'models.dart';
import 'ui.dart';

enum _Urut { defisit, nama, ideal }

const _labelUrut = {
  _Urut.defisit: 'Defisit terbanyak',
  _Urut.nama: 'Nama produk A–Z',
  _Urut.ideal: 'Stok ideal terbesar',
};

const _hijau = Color(0xFF15803D);
const _merah = Color(0xFFDC2626);
const _oranye = Color(0xFFEA580C);

class StokIdealScreen extends ConsumerStatefulWidget {
  const StokIdealScreen({super.key});

  @override
  ConsumerState<StokIdealScreen> createState() => _StokIdealScreenState();
}

class _StokIdealScreenState extends ConsumerState<StokIdealScreen> {
  List<StokIdealRow> _rows = const [];
  final Map<String, int> _ubahan = {};
  final Map<String, int> _ubahanMin = {};

  int get _jumlahUbahan => {..._ubahan.keys, ..._ubahanMin.keys}.length;
  Object? _error;
  bool _loading = true;
  bool _menyimpan = false;
  String _q = '';
  _Urut _urut = _Urut.defisit;
  int _perHalaman = 10;
  int _halaman = 0;

  String _kunci(StokIdealRow r) => '${r.jenis}:${r.id}';

  /// Stok ideal (setelah diubah) di bawah minimal. Yang otomatis & stok idealnya tidak diubah dibiarkan:
  /// server langsung menaikkannya ke minimal.
  bool _dibawahMinimal(StokIdealRow r) {
    final k = _kunci(r);
    final ideal = _ubahan[k] ?? r.stokIdeal;
    final minimal = _ubahanMin[k] ?? r.stokIdealMinimal;
    return ideal < minimal && !(r.otomatis && _ubahan[k] == null);
  }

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
      final data = await ref.read(apiServiceProvider).get('/stok-ideal', query: {'q': _q});
      if (!mounted) return;
      setState(() {
        _rows = (data as List? ?? const []).map((e) => StokIdealRow.fromJson(e as Map<String, dynamic>)).toList();
        _ubahan.clear();
        _ubahanMin.clear();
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

  Future<void> _simpanSemua() async {
    if (_jumlahUbahan == 0) return;
    final salah = _rows.where(_dibawahMinimal).toList();
    if (salah.isNotEmpty) {
      tampilkanError(context,
          'Stok ideal tidak boleh di bawah stok ideal minimal: ${salah.map((r) => '${r.produk} ${r.merk}').take(3).join(', ')}');
      return;
    }
    setState(() => _menyimpan = true);
    final api = ref.read(apiServiceProvider);
    final jumlah = _jumlahUbahan;
    var gagal = 0;
    for (final r in _rows) {
      final nilai = _ubahan[_kunci(r)];
      final minimal = _ubahanMin[_kunci(r)];
      if (nilai == null && minimal == null) continue;
      try {
        await api.put(r.isKelompok ? '/kelompok/${r.id}' : '/produk-merk/${r.id}', {
          if (nilai != null) 'stok_ideal': nilai,
          if (minimal != null) 'stok_ideal_minimal': minimal,
        });
      } on ApiException {
        gagal++;
      }
    }
    if (!mounted) return;
    setState(() => _menyimpan = false);
    gagal == 0
        ? tampilkanInfo(context, '$jumlah stok ideal disimpan')
        : tampilkanError(context, '$gagal dari $jumlah perubahan gagal disimpan');
    _muat();
  }

  Future<void> _settingOtomatis() async {
    final diperbarui = await showDialog<int>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _DialogOtomatis(api: ref.read(apiServiceProvider)),
    );
    if (diperbarui == null || !mounted) return;
    tampilkanInfo(context, '$diperbarui stok ideal diperbarui');
    _muat();
  }

  Future<void> _export() async {
    try {
      final path = await exportExcel(
        nama: 'Stok Ideal',
        header: [
          'Produk',
          'Barcode',
          'Rak',
          'Mobil',
          'Merk',
          'Stok Saat Ini',
          'Stok Ideal',
          'Stok Ideal Minimal',
          'Perlu Order'
        ],
        rows: [
          for (final r in _urut_(_rows))
            [r.produk, r.barcode, r.rak, r.mobil, r.merk, r.totalStok, r.stokIdeal, r.stokIdealMinimal, r.kurang],
        ],
      );
      if (mounted) tampilkanInfo(context, 'Tersimpan: $path');
    } catch (e) {
      if (mounted) tampilkanError(context, 'Gagal export: $e');
    }
  }

  List<StokIdealRow> _urut_(List<StokIdealRow> rows) {
    final list = [...rows];
    switch (_urut) {
      case _Urut.defisit:
        list.sort((a, b) {
          final c = b.kurang.compareTo(a.kurang);
          return c != 0 ? c : a.persenTerisi.compareTo(b.persenTerisi);
        });
      case _Urut.nama:
        list.sort((a, b) => '${a.produk} ${a.merk}'.toLowerCase().compareTo('${b.produk} ${b.merk}'.toLowerCase()));
      case _Urut.ideal:
        list.sort((a, b) => b.stokIdeal.compareTo(a.stokIdeal));
    }
    return list;
  }

  @override
  Widget build(BuildContext context) {
    return AppScaffold(
      breadcrumb: const AppBreadcrumb(items: [
        BreadcrumbItem(label: 'Inventaris'),
        BreadcrumbItem(label: 'Master Katalog'),
        BreadcrumbItem(label: 'Setting Stok Ideal'),
      ]),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PageHeader(
            title: 'Setting Stok Ideal',
            badge: 'Master Data & Barcode',
            action: Row(
              children: [
                FilledButton.icon(
                  onPressed: _settingOtomatis,
                  icon: const Icon(Icons.auto_fix_high, size: 18),
                  label: const Text('Setting Stok Ideal Otomatis'),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: _hijau),
                  onPressed: _rows.isEmpty ? null : _export,
                  icon: const Icon(Icons.file_download_outlined, size: 18),
                  label: const Text('Export Excel'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          _ringkasan(),
          const SizedBox(height: 16),
          const KatalogTabs(aktif: 2),
          const SizedBox(height: 16),
          Expanded(child: _panelTabel()),
        ],
      ),
    );
  }

  /// Satu kotak kecil "Total Stok Kosong": nilai (kurang × modal terakhir), persentase kosong, jumlah kurang.
  Widget _ringkasan() {
    var kurang = 0, ideal = 0, nilai = 0;
    for (final r in _rows) {
      kurang += r.kurang;
      ideal += r.stokIdeal;
      nilai += r.kurang * r.modal;
    }
    final persen = ideal == 0 ? 0 : (kurang * 100 / ideal).round();
    final warna = kurang == 0 ? AppColors.textPrimary : _merah;
    Widget item(String label, String isi) => Padding(
          padding: const EdgeInsets.only(left: 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(label, style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted)),
              Text(isi, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: warna)),
            ],
          ),
        );
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppColors.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('TOTAL STOK KOSONG',
                style: TextStyle(
                    fontSize: 12, letterSpacing: 0.6, fontWeight: FontWeight.w600, color: AppColors.textSecondary)),
            item('Nilai stok kosong', rupiah(nilai)),
            item('Persentase kosong', '$persen%'),
            item('Jumlah stok kurang', '${angka(kurang)} unit'),
          ],
        ),
      ),
    );
  }

  Widget _panelTabel() {
    final urut = _urut_(_rows);
    final total = urut.length;
    final per = _perHalaman == 0 ? (total == 0 ? 1 : total) : _perHalaman;
    final jumlahHalaman = total == 0 ? 1 : ((total - 1) ~/ per) + 1;
    final hal = _halaman.clamp(0, jumlahHalaman - 1);
    final awal = hal * per;
    final tampil = urut.skip(awal).take(per).toList();

    return Container(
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
                _Pilihan<_Urut>(
                  ikon: Icons.sort,
                  label: 'Urutkan',
                  nilai: _urut,
                  opsi: {for (final e in _labelUrut.entries) e.key: e.value},
                  onUbah: (v) => setState(() {
                    _urut = v;
                    _halaman = 0;
                  }),
                ),
                const SizedBox(width: 12),
                _Pilihan<int>(
                  label: 'Tampilkan',
                  nilai: _perHalaman,
                  opsi: const {10: '10 baris', 25: '25 baris', 50: '50 baris', 0: 'Semua'},
                  onUbah: (v) => setState(() {
                    _perHalaman = v;
                    _halaman = 0;
                  }),
                ),
                const Spacer(),
                KotakCari(
                  hint: 'Cari produk, mobil, merk...',
                  lebar: 320,
                  onCari: (q) {
                    _q = q;
                    _halaman = 0;
                    _muat();
                  },
                ),
                const SizedBox(width: 12),
                FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: _hijau),
                  onPressed: _jumlahUbahan == 0 || _menyimpan ? null : _simpanSemua,
                  icon: _menyimpan
                      ? const SizedBox(
                          width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : const Icon(Icons.save_outlined, size: 18),
                  label: Text(_jumlahUbahan == 0 ? 'Simpan Perubahan' : 'Simpan $_jumlahUbahan Perubahan'),
                ),
              ],
            ),
          ),
          const _HeaderTabel(),
          Expanded(
            child: _error != null
                ? MuatGagal(error: _error!, onUlang: _muat)
                : _loading && _rows.isEmpty
                    ? const Memuat()
                    : tampil.isEmpty
                        ? Center(
                            child: Text(
                              _q.isEmpty ? 'Belum ada merk di katalog' : 'Tidak ada hasil pencarian',
                              style: const TextStyle(color: AppColors.textMuted),
                            ),
                          )
                        : ListView.builder(
                            itemCount: tampil.length,
                            itemBuilder: (_, i) {
                              final r = tampil[i];
                              final k = _kunci(r);
                              return _BarisStokIdeal(
                                key: ValueKey('$k-${r.stokIdeal}-${r.stokIdealMinimal}'),
                                nomor: awal + i + 1,
                                row: r,
                                diubah: _ubahan[k],
                                diubahMin: _ubahanMin[k],
                                onUbah: (v) => setState(() {
                                  if (v == null || v == r.stokIdeal) {
                                    _ubahan.remove(k);
                                  } else {
                                    _ubahan[k] = v;
                                  }
                                }),
                                onUbahMin: (v) => setState(() {
                                  if (v == null || v == r.stokIdealMinimal) {
                                    _ubahanMin.remove(k);
                                  } else {
                                    _ubahanMin[k] = v;
                                  }
                                }),
                              );
                            },
                          ),
          ),
          _FooterTabel(
            rows: urut,
            awal: total == 0 ? 0 : awal + 1,
            akhir: awal + tampil.length,
            halaman: hal,
            jumlahHalaman: jumlahHalaman,
            onHalaman: (h) => setState(() => _halaman = h),
          ),
        ],
      ),
    );
  }
}

class _Pilihan<T> extends StatelessWidget {
  final IconData? ikon;
  final String label;
  final T nilai;
  final Map<T, String> opsi;
  final ValueChanged<T> onUbah;

  const _Pilihan({this.ikon, required this.label, required this.nilai, required this.opsi, required this.onUbah});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.only(left: 12, right: 4),
      decoration: BoxDecoration(color: AppColors.bg, borderRadius: BorderRadius.circular(8)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (ikon != null) ...[Icon(ikon, size: 18, color: AppColors.textSecondary), const SizedBox(width: 6)],
          Text('$label:', style: const TextStyle(fontSize: 13, color: AppColors.textSecondary)),
          const SizedBox(width: 8),
          DropdownButton<T>(
            value: nilai,
            underline: const SizedBox(),
            focusColor: Colors.transparent,
            style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
            items: [for (final e in opsi.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
            onChanged: (v) {
              if (v != null) onUbah(v);
            },
          ),
        ],
      ),
    );
  }
}

/// Tinggi baris keterangan di bawah kotak Stok Ideal (tanggal · otomatis).
const _tinggiKet = 16.0;

const _flex = [1, 6, 3, 3, 2, 2, 2, 2];

class _HeaderTabel extends StatelessWidget {
  const _HeaderTabel();

  @override
  Widget build(BuildContext context) {
    const s =
        TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, letterSpacing: 0.6, color: AppColors.textSecondary);
    const label = [
      'NO',
      'PRODUK / SPAREPART',
      'MOBIL',
      'MERK',
      'STOK SAAT INI',
      'STOK IDEAL',
      'STOK IDEAL MINIMAL',
      'PERLU ORDER'
    ];
    const align = [
      TextAlign.left,
      TextAlign.left,
      TextAlign.left,
      TextAlign.left,
      TextAlign.center,
      TextAlign.center,
      TextAlign.center,
      TextAlign.center,
    ];
    return Container(
      color: AppColors.accentLight,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          for (var i = 0; i < label.length; i++)
            Expanded(
              flex: _flex[i],
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Text(label[i], style: s, textAlign: align[i]),
              ),
            ),
        ],
      ),
    );
  }
}

class _BarisStokIdeal extends StatefulWidget {
  final int nomor;
  final StokIdealRow row;
  final int? diubah;
  final int? diubahMin;
  final ValueChanged<int?> onUbah;
  final ValueChanged<int?> onUbahMin;

  const _BarisStokIdeal({
    super.key,
    required this.nomor,
    required this.row,
    required this.diubah,
    required this.diubahMin,
    required this.onUbah,
    required this.onUbahMin,
  });

  @override
  State<_BarisStokIdeal> createState() => _BarisStokIdealState();
}

class _BarisStokIdealState extends State<_BarisStokIdeal> {
  late final _ctrl = TextEditingController(text: '${widget.diubah ?? widget.row.stokIdeal}');
  late final _ctrlMin = TextEditingController(text: '${widget.diubahMin ?? widget.row.stokIdealMinimal}');

  @override
  void dispose() {
    _ctrl.dispose();
    _ctrlMin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.row;
    final ideal = widget.diubah ?? r.stokIdeal;
    final kurang = ideal > r.totalStok ? ideal - r.totalStok : 0;
    final persen = ideal <= 0 ? 100 : (r.totalStok * 100 / ideal).round().clamp(0, 100);
    final warnaStok = ideal <= 0
        ? AppColors.textPrimary
        : (persen >= 100
            ? _hijau
            : persen >= 50
                ? _oranye
                : _merah);
    final diubah = widget.diubah != null;
    final diubahMin = widget.diubahMin != null;
    final minimal = widget.diubahMin ?? r.stokIdealMinimal;
    // Stok ideal di bawah minimal: kedua kotak merah (otomatis yang tidak diubah dinaikkan server).
    final salah = ideal < minimal && !(r.otomatis && widget.diubah == null);
    Color garis(bool ubah) => salah ? _merah : (ubah ? const Color(0xFFF59E0B) : const Color(0xFF94A3B8));

    Widget sel(int i, Widget child, {Alignment align = Alignment.centerLeft}) => Expanded(
          flex: _flex[i],
          child:
              Padding(padding: const EdgeInsets.symmetric(horizontal: 6), child: Align(alignment: align, child: child)),
        );

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: r.isKelompok ? const Color(0xFFFFFBEB) : AppColors.surface,
        border: const Border(bottom: BorderSide(color: AppColors.border, width: 0.6)),
      ),
      child: Row(
        children: [
          sel(
              0,
              Text(widget.nomor.toString().padLeft(2, '0'),
                  style: const TextStyle(fontSize: 13, color: AppColors.textMuted, fontFamily: 'Consolas'))),
          sel(
            1,
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(r.produk,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: AppColors.textPrimary)),
                const SizedBox(height: 2),
                Text(
                  [if (r.barcode.isNotEmpty) r.barcode, if (r.rak.isNotEmpty) 'Rak: ${r.rak}'].join('  •  '),
                  style: const TextStyle(fontSize: 12, color: AppColors.textMuted, fontFamily: 'Consolas'),
                ),
              ],
            ),
          ),
          sel(
            2,
            r.mobil.isEmpty
                ? const Text('-', style: TextStyle(color: AppColors.textMuted))
                : Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(color: AppColors.accentLight, borderRadius: BorderRadius.circular(8)),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.directions_car_outlined, size: 15, color: AppColors.accent),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(r.mobil,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.textPrimary)),
                        ),
                      ],
                    ),
                  ),
          ),
          sel(
            3,
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(r.merk, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5)),
                if (r.isKelompok) const TeksKecil('kelompok merk'),
              ],
            ),
          ),
          sel(
            4,
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
              decoration:
                  BoxDecoration(color: warnaStok.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(6)),
              child: Text('${r.totalStok}',
                  style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: warnaStok,
                      fontFeatures: const [FontFeature.tabularFigures()])),
            ),
            align: Alignment.center,
          ),
          sel(
            5,
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 92,
                  child: TextField(
                    controller: _ctrl,
                    textAlign: TextAlign.center,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.accent),
                    onChanged: (s) => widget.onUbah(int.tryParse(s)),
                    decoration: InputDecoration(
                      contentPadding: const EdgeInsets.symmetric(vertical: 10),
                      fillColor: diubah ? const Color(0xFFFFFBEB) : AppColors.surface,
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide(color: garis(diubah), width: salah ? 1.5 : 1),
                      ),
                    ),
                  ),
                ),
                // Tinggi baris keterangan tetap (_tinggiKet) supaya kotak Stok Ideal & Stok Ideal Minimal sejajar.
                SizedBox(
                  height: _tinggiKet,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 2),
                    // FittedBox: kolom sempit → tulisan mengecil, tidak meluber (overflow).
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (r.stokIdealTanggal != null) TeksKecil(tanggal(r.stokIdealTanggal)),
                          if (r.stokIdealTanggal != null && r.otomatis) const TeksKecil(' · '),
                          if (r.otomatis) const TeksKecil('otomatis', warna: AppColors.accent),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
            align: Alignment.center,
          ),
          sel(
            6,
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 92,
                  child: TextField(
                    controller: _ctrlMin,
                    textAlign: TextAlign.center,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                    onChanged: (s) => widget.onUbahMin(int.tryParse(s)),
                    decoration: InputDecoration(
                      contentPadding: const EdgeInsets.symmetric(vertical: 10),
                      fillColor: diubahMin ? const Color(0xFFFFFBEB) : AppColors.surface,
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide(color: garis(diubahMin), width: salah ? 1.5 : 1),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: _tinggiKet),
              ],
            ),
            align: Alignment.center,
          ),
          sel(
            7,
            // Perlu order → klik untuk langsung ke Order Produk (dicari nama produknya).
            Tooltip(
              message: kurang > 0 ? 'Order ${r.produk}' : '',
              child: Material(
                color: kurang > 0 ? const Color(0xFFFEE2E2) : AppColors.accentLight,
                borderRadius: BorderRadius.circular(20),
                child: InkWell(
                  borderRadius: BorderRadius.circular(20),
                  onTap: kurang > 0
                      ? () => context.go(Uri(path: '/order-produk', queryParameters: {'q': r.produk}).toString())
                      : null,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          kurang > 0 ? '+$kurang Pcs' : 'Cukup',
                          style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: kurang > 0 ? _merah : AppColors.textSecondary),
                        ),
                        if (kurang > 0) ...[
                          const SizedBox(width: 4),
                          const Icon(Icons.shopping_cart_outlined, size: 14, color: _merah),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
            align: Alignment.center,
          ),
        ],
      ),
    );
  }
}

class _FooterTabel extends StatelessWidget {
  final List<StokIdealRow> rows;
  final int awal;
  final int akhir;
  final int halaman;
  final int jumlahHalaman;
  final ValueChanged<int> onHalaman;

  const _FooterTabel({
    required this.rows,
    required this.awal,
    required this.akhir,
    required this.halaman,
    required this.jumlahHalaman,
    required this.onHalaman,
  });

  @override
  Widget build(BuildContext context) {
    final stok = rows.fold<int>(0, (s, r) => s + r.totalStok);
    final kurang = rows.fold<int>(0, (s, r) => s + r.kurang);
    const label = TextStyle(fontSize: 13, color: AppColors.textSecondary);
    const titik = Padding(padding: EdgeInsets.symmetric(horizontal: 12), child: Text('•', style: label));

    final halamanTampil = <int>{0, jumlahHalaman - 1, halaman - 1, halaman, halaman + 1}
        .where((h) => h >= 0 && h < jumlahHalaman)
        .toList()
      ..sort();

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: const BoxDecoration(
        color: AppColors.accentLight,
        border: Border(top: BorderSide(color: AppColors.border)),
      ),
      child: Row(
        children: [
          Text.rich(TextSpan(style: label, children: [
            const TextSpan(text: 'Total item: '),
            TextSpan(
                text: '${rows.length}',
                style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
          ])),
          titik,
          Text.rich(TextSpan(style: label, children: [
            const TextSpan(text: 'Total stok riil: '),
            TextSpan(
                text: '${angka(stok)} unit',
                style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.accent)),
          ])),
          titik,
          Text.rich(TextSpan(style: label, children: [
            const TextSpan(text: 'Kebutuhan restock: '),
            TextSpan(text: '${angka(kurang)} unit', style: const TextStyle(fontWeight: FontWeight.w700, color: _merah)),
          ])),
          const Spacer(),
          Text('$awal – $akhir dari ${rows.length}', style: label),
          const SizedBox(width: 12),
          IconButton(
            tooltip: 'Sebelumnya',
            onPressed: halaman > 0 ? () => onHalaman(halaman - 1) : null,
            icon: const Icon(Icons.chevron_left),
          ),
          for (var i = 0; i < halamanTampil.length; i++) ...[
            if (i > 0 && halamanTampil[i] - halamanTampil[i - 1] > 1)
              const Padding(padding: EdgeInsets.symmetric(horizontal: 4), child: Text('…', style: label)),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: halamanTampil[i] == halaman
                  ? FilledButton(
                      onPressed: () {},
                      style: FilledButton.styleFrom(minimumSize: const Size(40, 36), padding: EdgeInsets.zero),
                      child: Text('${halamanTampil[i] + 1}'),
                    )
                  : OutlinedButton(
                      onPressed: () => onHalaman(halamanTampil[i]),
                      style: OutlinedButton.styleFrom(minimumSize: const Size(40, 36), padding: EdgeInsets.zero),
                      child: Text('${halamanTampil[i] + 1}'),
                    ),
            ),
          ],
          IconButton(
            tooltip: 'Berikutnya',
            onPressed: halaman < jumlahHalaman - 1 ? () => onHalaman(halaman + 1) : null,
            icon: const Icon(Icons.chevron_right),
          ),
        ],
      ),
    );
  }
}

class _DialogOtomatis extends StatefulWidget {
  final ApiService api;

  const _DialogOtomatis({required this.api});

  @override
  State<_DialogOtomatis> createState() => _DialogOtomatisState();
}

class _DialogOtomatisState extends State<_DialogOtomatis> {
  final _periode = TextEditingController();
  final _persen = TextEditingController();
  final _perbarui = TextEditingController();
  String _satuanPeriode = 'bulan';
  String _satuanPerbarui = 'bulan';

  /// Tanggal mulai jadwal pembaruan (null = dihitung dari terakhir disimpan/dihitung).
  DateTime? _mulai;
  String? _berikut;
  String? _terakhir;
  bool _siap = false;
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _muat();
  }

  Future<void> _muat() async {
    try {
      final s = SettingStokIdeal.fromJson(await widget.api.get('/setting/stok-ideal') as Map<String, dynamic>);
      if (!mounted) return;
      setState(() {
        _periode.text = '${s.periodeBulan}';
        _persen.text = '${s.persenCadangan}';
        _perbarui.text = '${s.perbaruiBulan}';
        _satuanPeriode = s.periodeSatuan;
        _satuanPerbarui = s.perbaruiSatuan;
        _mulai = s.perbaruiMulai == null ? null : DateTime.tryParse(s.perbaruiMulai!);
        _berikut = s.jadwalBerikut;
        _terakhir = s.terakhirDihitung;
        _siap = true;
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  @override
  void dispose() {
    _periode.dispose();
    _persen.dispose();
    _perbarui.dispose();
    super.dispose();
  }

  Future<void> _simpan() async {
    final periode = parseRupiah(_periode.text),
        persen = parseRupiah(_persen.text),
        perbarui = parseRupiah(_perbarui.text);
    if (periode < 1 || perbarui < 1) {
      setState(() => _error = 'Periode dan jadwal pembaruan minimal 1');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await widget.api.put('/setting/stok-ideal', {
        'periode_bulan': periode,
        'periode_satuan': _satuanPeriode,
        'persen_cadangan': persen,
        'perbarui_bulan': perbarui,
        'perbarui_satuan': _satuanPerbarui,
        'perbarui_mulai': _mulai == null
            ? null
            : '${_mulai!.year.toString().padLeft(4, '0')}-${_mulai!.month.toString().padLeft(2, '0')}-${_mulai!.day.toString().padLeft(2, '0')}',
      }) as Map<String, dynamic>;
      if (mounted) Navigator.pop(context, (r['diperbarui'] as num?)?.toInt() ?? 0);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _pilihMulai() async {
    final t = await showDatePicker(
      context: context,
      initialDate: _mulai ?? DateTime.now(),
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 365 * 3)),
      helpText: 'Pembaruan stok ideal mulai tanggal',
    );
    if (t != null) setState(() => _mulai = t);
  }

  Widget _isianMulai() => FieldBaris(
        label: '    Mulai tanggal',
        lebarLabel: 230,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            OutlinedButton.icon(
              onPressed: _pilihMulai,
              icon: const Icon(Icons.event_outlined, size: 18),
              label: Text(_mulai == null ? 'Pilih tanggal' : tanggal(_mulai!.toIso8601String())),
            ),
            if (_mulai != null)
              IconButton(
                tooltip: 'Hapus tanggal mulai',
                onPressed: () => setState(() => _mulai = null),
                icon: const Icon(Icons.close, size: 18, color: AppColors.textMuted),
              ),
          ],
        ),
      );

  Widget _contoh() {
    final periode = parseRupiah(_periode.text).clamp(1, 120);
    final persen = parseRupiah(_persen.text);
    final terjual = [7, 13, 10, 9, 11, 8].take(periode.clamp(1, 6)).toList();
    final total = terjual.fold<int>(0, (s, x) => s + x);
    final rata = total / terjual.length;
    final ideal = (rata * (100 + persen) / 100).ceil();
    final s = _satuanPeriode;
    return Text(
      'Contoh: terjual ${terjual.join(' + ')} = $total pcs dalam ${terjual.length} $s → '
      'rata-rata ${rata.toStringAsFixed(rata == rata.roundToDouble() ? 0 : 1)} pcs/$s. '
      'Ditambah $persen% cadangan → stok ideal $ideal pcs.',
      style: const TextStyle(fontSize: 12.5, color: AppColors.textSecondary, height: 1.4),
    );
  }

  @override
  Widget build(BuildContext context) {
    Widget isian(String label, TextEditingController c, String suffix) => FieldBaris(
          label: label,
          lebarLabel: 230,
          child: SizedBox(
            width: 120,
            child: TextField(
              controller: c,
              textAlign: TextAlign.right,
              onChanged: (_) => setState(() {}),
              inputFormatters: [RibuanFormatter()],
              decoration: InputDecoration(suffixText: suffix),
            ),
          ),
        );

    // Jumlah + pilihan satuan (minggu / bulan / tahun).
    Widget isianSatuan(String label, TextEditingController c, String satuan, ValueChanged<String> ubah) => FieldBaris(
          label: label,
          lebarLabel: 230,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 80,
                child: TextField(
                  controller: c,
                  textAlign: TextAlign.right,
                  onChanged: (_) => setState(() {}),
                  inputFormatters: [RibuanFormatter()],
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 120,
                child: DropdownButtonFormField<String>(
                  initialValue: satuan,
                  isDense: true,
                  items: const [
                    DropdownMenuItem(value: 'minggu', child: Text('minggu')),
                    DropdownMenuItem(value: 'bulan', child: Text('bulan')),
                    DropdownMenuItem(value: 'tahun', child: Text('tahun')),
                  ],
                  onChanged: (v) => setState(() => ubah(v ?? 'bulan')),
                ),
              ),
            ],
          ),
        );

    return FormDialog(
      judul: 'Setting Stok Ideal',
      labelAksi: 'Simpan',
      loading: _loading,
      onAksi: _siap ? _simpan : null,
      lebar: 880,
      child: !_siap && _error == null
          ? const Padding(padding: EdgeInsets.all(24), child: Memuat())
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(_error!, style: const TextStyle(color: Color(0xFFB91C1C))),
                  ),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          isianSatuan('1. Periode rata-rata penjualan setiap', _periode, _satuanPeriode,
                              (v) => _satuanPeriode = v),
                          isian('2. Persentase stok cadangan', _persen, '%'),
                          isianSatuan('3. Perbarui jumlah stok ideal setiap', _perbarui, _satuanPerbarui,
                              (v) => _satuanPerbarui = v),
                          _isianMulai(),
                          TeksKecil(_mulai == null
                              ? 'Tanpa tanggal mulai: dihitung ulang tiap ${_perbarui.text.isEmpty ? '1' : _perbarui.text} $_satuanPerbarui sejak terakhir dihitung.'
                              : 'Dihitung ulang tiap ${_perbarui.text.isEmpty ? '1' : _perbarui.text} $_satuanPerbarui mulai ${tanggal(_mulai!.toIso8601String())}.'),
                          const SizedBox(height: 8),
                          _contoh(),
                          if (_terakhir != null) ...[
                            const SizedBox(height: 10),
                            TeksKecil('Terakhir dihitung: ${waktu(_terakhir)}'),
                          ],
                          if (_berikut != null) TeksKecil('Pembaruan berikutnya: ${tanggal(_berikut)}'),
                        ],
                      ),
                    ),
                    const SizedBox(width: 20),
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: AppColors.accentSurface,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Penjelasan', style: TextStyle(fontWeight: FontWeight.w600)),
                            SizedBox(height: 8),
                            _Poin('1.',
                                'Sistem menghitung rata-rata penjualan per minggu / bulan / tahun sesuai periode yang Anda pilih (misal 3 bulan).'),
                            _Poin('2.',
                                'Menambahkan stok cadangan sesuai persentase yang dipilih (misal 40% untuk berjaga-jaga).'),
                            _Poin('3.',
                                'Sistem menghitung ulang stok ideal secara otomatis sesuai jadwal pembaruan yang dipilih.'),
                            SizedBox(height: 6),
                            Text(
                              'Hanya berlaku untuk merk dan kelompok merk yang stok idealnya diset otomatis. Kelompok dihitung dari penjualan semua merk di dalamnya.',
                              style: TextStyle(fontSize: 12, color: AppColors.textMuted),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
    );
  }
}

class _Poin extends StatelessWidget {
  final String no;
  final String teks;

  const _Poin(this.no, this.teks);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(width: 20, child: Text(no, style: const TextStyle(fontSize: 13))),
            Expanded(child: Text(teks, style: const TextStyle(fontSize: 13, height: 1.35))),
          ],
        ),
      );
}
