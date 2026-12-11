import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../providers/auth_provider.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../util/perangkat.dart';
import '../util/format.dart';
import '../widgets/app_table.dart';
import '../widgets/dialogs.dart';
import '../widgets/widgets.dart';
import 'models.dart';
import 'ui.dart';

const _merah = Color(0xFFDC2626);
const _hijau = Color(0xFF15803D);

int? _ni(Object? v) => (v as num?)?.toInt();

String _labelStatus(String s) => switch (s) {
      'draft' => 'Sedang dihitung',
      'selesai' => 'Selesai',
      _ => 'Dibatalkan',
    };

Color _warnaStatus(String s) => switch (s) {
      'draft' => const Color(0xFFB45309),
      'selesai' => _hijau,
      _ => AppColors.textMuted,
    };

Widget _chipStatus(String s) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: _warnaStatus(s).withValues(alpha: 0.1), borderRadius: BorderRadius.circular(6)),
      child: Text(_labelStatus(s), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: _warnaStatus(s))),
    );

String _selisihTeks(int n) => n > 0 ? '+$n' : '$n';

Color? _warnaSelisih(int n) => n > 0 ? _hijau : (n < 0 ? _merah : null);

// ─── Daftar stok opname ──────────────────────────────────────────────────────

class StokOpnameScreen extends ConsumerStatefulWidget {
  const StokOpnameScreen({super.key});

  @override
  ConsumerState<StokOpnameScreen> createState() => _StokOpnameScreenState();
}

class _StokOpnameScreenState extends ConsumerState<StokOpnameScreen> {
  List<Map<String, dynamic>> _rows = const [];
  Object? _error;
  bool _loading = true;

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
      final data = await _api.get('/stok-opname') as List;
      if (mounted) {
        setState(() {
          _rows = data.cast<Map<String, dynamic>>();
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
          _loading = false;
        });
      }
    }
  }

  Future<void> _mulai() async {
    final id =
        await showDialog<String>(context: context, barrierDismissible: false, builder: (_) => _DialogMulai(api: _api));
    if (id != null && mounted) context.go('/katalog/stok-opname/$id');
  }

  @override
  Widget build(BuildContext context) {
    return AppScaffold(
      breadcrumb: const AppBreadcrumb(items: [
        BreadcrumbItem(label: 'Inventaris'),
        BreadcrumbItem(label: 'Master Katalog'),
        BreadcrumbItem(label: 'Stok Opname'),
      ]),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PageHeader(
            title: 'Stok Opname',
            badge: 'Master Data & Barcode',
            action: FilledButton.icon(
              onPressed: _mulai,
              icon: const Icon(Icons.playlist_add_check, size: 18),
              label: const Text('Mulai Opname'),
            ),
          ),
          const SizedBox(height: 16),
          const KatalogTabs(aktif: 4),
          const SizedBox(height: 16),
          Expanded(
            child: Container(
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.border),
              ),
              child: _error != null
                  ? MuatGagal(error: _error!, onUlang: _muat)
                  : _loading && _rows.isEmpty
                      ? const Memuat()
                      : AppTable<Map<String, dynamic>>(
                          kolom: const [
                            Kolom('No Opname', flex: 3),
                            Kolom('Dimulai', flex: 3),
                            Kolom('Rak / Pencarian', flex: 3),
                            Kolom('Status', flex: 2),
                            Kolom('Dihitung', flex: 2, align: TextAlign.center),
                            Kolom('Lebih / Kurang', flex: 2, align: TextAlign.center),
                            Kolom('Nilai Selisih', flex: 3, align: TextAlign.right),
                          ],
                          rows: _rows,
                          kosong: 'Belum ada stok opname. Klik Mulai Opname.',
                          onTapRow: (r, _) => context.go('/katalog/stok-opname/${r['id']}'),
                          sel: (r, _) {
                            final nilai = _ni(r['nilai_selisih']) ?? 0;
                            final selesai = r['status'] == 'selesai';
                            return [
                              Sel('${r['no_opname']}', tebal: true),
                              Sel('${waktu(r['dibuat_at'])}\n${r['dibuat_oleh']}'),
                              Sel([
                                if (r['filter_rak'] != null) 'Rak ${r['filter_rak']}',
                                if (r['filter_cari'] != null) '"${r['filter_cari']}"',
                              ].join(' · ').ifEmpty('Semua barang')),
                              Align(alignment: Alignment.centerLeft, child: _chipStatus('${r['status']}')),
                              Sel('${r['sudah_dihitung']} / ${r['jumlah_item']}'),
                              Sel(selesai ? '+${r['lebih']} / -${r['kurang']}' : '-'),
                              Sel(
                                selesai ? rupiah(nilai) : '-',
                                tebal: selesai,
                                warna: selesai ? _warnaSelisih(nilai) : AppColors.textMuted,
                              ),
                            ];
                          },
                        ),
            ),
          ),
        ],
      ),
    );
  }
}

extension on String {
  String ifEmpty(String lain) => isEmpty ? lain : this;
}

class _DialogMulai extends StatefulWidget {
  final ApiService api;

  const _DialogMulai({required this.api});

  @override
  State<_DialogMulai> createState() => _DialogMulaiState();
}

class _DialogMulaiState extends State<_DialogMulai> {
  final _rak = TextEditingController();
  final _cari = TextEditingController();
  final _catatan = TextEditingController();
  List<String> _rakList = const [];
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    ambilMaster(widget.api, JenisMaster.rak).then((r) {
      if (mounted) setState(() => _rakList = r.map((e) => e.nama).toList());
    }).catchError((_) {});
  }

  @override
  void dispose() {
    _rak.dispose();
    _cari.dispose();
    _catatan.dispose();
    super.dispose();
  }

  Future<void> _mulai() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await widget.api.post('/stok-opname', {
        'rak': _rak.text.trim(),
        'cari': _cari.text.trim(),
        'catatan': _catatan.text.trim(),
      }) as Map<String, dynamic>;
      if (mounted) Navigator.pop(context, r['id'] as String);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return FormDialog(
      judul: 'Mulai Stok Opname',
      labelAksi: 'Mulai',
      loading: _loading,
      onAksi: _mulai,
      lebar: 500,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(_error!, style: const TextStyle(color: _merah, fontSize: 13)),
            ),
          FieldBaris(label: 'Rak', child: IsianSaran(controller: _rak, saran: _rakList, hint: 'Kosong = semua rak')),
          FieldBaris(
            label: 'Produk',
            child: TextField(
                controller: _cari, decoration: const InputDecoration(hintText: 'Nama / mobil / merk, kosong = semua')),
          ),
          FieldBaris(label: 'Catatan', child: TextField(controller: _catatan)),
          const TeksKecil(
              'Stok sistem dicatat saat opname dimulai. Penjualan selama penghitungan tidak dianggap selisih.'),
        ],
      ),
    );
  }
}

// ─── Hitung stok opname ──────────────────────────────────────────────────────

class _Item {
  final String id, produk, mobil, merk, rak;
  final int stokSistem, stokSekarang;
  final int? stokFisik, selisih, nilaiSelisih;

  _Item(Map<String, dynamic> j)
      : id = j['id'] as String,
        produk = j['produk'] as String? ?? '',
        mobil = j['mobil'] as String? ?? '',
        merk = j['merk'] as String? ?? '',
        rak = j['rak'] as String? ?? '',
        stokSistem = _ni(j['stok_sistem']) ?? 0,
        stokSekarang = _ni(j['stok_sekarang']) ?? 0,
        stokFisik = _ni(j['stok_fisik']),
        selisih = _ni(j['selisih']),
        nilaiSelisih = _ni(j['nilai_selisih']);
}

class StokOpnameDetailScreen extends ConsumerStatefulWidget {
  final String id;

  const StokOpnameDetailScreen({super.key, required this.id});

  @override
  ConsumerState<StokOpnameDetailScreen> createState() => _StokOpnameDetailScreenState();
}

class _StokOpnameDetailScreenState extends ConsumerState<StokOpnameDetailScreen> {
  Map<String, dynamic>? _data;
  List<_Item> _items = const [];
  final Map<String, TextEditingController> _fisik = {};
  Object? _error;
  bool _proses = false;
  bool _berubah = false;

  /// Stok sistem disembunyikan saat menghitung supaya penghitung tidak terpengaruh angka sistem.
  /// Awalnya mengikuti Pengaturan Umum "Tampilkan/blur stok barang (jika opname barang)"; tombol mata menimpanya.
  bool? _lihat;
  bool get _lihatSistem => _lihat ?? !(ref.watch(tokoProvider).valueOrNull?.opnameSembunyiStok ?? true);
  String _q = '';

  ApiService get _api => ref.read(apiServiceProvider);
  bool get _draft => _data?['status'] == 'draft';

  @override
  void initState() {
    super.initState();
    _muat();
  }

  @override
  void dispose() {
    for (final c in _fisik.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _pakai(Map<String, dynamic> d) {
    _data = d;
    _items = [for (final j in (d['items'] as List? ?? const [])) _Item(j as Map<String, dynamic>)];
    for (final it in _items) {
      final teks = it.stokFisik == null ? '' : '${it.stokFisik}';
      (_fisik[it.id] ??= TextEditingController()).text = teks;
    }
    _berubah = false;
  }

  Future<void> _muat() async {
    try {
      final d = await _api.get('/stok-opname/${widget.id}') as Map<String, dynamic>;
      if (mounted) setState(() => _pakai(d));
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  int? _nilaiFisik(String id) {
    final t = _fisik[id]?.text.trim() ?? '';
    return t.isEmpty ? null : int.tryParse(t);
  }

  Future<bool> _simpan({bool info = true}) async {
    setState(() => _proses = true);
    try {
      final d = await _api.put('/stok-opname/${widget.id}', {
        'items': [
          for (final it in _items) {'id': it.id, 'stok_fisik': _nilaiFisik(it.id)},
        ],
      }) as Map<String, dynamic>;
      if (!mounted) return false;
      setState(() => _pakai(d));
      if (info) tampilkanInfo(context, 'Hasil hitung disimpan');
      return true;
    } catch (e) {
      if (mounted) tampilkanError(context, e);
      return false;
    } finally {
      if (mounted) setState(() => _proses = false);
    }
  }

  Future<void> _selesai() async {
    var lebih = 0, kurang = 0, sama = 0, belum = 0;
    for (final it in _items) {
      final f = _nilaiFisik(it.id);
      if (f == null) {
        belum++;
      } else if (f > it.stokSistem) {
        lebih++;
      } else if (f < it.stokSistem) {
        kurang++;
      } else {
        sama++;
      }
    }
    if (lebih + kurang + sama == 0) {
      tampilkanError(context, 'Belum ada barang yang dihitung');
      return;
    }
    final ok = await konfirmasi(
      context,
      judul: 'Selesaikan stok opname dan sesuaikan stok?',
      pesan: '$lebih barang lebih (stok ditambah), $kurang barang kurang (stok dikurangi), $sama sesuai.'
          '${belum > 0 ? '\n$belum barang belum dihitung dan stoknya tidak diubah.' : ''}'
          '\n\nSetelah selesai, opname tidak bisa diubah lagi.',
      ya: 'Ya, Selesaikan',
    );
    if (!ok || !mounted) return;
    if (!await _simpan(info: false) || !mounted) return;
    setState(() => _proses = true);
    try {
      final d = await _api.post('/stok-opname/${widget.id}/selesai', {}) as Map<String, dynamic>;
      if (!mounted) return;
      setState(() {
        _pakai(d);
        _lihat = true;
      });
      tampilkanInfo(context, 'Stok opname selesai, stok sudah disesuaikan');
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    } finally {
      if (mounted) setState(() => _proses = false);
    }
  }

  Future<void> _batal() async {
    final ok = await konfirmasi(
      context,
      judul: 'Batalkan stok opname ini?',
      pesan: 'Hasil hitung tidak dipakai dan stok tidak diubah.',
      ya: 'Ya, Batalkan',
      bahaya: true,
    );
    if (!ok || !mounted) return;
    setState(() => _proses = true);
    try {
      final d = await _api.post('/stok-opname/${widget.id}/batal', {}) as Map<String, dynamic>;
      if (mounted) setState(() => _pakai(d));
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    } finally {
      if (mounted) setState(() => _proses = false);
    }
  }

  Future<void> _kembali() async {
    if (_draft && _berubah) {
      final simpan = await konfirmasi(
        context,
        judul: 'Simpan hasil hitung dulu?',
        pesan: 'Ada stok fisik yang belum disimpan.',
        ya: 'Simpan',
      );
      if (simpan && !await _simpan(info: false)) return;
    }
    if (mounted) context.go('/katalog/stok-opname');
  }

  bool _cocok(_Item it) {
    if (_q.isEmpty) return true;
    final q = _q.toLowerCase();
    return '${it.produk} ${it.mobil} ${it.merk} ${it.rak}'.toLowerCase().contains(q);
  }

  Widget _selFisik(_Item it) {
    if (!_draft) return Sel(it.stokFisik == null ? '-' : '${it.stokFisik}', tebal: true);
    return SizedBox(
      height: 36,
      child: TextField(
        controller: _fisik[it.id],
        textAlign: TextAlign.center,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
        decoration:
            const InputDecoration(isDense: true, hintText: '-', contentPadding: EdgeInsets.symmetric(vertical: 8)),
        onChanged: (_) => setState(() => _berubah = true),
      ),
    );
  }

  Widget _selSelisih(_Item it) {
    final n = it.selisih ?? (_nilaiFisik(it.id) == null ? null : _nilaiFisik(it.id)! - it.stokSistem);
    if (n == null) return const Sel('-', warna: AppColors.textMuted);
    if (!_lihatSistem && _draft) return const Sel('•••', warna: AppColors.textMuted);
    final nilai = it.nilaiSelisih;
    return Sel(
      nilai == null || n == 0 ? _selisihTeks(n) : '${_selisihTeks(n)}\n${rupiah(nilai)}',
      tebal: n != 0,
      warna: _warnaSelisih(n),
    );
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    if (d == null) {
      return Padding(
        padding: const EdgeInsets.all(20),
        child: _error != null ? MuatGagal(error: _error!, onUlang: _muat) : const Memuat(),
      );
    }
    final status = '${d['status']}';
    final terlihat = _items.where(_cocok).toList();
    final dihitung = _items.where((it) => _nilaiFisik(it.id) != null).length;
    final nilaiTotal = _items.fold<int>(0, (s, it) => s + (it.nilaiSelisih ?? 0));

    return AppScaffold(
      breadcrumb: const AppBreadcrumb(items: [
        BreadcrumbItem(label: 'Inventaris'),
        BreadcrumbItem(label: 'Master Katalog'),
        BreadcrumbItem(label: 'Stok Opname'),
      ]),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              tombolSekunder('Kembali', _kembali, icon: Icons.arrow_back),
              const SizedBox(width: 16),
              Text('${d['no_opname']}', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
              const SizedBox(width: 12),
              _chipStatus(status),
              const SizedBox(width: 16),
              Expanded(
                child: TeksKecil([
                  'Dimulai ${waktu(d['dibuat_at'])} oleh ${d['dibuat_oleh']}',
                  if (d['filter_rak'] != null) 'Rak ${d['filter_rak']}',
                  if (d['filter_cari'] != null) 'Pencarian "${d['filter_cari']}"',
                  if (d['selesai_at'] != null)
                    '${_labelStatus(status)} ${waktu(d['selesai_at'])} oleh ${d['selesai_oleh']}',
                  if (d['catatan'] != null) 'Catatan: ${d['catatan']}',
                ].join('  ·  ')),
              ),
              if (_proses) const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              KotakCari(hint: 'Cari produk, mobil, merk, rak...', lebar: 320, onCari: (q) => setState(() => _q = q)),
              const SizedBox(width: 16),
              Text('Dihitung $dihitung / ${_items.length}', style: const TextStyle(fontWeight: FontWeight.w600)),
              if (status == 'selesai') ...[
                const SizedBox(width: 24),
                const Text('Nilai selisih: ', style: TextStyle(color: AppColors.textSecondary)),
                Text(rupiah(nilaiTotal),
                    style: TextStyle(fontWeight: FontWeight.w700, color: _warnaSelisih(nilaiTotal))),
              ],
              const Spacer(),
              if (_draft)
                TextButton.icon(
                  onPressed: () => setState(() => _lihat = !_lihatSistem),
                  icon: Icon(_lihatSistem ? Icons.visibility_off_outlined : Icons.visibility_outlined, size: 18),
                  label: Text(_lihatSistem ? 'Sembunyikan stok sistem' : 'Tampilkan stok sistem'),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Expanded(
            child: Container(
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.border),
              ),
              child: AppTable<_Item>(
                kolom: const [
                  Kolom('Produk', flex: 4),
                  Kolom('Merk', flex: 2),
                  Kolom('Rak', flex: 2),
                  Kolom('Stok Sistem', flex: 2, align: TextAlign.center),
                  Kolom('Stok Fisik', flex: 2, align: TextAlign.center),
                  Kolom('Selisih', flex: 2, align: TextAlign.center),
                ],
                rows: terlihat,
                kosong: 'Tidak ada barang yang cocok',
                sel: (it, _) => [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(it.produk, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                      if (it.mobil.isNotEmpty) TeksKecil(it.mobil),
                    ],
                  ),
                  Sel(it.merk),
                  Sel(it.rak.isEmpty ? '-' : it.rak.replaceAll(',', ', ')),
                  Sel(
                    _lihatSistem || !_draft ? '${it.stokSistem}' : '•••',
                    warna: _lihatSistem || !_draft ? null : AppColors.textMuted,
                  ),
                  _selFisik(it),
                  _selSelisih(it),
                ],
              ),
            ),
          ),
          if (_draft) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                const TeksKecil('Kosongkan stok fisik untuk barang yang tidak dihitung; stoknya tidak diubah.'),
                const Spacer(),
                tombolSekunder('Batalkan Opname', _proses ? null : _batal, warna: _merah),
                const SizedBox(width: 8),
                tombolSekunder('Simpan', _proses ? null : () => _simpan(), icon: Icons.save_outlined),
                const SizedBox(width: 8),
                tombolUtama('Selesai & Sesuaikan Stok', _proses ? null : _selesai, icon: Icons.check),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
