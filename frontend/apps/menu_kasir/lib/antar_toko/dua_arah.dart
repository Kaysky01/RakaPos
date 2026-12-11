import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../katalog/ui.dart';
import '../providers/auth_provider.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../util/export_excel.dart';
import '../util/format.dart';
import '../widgets/app_table.dart';
import '../widgets/dialogs.dart';
import 'orderan_proses.dart';

// Antar Toko dua arah (PDF hal. 64-71): List Orderan & Minta Barang di pusat; Order Barang Manual, Permintaan
// Barang, Retur/kirim Barang, Export File Orderan di cabang.

const _merah = Color(0xFFDC2626);

String _teks(Object? v) => '${v ?? ''}'.isEmpty ? '-' : '$v';

// ================================================================ PUSAT: List Orderan

/// Tampilan "List Orderan" (hal. 64): barang yang perlu dikirim ke cabang terpilih (stok di bawah ideal,
/// dikurangi yang sedang dikirim & sudah di orderan dalam proses) + permintaan cabang. Klik baris → Kirim Produk.
class ListOrderan extends ConsumerStatefulWidget {
  final List<({String id, String nama})> tujuan;

  /// Setelah barang dimasukkan ke Orderan dalam proses.
  final VoidCallback onMasukOrderan;

  const ListOrderan({super.key, required this.tujuan, required this.onMasukOrderan});

  @override
  ConsumerState<ListOrderan> createState() => _ListOrderanState();
}

class _ListOrderanState extends ConsumerState<ListOrderan> {
  late String _ke = widget.tujuan.first.id;
  List<Map<String, dynamic>> _list = const [];
  String _cari = '';
  bool _loading = true;
  Object? _error;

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
      final d = await _api.get('/antar-toko/list-orderan', query: {'ke': _ke}) as List;
      if (mounted) setState(() => _list = d.cast<Map<String, dynamic>>());
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _buka(Map<String, dynamic> x) async {
    final ke = widget.tujuan.firstWhere((t) => t.id == _ke);
    final ok = await showDialog<bool>(context: context, builder: (_) => _DialogKirimProduk(x: x, ke: ke));
    if (ok == true) {
      widget.onMasukOrderan();
      _muat();
    }
  }

  @override
  Widget build(BuildContext context) {
    final q = _cari.toLowerCase();
    final rows = q.isEmpty
        ? _list
        : _list.where((x) => '${x['nama']} ${x['mobil']} ${x['merk']}'.toLowerCase().contains(q)).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(children: [
          SizedBox(
            width: 220,
            child: DropdownButtonFormField<String>(
              initialValue: _ke,
              decoration: const InputDecoration(labelText: 'Pilih toko', isDense: true),
              items: [for (final t in widget.tujuan) DropdownMenuItem(value: t.id, child: Text(t.nama))],
              onChanged: (v) {
                if (v == null || v == _ke) return;
                _ke = v;
                _muat();
              },
            ),
          ),
          const SizedBox(width: 12),
          KotakCari(hint: 'Pencarian...', lebar: 260, onCari: (v) => setState(() => _cari = v)),
          const Spacer(),
          IconButton(tooltip: 'Muat ulang', onPressed: _muat, icon: const Icon(Icons.refresh)),
        ]),
        const SizedBox(height: 12),
        Expanded(
          child: Panel(
            child: _error != null
                ? Center(child: TextButton(onPressed: _muat, child: Text('$_error  ·  Coba lagi')))
                : _loading && _list.isEmpty
                    ? const Center(child: CircularProgressIndicator())
                    : AppTable<Map<String, dynamic>>(
                        kolom: const [
                          Kolom('Nama', flex: 4),
                          Kolom('Mobil', flex: 3),
                          Kolom('Merk', flex: 2),
                          Kolom('Total Stok', flex: 2, align: TextAlign.center),
                          Kolom('Total Stok Ideal', flex: 2, align: TextAlign.center),
                          Kolom('Kosong', flex: 2, align: TextAlign.center),
                          Kolom('Dalam kirim', flex: 2, align: TextAlign.center),
                          Kolom('Perlu Kirim', flex: 2, align: TextAlign.center),
                          Kolom('Diminta cabang', flex: 2, align: TextAlign.center),
                        ],
                        rows: rows,
                        kosong: 'Stok cabang ini sudah sesuai stok ideal dan tidak ada permintaan',
                        onTapRow: (x, _) => _buka(x),
                        sel: (x, _) {
                          final jalan = (x['dalam_perjalanan'] as num) + (x['di_orderan'] as num);
                          return [
                            Sel('${x['nama']}', tebal: true),
                            Sel(_teks(x['mobil'])),
                            Sel('${x['merk']}'),
                            Sel('${x['stok']}'),
                            Sel((x['stok_ideal'] as num) > 0 ? '${x['stok_ideal']}' : '-'),
                            Sel((x['stok_ideal'] as num) > 0 ? '${x['kosong']}%' : '-'),
                            Tooltip(
                              message:
                                  'Sedang dikirim ${x['dalam_perjalanan']} · di orderan dalam proses ${x['di_orderan']}',
                              child: Sel(jalan > 0 ? '$jalan' : '-'),
                            ),
                            Sel('${x['perlu_kirim']}', tebal: true),
                            (x['diminta'] as num) > 0
                                ? Sel('${x['diminta']}', tebal: true, warna: const Color(0xFFB45309))
                                : const Sel('-'),
                          ];
                        },
                      ),
          ),
        ),
      ],
    );
  }
}

/// Popup "Kirim Produk" (hal. 65): stok di semua toko regional, jumlah → Masukkan ke Orderan dalam proses.
class _DialogKirimProduk extends ConsumerStatefulWidget {
  final Map<String, dynamic> x;
  final ({String id, String nama}) ke;

  const _DialogKirimProduk({required this.x, required this.ke});

  @override
  ConsumerState<_DialogKirimProduk> createState() => _DialogKirimProdukState();
}

class _DialogKirimProdukState extends ConsumerState<_DialogKirimProduk> {
  Map<String, dynamic>? _stok;
  late final _jumlah = TextEditingController(
      text: '${[
    (widget.x['perlu_kirim'] as num).toInt(),
    (widget.x['diminta'] as num).toInt(),
    1
  ].reduce((a, b) => a > b ? a : b)}');
  bool _proses = false;
  String? _pesan;

  ApiService get _api => ref.read(apiServiceProvider);

  @override
  void initState() {
    super.initState();
    _api.get('/antar-toko/stok-regional/${widget.x['produk_merk_id']}').then((d) {
      if (mounted) setState(() => _stok = d as Map<String, dynamic>);
    }).catchError((Object e) {
      if (mounted) setState(() => _pesan = '$e');
    });
  }

  @override
  void dispose() {
    _jumlah.dispose();
    super.dispose();
  }

  Future<void> _simpan() async {
    final qty = int.tryParse(_jumlah.text) ?? 0;
    if (qty < 1) return setState(() => _pesan = 'Jumlah minimal 1');
    setState(() => _proses = true);
    try {
      await _api.post('/antar-toko/draft', {
        'ke_store_id': widget.ke.id,
        'items': [
          {'produk_merk_id': widget.x['produk_merk_id'], 'qty': qty},
        ],
      });
      if (!mounted) return;
      tampilkanInfo(context, '$qty ${widget.x['nama']} masuk ke Orderan dalam proses ${widget.ke.nama}');
      Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _pesan = e.message);
    } finally {
      if (mounted) setState(() => _proses = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final x = widget.x;
    final toko = (_stok?['toko'] as List? ?? const []).cast<Map<String, dynamic>>();
    final sini = toko.where((t) => t['sini'] == true).firstOrNull;
    final cabang = toko.where((t) => t['sini'] != true).toList();
    final ideal = _stok?['stok_ideal'] ?? x['stok_ideal'];
    return AlertDialog(
      title: const Text('Kirim Produk'),
      content: SizedBox(
        width: 760,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Panel(
              child: AppTable<Map<String, dynamic>>(
                shrinkWrap: true,
                kolom: const [
                  Kolom('Nama', flex: 4),
                  Kolom('Mobil', flex: 3),
                  Kolom('Merk', flex: 2),
                  Kolom('Total Stok', flex: 2, align: TextAlign.center),
                  Kolom('Stok Ideal', flex: 2, align: TextAlign.center),
                  Kolom('Perlu Order', flex: 2, align: TextAlign.center),
                  Kolom('Rak', flex: 2, align: TextAlign.center),
                ],
                rows: [x],
                sel: (x, _) => [
                  Sel('${x['nama']}', tebal: true),
                  Sel(_teks(x['mobil'])),
                  Sel('${x['merk']}'),
                  Sel('${x['stok']}'),
                  Sel('${x['stok_ideal']}'),
                  Sel('${x['perlu_kirim']}${(x['diminta'] as num) > 0 ? ' (diminta ${x['diminta']})' : ''}'),
                  Sel(_teks(x['rak'])),
                ],
              ),
            ),
            const SizedBox(height: 14),
            const Text('Stok di cabang toko lainnya', style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            if (_stok == null && _pesan == null)
              const LinearProgressIndicator()
            else
              Panel(
                child: AppTable<String>(
                  shrinkWrap: true,
                  kolom: [
                    const Kolom('', flex: 2),
                    for (final t in cabang) Kolom('${t['nama']}', flex: 2, align: TextAlign.center),
                  ],
                  rows: const ['Stok Kosong', 'Stok Tersedia'],
                  sel: (r, _) => [
                    Sel(r, tebal: true),
                    for (final t in cabang) Sel(r == 'Stok Kosong' ? '${t['kosong']}' : '${t['stok']}'),
                  ],
                ),
              ),
            const SizedBox(height: 10),
            Text('Stok di toko ini : ${sini?['stok'] ?? x['stok_sini']} / $ideal',
                style: const TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 14),
            Row(children: [
              Text('Jumlah barang yang dikirim ke ${widget.ke.nama} :  '),
              SizedBox(
                width: 90,
                child: TextField(
                  controller: _jumlah,
                  autofocus: true,
                  textAlign: TextAlign.center,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: const InputDecoration(isDense: true),
                  onSubmitted: (_) => _simpan(),
                ),
              ),
            ]),
            if (_pesan != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_pesan!, style: const TextStyle(color: _merah)),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: _proses ? null : _simpan,
          child: const Text('Masukkan ke Orderan dalam proses'),
        ),
      ],
    );
  }
}

// ================================================================ PUSAT: Permintaan dari cabang

/// Notifikasi "Perlu Order": permintaan cabang yang menunggu. Barang katalog diproses lewat List Orderan
/// (otomatis selesai saat dikirim); di sini bisa ditandai selesai manual atau ditolak.
class DialogPermintaanCabang extends ConsumerStatefulWidget {
  const DialogPermintaanCabang({super.key});

  @override
  ConsumerState<DialogPermintaanCabang> createState() => _DialogPermintaanCabangState();
}

class _DialogPermintaanCabangState extends ConsumerState<DialogPermintaanCabang> {
  List<Map<String, dynamic>>? _list;
  String? _pesan;

  ApiService get _api => ref.read(apiServiceProvider);

  @override
  void initState() {
    super.initState();
    _muat();
  }

  Future<void> _muat() async {
    try {
      final d = await _api.get('/antar-toko/permintaan', query: {'arah': 'masuk'}) as List;
      if (mounted) setState(() => _list = d.cast<Map<String, dynamic>>());
    } catch (e) {
      if (mounted) setState(() => _pesan = '$e');
    }
  }

  Future<void> _tandai(Map<String, dynamic> x, bool selesai) async {
    if (!await konfirmasi(context,
        judul: selesai ? 'Tandai sudah dipenuhi?' : 'Tolak permintaan ini?',
        pesan: '${x['nama']} ${x['merk']} (${x['qty']}) dari ${x['dari']}',
        ya: selesai ? 'Ya, Selesai' : 'Ya, Tolak',
        bahaya: !selesai)) {
      return;
    }
    try {
      await _api.post('/antar-toko/permintaan/${x['id']}/batal', {'selesai': selesai});
      _muat();
    } on ApiException catch (e) {
      if (mounted) setState(() => _pesan = e.message);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Permintaan barang dari toko cabang'),
        content: SizedBox(
          width: 900,
          height: 440,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text(
              'Barang katalog: proses lewat List Orderan → Orderan dalam proses → Kirim Barang (permintaan otomatis '
              'selesai). Barang tulis manual: kirim lalu tandai selesai.',
              style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
            ),
            if (_pesan != null) Text(_pesan!, style: const TextStyle(color: _merah)),
            const SizedBox(height: 10),
            Expanded(
              child: _list == null
                  ? const Center(child: CircularProgressIndicator())
                  : AppTable<Map<String, dynamic>>(
                      kolom: const [
                        Kolom('Dari', flex: 3),
                        Kolom('Barang', flex: 4),
                        Kolom('Mobil', flex: 3),
                        Kolom('Merk', flex: 2),
                        Kolom('Jumlah', flex: 1, align: TextAlign.center),
                        Kolom('Tanggal', flex: 3),
                        Kolom('', flex: 3, align: TextAlign.center),
                      ],
                      rows: _list!,
                      kosong: 'Tidak ada permintaan yang menunggu',
                      sel: (x, _) => [
                        Sel('${x['dari']}'),
                        Sel('${x['nama']}${x['manual'] == true ? '  (manual)' : ''}', tebal: true),
                        Sel(_teks(x['mobil'])),
                        Sel(_teks(x['merk'])),
                        Sel('${x['qty']}', tebal: true),
                        Sel('${x['tanggal']}  ·  ${x['dibuat_oleh']}'),
                        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                          IconButton(
                            tooltip: 'Tandai selesai',
                            onPressed: () => _tandai(x, true),
                            icon: const Icon(Icons.task_alt, size: 18, color: AppColors.success),
                          ),
                          IconButton(
                            tooltip: 'Tolak',
                            onPressed: () => _tandai(x, false),
                            icon: const Icon(Icons.block, size: 18, color: _merah),
                          ),
                        ]),
                      ],
                    ),
            ),
          ]),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Tutup'))],
      );
}

// ================================================================ PUSAT: Order/Minta Barang dari Toko Cabang

/// Popup "Order/Minta Barang dari Toko Cabang" (hal. 64): stok toko ini yang kurang dari ideal; per barang pilih
/// cabang & jumlah. Hasilnya muncul di menu Permintaan Barang cabang.
class DialogMintaDariCabang extends ConsumerStatefulWidget {
  const DialogMintaDariCabang({super.key});

  @override
  ConsumerState<DialogMintaDariCabang> createState() => _DialogMintaDariCabangState();
}

class _DialogMintaDariCabangState extends ConsumerState<DialogMintaDariCabang> {
  List<Map<String, dynamic>>? _list;

  /// produk_merk_id → (toko id → jumlah, toko id → nama)
  final Map<String, Map<String, int>> _order = {};
  final Map<String, String> _namaToko = {};
  String _cari = '';
  bool _proses = false;
  String? _pesan;

  ApiService get _api => ref.read(apiServiceProvider);

  @override
  void initState() {
    super.initState();
    final sini = ref.read(authProvider).user?.storeId ?? '';
    _api.get('/antar-toko/list-orderan', query: {'ke': sini}).then((d) {
      if (mounted) setState(() => _list = (d as List).cast<Map<String, dynamic>>());
    }).catchError((Object e) {
      if (mounted) setState(() => _pesan = '$e');
    });
  }

  Future<void> _pilihToko(Map<String, dynamic> x) async {
    final pm = x['produk_merk_id'] as String;
    final hasil = await showDialog<Map<String, int>>(
      context: context,
      builder: (_) => _DialogPilihToko(x: x, awal: _order[pm] ?? const {}, namaToko: _namaToko),
    );
    if (hasil != null) setState(() => hasil.isEmpty ? _order.remove(pm) : _order[pm] = hasil);
  }

  Future<void> _kirim() async {
    final items = [
      for (final e in _order.entries)
        for (final t in e.value.entries)
          if (t.value > 0) {'ke_store_id': t.key, 'produk_merk_id': e.key, 'qty': t.value},
    ];
    if (items.isEmpty) return setState(() => _pesan = 'Pilih toko & jumlah untuk minimal satu barang');
    if (!await konfirmasi(context,
        judul: 'Apakah sudah benar?', pesan: 'Minta ${items.length} baris barang ke cabang.')) {
      return;
    }
    setState(() => _proses = true);
    try {
      await _api.post('/antar-toko/permintaan', {'items': items});
      if (!mounted) return;
      tampilkanInfo(context, 'Permintaan terkirim ke cabang');
      Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _pesan = e.message);
    } finally {
      if (mounted) setState(() => _proses = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final q = _cari.toLowerCase();
    final rows = (_list ?? const <Map<String, dynamic>>[])
        .where((x) => q.isEmpty || '${x['nama']} ${x['mobil']} ${x['merk']}'.toLowerCase().contains(q))
        .toList();
    return AlertDialog(
      title: const Text('Order/Minta Barang dari Toko Cabang'),
      content: SizedBox(
        width: 960,
        height: 500,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            const Text('Stok barang toko ini (di bawah stok ideal)', style: TextStyle(fontWeight: FontWeight.w600)),
            const Spacer(),
            KotakCari(hint: 'Pencarian...', lebar: 240, onCari: (v) => setState(() => _cari = v)),
          ]),
          if (_pesan != null) Text(_pesan!, style: const TextStyle(color: _merah)),
          const SizedBox(height: 10),
          Expanded(
            child: _list == null
                ? const Center(child: CircularProgressIndicator())
                : AppTable<Map<String, dynamic>>(
                    kolom: const [
                      Kolom('', flex: 1, align: TextAlign.center),
                      Kolom('Nama', flex: 4),
                      Kolom('Mobil', flex: 3),
                      Kolom('Merk', flex: 2),
                      Kolom('Total Stok', flex: 2, align: TextAlign.center),
                      Kolom('Total Stok Ideal', flex: 2, align: TextAlign.center),
                      Kolom('Pilih Toko', flex: 4),
                      Kolom('Jumlah Order', flex: 2, align: TextAlign.center),
                    ],
                    rows: rows,
                    kosong: 'Semua stok toko ini sudah sesuai stok ideal',
                    onTapRow: (x, _) => _pilihToko(x),
                    sel: (x, _) {
                      final o = _order[x['produk_merk_id']] ?? const {};
                      final total = o.values.fold<int>(0, (s, v) => s + v);
                      return [
                        Icon(total > 0 ? Icons.check_box : Icons.check_box_outline_blank,
                            size: 20, color: total > 0 ? AppColors.success : AppColors.textSecondary),
                        Sel('${x['nama']}', tebal: true),
                        Sel(_teks(x['mobil'])),
                        Sel('${x['merk']}'),
                        Sel('${x['stok']}'),
                        Sel('${x['stok_ideal']}'),
                        Sel(o.isEmpty
                            ? 'klik untuk pilih toko'
                            : o.entries.map((e) => '${_namaToko[e.key]} ${e.value}').join(', ')),
                        Sel(total > 0 ? '$total' : '-', tebal: true),
                      ];
                    },
                  ),
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _proses || _order.isEmpty ? null : _kirim, child: const Text('Minta/Order Barang')),
      ],
    );
  }
}

/// Popup "Pilih Toko Cabang": stok tiap cabang (stok/ideal) dan jumlah yang diminta dari masing-masing.
class _DialogPilihToko extends ConsumerStatefulWidget {
  final Map<String, dynamic> x;
  final Map<String, int> awal;
  final Map<String, String> namaToko;

  const _DialogPilihToko({required this.x, required this.awal, required this.namaToko});

  @override
  ConsumerState<_DialogPilihToko> createState() => _DialogPilihTokoState();
}

class _DialogPilihTokoState extends ConsumerState<_DialogPilihToko> {
  List<Map<String, dynamic>>? _cabang;
  int _ideal = 0;
  final Map<String, TextEditingController> _c = {};

  @override
  void initState() {
    super.initState();
    ref.read(apiServiceProvider).get('/antar-toko/stok-regional/${widget.x['produk_merk_id']}').then((d) {
      if (!mounted) return;
      final m = d as Map<String, dynamic>;
      setState(() {
        _ideal = (m['stok_ideal'] as num).toInt();
        _cabang = [
          for (final t in (m['toko'] as List).cast<Map<String, dynamic>>())
            if (t['tipe'] == 'cabang') t,
        ];
        for (final t in _cabang!) {
          widget.namaToko[t['id'] as String] = '${t['nama']}';
          final v = widget.awal[t['id']];
          _c[t['id'] as String] = TextEditingController(text: v == null ? '' : '$v');
        }
      });
    });
  }

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text('Pilih Toko Cabang — ${widget.x['nama']} ${widget.x['merk']}'),
        content: SizedBox(
          width: 520,
          child: _cabang == null
              ? const SizedBox(height: 80, child: Center(child: CircularProgressIndicator()))
              : Panel(
                  child: AppTable<Map<String, dynamic>>(
                    shrinkWrap: true,
                    kolom: const [
                      Kolom('Toko', flex: 4),
                      Kolom('Total Stok', flex: 3, align: TextAlign.center),
                      Kolom('Jumlah Order', flex: 3, align: TextAlign.center),
                    ],
                    rows: _cabang!,
                    kosong: 'Belum ada toko cabang',
                    sel: (t, _) => [
                      Sel('${t['nama']}', tebal: true),
                      Sel('${t['stok']} / $_ideal'),
                      Center(
                        child: SizedBox(
                          width: 80,
                          child: TextField(
                            controller: _c[t['id']],
                            textAlign: TextAlign.center,
                            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                            decoration: InputDecoration(isDense: true, hintText: '0', helperText: 'maks ${t['stok']}'),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.pop(context, {
              for (final e in _c.entries)
                if ((int.tryParse(e.value.text) ?? 0) > 0) e.key: int.parse(e.value.text),
            }),
            child: const Text('Selesai'),
          ),
        ],
      );
}

// ================================================================ CABANG

/// Order Barang Manual (hal. 70): permintaan ke toko pusat, masuk ke List Orderan pusat.
Future<bool> orderBarangManual(BuildContext context, WidgetRef ref) async {
  final items = await showDialog<List<Map<String, dynamic>>>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const DialogPilihBarang(
      judul: 'Tambah Orderan Barang Manual',
      tombol: 'Tambah Orderan',
      bolehManual: true,
      yaKonfirmasi: 'Ya, Tambah Orderan',
    ),
  );
  if (items == null || items.isEmpty || !context.mounted) return false;
  try {
    await ref.read(apiServiceProvider).post('/antar-toko/permintaan', {'items': items});
    if (context.mounted) tampilkanInfo(context, 'Orderan terkirim ke toko pusat');
    return true;
  } catch (e) {
    if (context.mounted) tampilkanError(context, e);
    return false;
  }
}

/// Retur/kirim Barang ke toko pusat (hal. 71): surat kirim jenis retur, stok toko ini langsung berkurang.
Future<bool> returKePusat(BuildContext context, WidgetRef ref) async {
  final items = await showDialog<List<Map<String, dynamic>>>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const DialogPilihBarang(
      judul: 'Retur/kirim Barang ke Toko Pusat',
      tombol: 'Retur',
      batasStok: true,
      yaKonfirmasi: 'Ya, kirim/Retur',
    ),
  );
  if (items == null || items.isEmpty || !context.mounted) return false;
  try {
    final d = await ref.read(apiServiceProvider).post('/antar-toko/retur', {'items': items}) as Map<String, dynamic>;
    if (context.mounted) tampilkanInfo(context, 'Surat retur ${d['no_kirim']} dibuat. Stok toko ini sudah dikurangi.');
    return true;
  } catch (e) {
    if (context.mounted) tampilkanError(context, e);
    return false;
  }
}

/// Export File Orderan: permintaan toko ini yang masih menunggu → .xlsx (kolom Kode & Jumlah bisa langsung
/// di-import di Orderan dalam proses pusat).
Future<void> exportOrderan(BuildContext context, WidgetRef ref) async {
  try {
    final d = (await ref.read(apiServiceProvider).get('/antar-toko/permintaan', query: {'arah': 'keluar'}) as List)
        .cast<Map<String, dynamic>>();
    if (d.isEmpty) {
      if (context.mounted) tampilkanInfo(context, 'Tidak ada orderan yang menunggu');
      return;
    }
    final path = await exportExcel(
      nama: 'Orderan ke pusat',
      header: const ['Barang', 'Mobil', 'Merk', 'Kode', 'Jumlah', 'Tanggal'],
      rows: [
        for (final x in d)
          ['${x['nama']}', '${x['mobil']}', '${x['merk']}', '${x['kode']}', x['qty'], '${x['tanggal']}'],
      ],
    );
    if (context.mounted) tampilkanInfo(context, 'Disimpan: $path');
  } catch (e) {
    if (context.mounted) tampilkanError(context, e);
  }
}

/// Permintaan Barang Toko Pusat (hal. 70): daftar permintaan pusat ke toko ini; ceklis + jumlah → Kirim Barang.
class DialogPermintaanPusat extends ConsumerStatefulWidget {
  const DialogPermintaanPusat({super.key});

  @override
  ConsumerState<DialogPermintaanPusat> createState() => _DialogPermintaanPusatState();
}

class _DialogPermintaanPusatState extends ConsumerState<DialogPermintaanPusat> {
  List<Map<String, dynamic>>? _list;
  final Set<String> _ceklis = {};
  final Map<String, TextEditingController> _qty = {};
  bool _proses = false;
  String? _pesan;

  ApiService get _api => ref.read(apiServiceProvider);

  @override
  void initState() {
    super.initState();
    _api.get('/antar-toko/permintaan', query: {'arah': 'masuk'}).then((d) {
      if (!mounted) return;
      setState(() {
        _list = (d as List).cast<Map<String, dynamic>>();
        for (final x in _list!) {
          final bisa = (x['stok_sini'] as num).toInt();
          final minta = (x['qty'] as num).toInt();
          _qty[x['id'] as String] = TextEditingController(text: '${minta < bisa ? minta : bisa}');
        }
      });
    }).catchError((Object e) {
      if (mounted) setState(() => _pesan = '$e');
    });
  }

  @override
  void dispose() {
    for (final c in _qty.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _kirim() async {
    if (_ceklis.isEmpty) return setState(() => _pesan = 'Ceklis barang yang dikirim');
    if (!await konfirmasi(context, judul: 'Apakah sudah benar?', ya: 'Ya, kirim barang')) return;
    setState(() {
      _proses = true;
      _pesan = null;
    });
    try {
      final d = await _api.post('/antar-toko/permintaan/kirim', {
        'ids': _ceklis.toList(),
        'qty': {for (final id in _ceklis) id: int.tryParse(_qty[id]!.text) ?? 0},
      }) as Map<String, dynamic>;
      if (!mounted) return;
      tampilkanInfo(context, 'Surat kirim ${d['no_kirim']} ke pusat dibuat');
      Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _pesan = e.message);
    } finally {
      if (mounted) setState(() => _proses = false);
    }
  }

  Future<void> _tolak(Map<String, dynamic> x) async {
    if (!await konfirmasi(context, judul: 'Tolak permintaan ini?', ya: 'Ya, Tolak', bahaya: true)) return;
    try {
      await _api.post('/antar-toko/permintaan/${x['id']}/batal');
      if (mounted) setState(() => _list!.remove(x));
    } on ApiException catch (e) {
      if (mounted) setState(() => _pesan = e.message);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Permintaan Barang Toko Pusat'),
        content: SizedBox(
          width: 980,
          height: 440,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (_pesan != null) Text(_pesan!, style: const TextStyle(color: _merah)),
            Expanded(
              child: _list == null
                  ? const Center(child: CircularProgressIndicator())
                  : AppTable<Map<String, dynamic>>(
                      kolom: const [
                        Kolom('', flex: 1, align: TextAlign.center),
                        Kolom('Barang', flex: 4),
                        Kolom('Mobil', flex: 3),
                        Kolom('Merk', flex: 2),
                        Kolom('Kode Barcode', flex: 3),
                        Kolom('Tanggal Barang Masuk', flex: 3),
                        Kolom('Diminta', flex: 2, align: TextAlign.center),
                        Kolom('Jumlah kirim', flex: 2, align: TextAlign.center),
                        Kolom('', flex: 1, align: TextAlign.center),
                      ],
                      rows: _list!,
                      kosong: 'Tidak ada permintaan dari toko pusat',
                      sel: (x, _) {
                        final id = x['id'] as String;
                        final manual = x['manual'] == true;
                        return [
                          Checkbox(
                            value: _ceklis.contains(id),
                            onChanged:
                                manual ? null : (v) => setState(() => v == true ? _ceklis.add(id) : _ceklis.remove(id)),
                          ),
                          Sel('${x['nama']}${manual ? '  (manual)' : ''}', tebal: true),
                          Sel(_teks(x['mobil'])),
                          Sel(_teks(x['merk'])),
                          Sel(_teks(x['barcode'])),
                          Sel(_teks(tanggal(x['tanggal_masuk']))),
                          Sel('${x['qty']}  (stok ${x['stok_sini']})'),
                          Center(
                            child: SizedBox(
                              width: 70,
                              child: TextField(
                                controller: _qty[id],
                                enabled: !manual,
                                textAlign: TextAlign.center,
                                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                                decoration: const InputDecoration(isDense: true),
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Tolak',
                            onPressed: () => _tolak(x),
                            icon: const Icon(Icons.block, size: 18, color: _merah),
                          ),
                        ];
                      },
                    ),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Batal')),
          FilledButton(onPressed: _proses || _ceklis.isEmpty ? null : _kirim, child: const Text('Kirim Barang')),
        ],
      );
}
