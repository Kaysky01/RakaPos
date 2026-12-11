import 'dart:convert';

import 'package:excel/excel.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../katalog/models.dart';
import '../katalog/ui.dart';
import '../providers/auth_provider.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../util/format.dart';
import '../widgets/app_table.dart';
import '../widgets/dialogs.dart';
import 'antar_toko_screen.dart';

/// Laba per unit untuk ditampilkan / diisi ulang: "10%" atau "1.000" (kosong kalau 0).
String teksLaba(num laba, num persen) {
  if (persen > 0) return '${persen == persen.roundToDouble() ? persen.toInt() : persen}%';
  return laba > 0 ? angka(laba) : '';
}

/// Antar Toko → Orderan dalam proses (PDF hal. 66-67): daftar barang yang disiapkan untuk satu cabang sebelum
/// dikirim. Tersimpan di server (tidak hilang kalau aplikasi ditutup); stok baru berkurang saat Kirim Barang.
class OrderanProses extends ConsumerStatefulWidget {
  final List<({String id, String nama})> tujuan;

  /// Dipanggil setelah surat kirim dibuat (daftar surat kirim perlu dimuat ulang).
  final VoidCallback onTerkirim;

  const OrderanProses({super.key, required this.tujuan, required this.onTerkirim});

  @override
  ConsumerState<OrderanProses> createState() => _OrderanProsesState();
}

class _OrderanProsesState extends ConsumerState<OrderanProses> {
  late String _ke = widget.tujuan.first.id;
  List<Map<String, dynamic>> _list = const [];
  final Set<String> _ceklis = {};
  String _cari = '';
  bool _loading = true;
  bool _proses = false;
  Object? _error;
  final _scan = TextEditingController();
  final _fokusScan = FocusNode();

  ApiService get _api => ref.read(apiServiceProvider);
  String get _namaKe => widget.tujuan.firstWhere((t) => t.id == _ke).nama;

  @override
  void initState() {
    super.initState();
    _muat();
  }

  @override
  void dispose() {
    _scan.dispose();
    _fokusScan.dispose();
    super.dispose();
  }

  void _isi(Object? d) {
    _list = (d as List).cast<Map<String, dynamic>>();
    final ada = {for (final x in _list) x['id'] as String};
    _ceklis.retainWhere(ada.contains);
  }

  Future<void> _muat() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final d = await _api.get('/antar-toko/draft', query: {'ke': _ke});
      if (mounted) setState(() => _isi(d));
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Jalankan aksi ke server; hasilnya daftar terbaru (atau map berisi items).
  Future<Map<String, dynamic>?> _jalankan(Future<dynamic> Function() aksi) async {
    setState(() => _proses = true);
    try {
      final d = await aksi();
      if (!mounted) return null;
      setState(() => _isi(d is Map<String, dynamic> && d.containsKey('items') ? d['items'] : d));
      return d is Map<String, dynamic> ? d : null;
    } catch (e) {
      if (mounted) tampilkanError(context, e);
      return null;
    } finally {
      if (mounted) setState(() => _proses = false);
    }
  }

  // ------------------------------------------------------------ scan, manual, import

  Future<void> _scanKode(String kode) async {
    kode = kode.trim();
    _scan.clear();
    _fokusScan.requestFocus();
    if (kode.isEmpty) return;
    final d = await _jalankan(() => _api.post('/antar-toko/draft/import', {
          'ke_store_id': _ke,
          'baris': [
            {'kode': kode, 'qty': 1},
          ],
        }));
    if (d != null && mounted && (d['gagal'] as List).isNotEmpty) {
      tampilkanError(context, (d['gagal'] as List).first['alasan']);
    }
  }

  Future<void> _manual() async {
    final items = await showDialog<List<Map<String, dynamic>>>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const DialogPilihBarang(),
    );
    if (items == null || items.isEmpty) return;
    await _jalankan(() => _api.post('/antar-toko/draft', {'ke_store_id': _ke, 'items': items}));
  }

  Future<void> _import() async {
    final file = await openFile(acceptedTypeGroups: [
      const XTypeGroup(label: 'Excel / CSV', extensions: ['xlsx', 'csv']),
    ]);
    if (file == null) return;
    List<({String kode, int qty})> baris;
    try {
      baris = bacaFileOrderan(file.name, await file.readAsBytes());
    } catch (e) {
      if (mounted) tampilkanError(context, 'File tidak bisa dibaca: $e');
      return;
    }
    if (!mounted) return;
    if (baris.isEmpty) {
      return tampilkanError(context, 'Tidak ada baris barang. Kolom: Kode / Barcode, Jumlah.');
    }
    final total = baris.fold<int>(0, (s, b) => s + b.qty);
    if (!await konfirmasi(context,
        judul: 'Import ${baris.length} baris ($total barang) ke orderan $_namaKe?',
        pesan: 'Barang yang sudah ada di daftar jumlahnya ditambah.')) {
      return;
    }
    final d = await _jalankan(() => _api.post('/antar-toko/draft/import', {
          'ke_store_id': _ke,
          'baris': [
            for (final b in baris) {'kode': b.kode, 'qty': b.qty},
          ],
        }));
    if (d == null || !mounted) return;
    final gagal = (d['gagal'] as List).cast<Map<String, dynamic>>();
    if (gagal.isEmpty) {
      tampilkanInfo(context, '${d['masuk']} baris masuk ke orderan.');
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${d['masuk']} baris masuk, ${gagal.length} dilewati'),
        content: SizedBox(
          width: 460,
          height: 260,
          child: ListView(children: [
            for (final g in gagal) Text('Baris ${g['baris']}  ·  ${g['kode']}  —  ${g['alasan']}'),
          ]),
        ),
        actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Tutup'))],
      ),
    );
  }

  // ------------------------------------------------------------ edit, hapus, laba, kirim

  Future<void> _menu(Map<String, dynamic> x, Offset pos) async {
    final p = await menuAksi<String>(context, pos, const [('edit', 'Edit'), ('hapus', 'Hapus')]);
    if (!mounted) return;
    if (p == 'edit') {
      final b = await showDialog<Map<String, dynamic>>(context: context, builder: (_) => _DialogEdit(x: x));
      if (b != null) await _jalankan(() => _api.put('/antar-toko/draft/${x['id']}', b));
    } else if (p == 'hapus') {
      if (await konfirmasiHapus(context, pesan: '${x['nama']} ${x['merk']} (${x['qty']})')) {
        await _jalankan(() => _api.delete('/antar-toko/draft/${x['id']}'));
      }
    }
  }

  Future<void> _labaMassal() async {
    final ids = _ceklis.toList();
    final aturan = await showDialog<List<Map<String, dynamic>>>(
      context: context,
      builder: (_) => _DialogLabaMassal(jumlah: ids.isEmpty ? _list.length : ids.length, semua: ids.isEmpty),
    );
    if (aturan == null) return;
    final d =
        await _jalankan(() => _api.post('/antar-toko/draft/laba', {'ke_store_id': _ke, 'ids': ids, 'aturan': aturan}));
    if (d != null && mounted) {
      final lewat = d['dilewati'] as int;
      tampilkanInfo(context,
          'Laba diterapkan ke ${d['diubah']} barang${lewat > 0 ? ', $lewat barang modalnya di luar rentang' : ''}.');
    }
  }

  Future<void> _kirim() async {
    final pilih = _ceklis.isEmpty ? _list : _list.where((x) => _ceklis.contains(x['id'])).toList();
    final kurang = pilih.where((x) => (x['qty'] as num) > (x['stok_sini'] as num)).toList();
    if (kurang.isNotEmpty) {
      return tampilkanError(
          context, 'Stok toko ini kurang untuk ${kurang.map((x) => '${x['nama']} ${x['merk']}').join(', ')}');
    }
    final info = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _DialogInfoKirim(
        judul: 'Kirim ${pilih.fold<int>(0, (s, x) => s + (x['qty'] as num).toInt())} barang ke $_namaKe',
        totalJual: pilih.fold<int>(0, (s, x) => s + (x['total_jual'] as num).toInt()),
      ),
    );
    if (info == null || !mounted) return;
    if (!await konfirmasi(context,
        judul: 'Apakah sudah benar?',
        pesan: 'Stok toko ini langsung berkurang. Stok $_namaKe bertambah setelah mereka menekan Terima.')) {
      return;
    }
    setState(() => _proses = true);
    try {
      final d = await _api.post('/antar-toko/draft/kirim', {
        'ke_store_id': _ke,
        'ids': _ceklis.toList(),
        ...info,
      }) as Map<String, dynamic>;
      if (!mounted) return;
      tampilkanInfo(context, 'Surat kirim ${d['no_kirim']} dibuat. Stok toko ini sudah dikurangi.');
      _ceklis.clear();
      widget.onTerkirim();
      await _muat();
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    } finally {
      if (mounted) setState(() => _proses = false);
    }
  }

  // ------------------------------------------------------------ tampilan

  @override
  Widget build(BuildContext context) {
    final q = _cari.toLowerCase();
    final rows = q.isEmpty
        ? _list
        : _list
            .where((x) => '${x['nama']} ${x['mobil']} ${x['merk']} ${x['barcode']}'.toLowerCase().contains(q))
            .toList();
    final pilih = _ceklis.isEmpty ? _list : _list.where((x) => _ceklis.contains(x['id'])).toList();
    int jml(String k) => pilih.fold<int>(0, (s, x) => s + (x[k] as num).toInt());
    final semua = _list.isNotEmpty && _ceklis.length == _list.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SizedBox(
              width: 220,
              child: DropdownButtonFormField<String>(
                initialValue: _ke,
                decoration: const InputDecoration(labelText: 'Pilih toko', isDense: true),
                items: [for (final t in widget.tujuan) DropdownMenuItem(value: t.id, child: Text(t.nama))],
                onChanged: (v) {
                  if (v == null || v == _ke) return;
                  _ke = v;
                  _ceklis.clear();
                  _muat();
                },
              ),
            ),
            SizedBox(
              width: 230,
              child: TextField(
                controller: _scan,
                focusNode: _fokusScan,
                enabled: !_proses,
                decoration: const InputDecoration(
                  labelText: 'Scan barcode',
                  hintText: 'scan = jumlah +1',
                  isDense: true,
                  prefixIcon: Icon(Icons.qr_code_scanner, size: 18),
                ),
                onSubmitted: _scanKode,
              ),
            ),
            KotakCari(hint: 'Cari di daftar...', lebar: 220, onCari: (v) => setState(() => _cari = v)),
            OutlinedButton.icon(
              onPressed: _proses ? null : _manual,
              icon: const Icon(Icons.playlist_add, size: 18),
              label: const Text('Tambah Orderan Manual'),
            ),
            OutlinedButton.icon(
              onPressed: _proses ? null : _import,
              icon: const Icon(Icons.upload_file, size: 18),
              label: const Text('Import File Orderan'),
            ),
            OutlinedButton.icon(
              onPressed: _proses || _list.isEmpty ? null : _labaMassal,
              icon: const Icon(Icons.percent, size: 18),
              label: const Text('Terapkan Laba Massal'),
            ),
            IconButton(tooltip: 'Muat ulang', onPressed: _muat, icon: const Icon(Icons.refresh)),
          ],
        ),
        const SizedBox(height: 12),
        Expanded(
          child: Panel(
            child: _error != null
                ? Center(child: TextButton(onPressed: _muat, child: Text('$_error  ·  Coba lagi')))
                : _loading && _list.isEmpty
                    ? const Center(child: CircularProgressIndicator())
                    : AppTable<Map<String, dynamic>>(
                        kolom: const [
                          Kolom('', flex: 1, align: TextAlign.center),
                          Kolom('Barang', flex: 4),
                          Kolom('Mobil', flex: 3),
                          Kolom('Merk', flex: 2),
                          Kolom('Jumlah', flex: 2, align: TextAlign.center),
                          Kolom('Barcode', flex: 3),
                          Kolom('Modal', flex: 2, align: TextAlign.right),
                          Kolom('Laba', flex: 2, align: TextAlign.right),
                          Kolom('Jual', flex: 2, align: TextAlign.right),
                        ],
                        rows: rows,
                        kosong: 'Belum ada barang. Scan barcode, Tambah Orderan Manual, atau Import File Orderan.',
                        onTapRow: (x, pos) => _menu(x, pos),
                        sel: (x, _) {
                          final kurang = (x['qty'] as num) > (x['stok_sini'] as num);
                          final modal = (x['modal'] as num).toInt(), jual = (x['jual'] as num).toInt();
                          final teks = teksLaba(x['laba'] as num, x['laba_persen'] as num);
                          return [
                            Checkbox(
                              value: _ceklis.contains(x['id']),
                              onChanged: (v) =>
                                  setState(() => v == true ? _ceklis.add(x['id'] as String) : _ceklis.remove(x['id'])),
                            ),
                            Sel('${x['nama']}', tebal: true),
                            Sel('${x['mobil']}'.isEmpty ? '-' : '${x['mobil']}'),
                            Sel('${x['merk']}'),
                            Tooltip(
                              message: 'Stok toko ini ${x['stok_sini']}',
                              child: Sel(kurang ? '${x['qty']}  (stok ${x['stok_sini']})' : '${x['qty']}',
                                  tebal: true, warna: kurang ? const Color(0xFFDC2626) : null),
                            ),
                            Sel('${x['barcode']}'.isEmpty ? '-' : '${x['barcode']}'),
                            Sel(rupiah(modal)),
                            Sel(teks.endsWith('%') ? '${rupiah(jual - modal)} ($teks)' : rupiah(jual - modal)),
                            Sel(rupiah(jual), tebal: true),
                          ];
                        },
                      ),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            OutlinedButton.icon(
              onPressed: _list.isEmpty
                  ? null
                  : () => setState(() => semua ? _ceklis.clear() : _ceklis.addAll(_list.map((x) => x['id'] as String))),
              icon: Icon(semua ? Icons.check_box : Icons.check_box_outline_blank, size: 18),
              label: Text(semua ? 'Batal ceklis' : 'Ceklis semua'),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Text(
                '${_ceklis.isEmpty ? 'Semua' : '${_ceklis.length} diceklis'}: ${pilih.length} jenis · '
                '${angka(jml('qty'))} barang · modal ${rupiah(jml('total_modal'))} · '
                'laba ${rupiah(jml('total_jual') - jml('total_modal'))} · jual ${rupiah(jml('total_jual'))}',
                style: const TextStyle(fontSize: 13, color: AppColors.textSecondary),
              ),
            ),
            FilledButton.icon(
              onPressed: _proses || _list.isEmpty ? null : _kirim,
              icon: const Icon(Icons.local_shipping_outlined, size: 18),
              label: Text(_ceklis.isEmpty ? 'Kirim Barang (semua)' : 'Kirim Barang (${_ceklis.length})'),
            ),
          ],
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------- import file

/// File orderan: .xlsx (sheet pertama) atau .csv (pemisah , atau ;). Kolom: Kode / Barcode, Jumlah.
/// Baris judul (kalau ada) dikenali dari kata "kode"/"barcode"/"sku" dan "jumlah"/"qty"; tanpa judul = kolom 1 & 2.
List<({String kode, int qty})> bacaFileOrderan(String nama, List<int> bytes) {
  final List<List<String>> sel;
  if (nama.toLowerCase().endsWith('.csv')) {
    final teks = utf8.decode(bytes, allowMalformed: true).replaceFirst('﻿', '');
    sel = [
      for (final l in const LineSplitter().convert(teks))
        if (l.trim().isNotEmpty) l.split(l.contains(';') ? ';' : ',').map((s) => s.replaceAll('"', '').trim()).toList(),
    ];
  } else {
    final excel = Excel.decodeBytes(bytes);
    if (excel.tables.isEmpty) return const [];
    String teks(Data? d) {
      final v = d?.value;
      if (v == null) return '';
      if (v is double && v == v.roundToDouble()) return v.toInt().toString();
      return v.toString().trim();
    }

    sel = [for (final r in excel.tables.values.first.rows) r.map(teks).toList()];
  }
  var kKode = 0, kQty = 1, mulai = 0;
  for (var i = 0; i < sel.length && i < 5; i++) {
    final j = sel[i].map((s) => s.toLowerCase()).toList();
    final k = j.indexWhere((s) => s.contains('barcode') || s.contains('kode') || s == 'sku');
    final q = j.indexWhere((s) => s.contains('jumlah') || s == 'qty');
    if (k >= 0) {
      kKode = k;
      kQty = q >= 0 ? q : k + 1;
      mulai = i + 1;
      break;
    }
  }
  return [
    for (final r in sel.skip(mulai))
      if (r.length > kKode && r[kKode].isNotEmpty)
        (
          kode: r[kKode],
          qty: r.length > kQty ? (int.tryParse(r[kQty].replaceAll(RegExp(r'[^0-9]'), '')) ?? 1) : 1,
        ),
  ];
}

// ---------------------------------------------------------------- Tambah Orderan Barang Manual

class _Calon {
  final String pm, nama, mobil, merk;
  String barcode;
  final int stok;
  int qty = 0;

  _Calon(this.pm, this.nama, this.mobil, this.merk, this.stok, {this.barcode = ''});
}

/// Popup pilih barang + jumlah (cari nama / scan barcode +1). Hasil: [{produk_merk_id, qty}] dan, kalau
/// [bolehManual], [{nama_manual, qty}] untuk barang yang ditulis manual. Dipakai Tambah Orderan Manual (pusat),
/// Order Barang Manual & Retur/kirim Barang (cabang).
class DialogPilihBarang extends ConsumerStatefulWidget {
  final String judul;
  final String tombol;
  final bool bolehManual;

  /// Jumlah tidak boleh melebihi stok toko ini (retur).
  final bool batasStok;

  /// Judul popup "Apakah sudah benar?" sebelum hasil dikembalikan (null = tanpa konfirmasi).
  final String? yaKonfirmasi;

  const DialogPilihBarang({
    super.key,
    this.judul = 'Tambah Orderan Barang Manual',
    this.tombol = 'Selesai',
    this.bolehManual = false,
    this.batasStok = false,
    this.yaKonfirmasi,
  });

  @override
  ConsumerState<DialogPilihBarang> createState() => _DialogPilihBarangState();
}

class _DialogPilihBarangState extends ConsumerState<DialogPilihBarang> {
  final _q = TextEditingController();
  final _fokus = FocusNode();
  final List<_Calon> _dipilih = [];
  List<_Calon> _hasil = const [];
  bool _mencari = false;
  String? _pesan;

  ApiService get _api => ref.read(apiServiceProvider);
  String? get _sini => ref.read(authProvider).user?.storeId;

  @override
  void dispose() {
    _q.dispose();
    _fokus.dispose();
    super.dispose();
  }

  /// Enter: kalau teks adalah barcode/SKU → barang itu +1 (scan). Selain itu cari nama di katalog.
  Future<void> _cari(String q) async {
    q = q.trim();
    if (q.isEmpty) return;
    setState(() {
      _mencari = true;
      _pesan = null;
    });
    try {
      if (!q.contains(' ')) {
        try {
          final d = await _api.get('/antar-toko/barang', query: {'kode': q}) as Map<String, dynamic>;
          if (!mounted) return;
          final pm = d['produk_merk_id'] as String;
          setState(() {
            var c = _dipilih.where((x) => x.pm == pm).firstOrNull;
            if (c == null) {
              c = _Calon(pm, '${d['nama']}', '${d['mobil']}', '${d['merk']}', (d['stok'] as num).toInt(), barcode: q);
              _dipilih.insert(0, c);
              _hasil = _hasil.where((x) => x.pm != pm).toList();
            }
            if (!widget.batasStok || c.qty < c.stok) c.qty++;
          });
          _q.clear();
          return;
        } on ApiException catch (e) {
          if (e.status != 404 && e.status != 400) rethrow;
        }
      }
      final d = await _api.get('/katalog', query: {'tampilan': 'perjelas', 'q': q, 'stok': 'per-toko'})
          as Map<String, dynamic>;
      if (!mounted) return;
      final sudah = {for (final x in _dipilih) x.pm};
      final rows = [for (final r in (d['rows'] as List).cast<Map<String, dynamic>>()) KatalogRow.fromJson(r)];
      setState(() => _hasil = [
            for (final r in rows)
              if (r.produkMerkId != null)
                if (!sudah.contains(r.produkMerkId))
                  _Calon(r.produkMerkId!, r.nama, r.mobil, r.merk, r.stokToko[_sini] ?? 0)
                else
                  ...[]
              else
                for (final a in r.anggota)
                  if (!sudah.contains(a.produkMerkId)) _Calon(a.produkMerkId, r.nama, r.mobil, a.merk, a.totalStok),
          ]);
    } catch (e) {
      if (mounted) setState(() => _pesan = e is ApiException ? e.message : '$e');
    } finally {
      if (mounted) setState(() => _mencari = false);
      _fokus.requestFocus();
    }
  }

  void _ubah(_Calon c, int v) => setState(() {
        c.qty = v < 0 ? 0 : (widget.batasStok && c.pm.isNotEmpty && v > c.stok ? c.stok : v);
        if (c.qty > 0 && !_dipilih.contains(c)) {
          _dipilih.add(c);
          _hasil = _hasil.where((x) => x != c).toList();
        }
      });

  Future<void> _tulisManual() async {
    final c = TextEditingController();
    final nama = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Tulis Barang Manual'),
        content: SizedBox(
          width: 380,
          child: TextField(
            controller: c,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Nama barang', hintText: 'mis. Oli Shell 1L'),
            onSubmitted: (v) => Navigator.pop(ctx, v),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Batal')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: const Text('Tambah')),
        ],
      ),
    );
    c.dispose();
    if (nama == null || nama.trim().isEmpty) return;
    setState(() => _dipilih.insert(0, _Calon('', nama.trim(), '', '(manual)', 0)..qty = 1));
  }

  Future<void> _selesai() async {
    final hasil = [
      for (final c in _dipilih)
        if (c.qty > 0)
          if (c.pm.isEmpty) {'nama_manual': c.nama, 'qty': c.qty} else {'produk_merk_id': c.pm, 'qty': c.qty},
    ];
    if (widget.yaKonfirmasi != null &&
        !await konfirmasi(context, judul: 'Apakah sudah benar?', ya: widget.yaKonfirmasi!)) {
      return;
    }
    if (mounted) Navigator.pop(context, hasil);
  }

  @override
  Widget build(BuildContext context) {
    final rows = [..._dipilih, ..._hasil];
    final total = _dipilih.fold<int>(0, (s, x) => s + x.qty);
    return AlertDialog(
      title: Text(widget.judul),
      content: SizedBox(
        width: 860,
        height: 480,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _q,
              focusNode: _fokus,
              autofocus: true,
              decoration: InputDecoration(
                labelText: 'Pencarian',
                hintText: 'Ketik nama barang lalu Enter, atau scan barcode (jumlah +1 per scan)',
                isDense: true,
                prefixIcon: const Icon(Icons.search, size: 18),
                suffixIcon: _mencari
                    ? const Padding(
                        padding: EdgeInsets.all(12),
                        child: SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                      )
                    : null,
              ),
              onSubmitted: _cari,
            ),
            if (widget.bolehManual)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: _tulisManual,
                  icon: const Icon(Icons.edit_note, size: 18),
                  label: const Text('Tulis Barang Manual (tidak ada di katalog)'),
                ),
              ),
            if (_pesan != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(_pesan!, style: const TextStyle(color: Color(0xFFDC2626), fontSize: 13)),
              ),
            const SizedBox(height: 10),
            Expanded(
              child: AppTable<_Calon>(
                kolom: const [
                  Kolom('', flex: 1, align: TextAlign.center),
                  Kolom('Barang', flex: 4),
                  Kolom('Mobil', flex: 3),
                  Kolom('Merk', flex: 2),
                  Kolom('Barcode', flex: 3),
                  Kolom('Stok sini', flex: 2, align: TextAlign.center),
                  Kolom('Jumlah', flex: 3, align: TextAlign.center),
                ],
                rows: rows,
                kosong: 'Cari barang atau scan barcode',
                sel: (c, _) => [
                  Icon(c.qty > 0 ? Icons.check_box : Icons.check_box_outline_blank,
                      size: 20, color: c.qty > 0 ? AppColors.success : AppColors.textSecondary),
                  Sel(c.nama, tebal: true),
                  Sel(c.mobil.isEmpty ? '-' : c.mobil),
                  Sel(c.merk),
                  Sel(c.barcode.isEmpty ? '-' : c.barcode),
                  Sel('${c.stok}', warna: c.qty > c.stok ? const Color(0xFFDC2626) : null),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        onPressed: c.qty > 0 ? () => _ubah(c, c.qty - 1) : null,
                        icon: const Icon(Icons.remove, size: 16),
                      ),
                      SizedBox(
                        width: 34,
                        child: Text('${c.qty}',
                            textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w600)),
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        onPressed: () => _ubah(c, c.qty + 1),
                        icon: const Icon(Icons.add, size: 16),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        Text('$total barang dipilih  ', style: const TextStyle(color: AppColors.textSecondary)),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Batal')),
        FilledButton(
          onPressed: total == 0 ? null : _selesai,
          child: Text(widget.tombol),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------- Edit Barang

class _DialogEdit extends StatefulWidget {
  final Map<String, dynamic> x;

  const _DialogEdit({required this.x});

  @override
  State<_DialogEdit> createState() => _DialogEditState();
}

class _DialogEditState extends State<_DialogEdit> {
  late final _qty = TextEditingController(text: '${widget.x['qty']}');
  late final _laba = TextEditingController(text: teksLaba(widget.x['laba'] as num, widget.x['laba_persen'] as num));

  @override
  void dispose() {
    _qty.dispose();
    _laba.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final x = widget.x;
    final stok = (x['stok_cabang'] as num).toInt(), ideal = (x['stok_ideal'] as num).toInt();
    final kosong = ideal > 0 ? '${(((ideal - stok).clamp(0, ideal)) * 100 / ideal).round()}%' : '-';
    Widget info(String label, String nilai) => Padding(
          padding: const EdgeInsets.only(right: 24),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: const TextStyle(fontSize: 12, color: AppColors.textSecondary)),
            Text(nilai, style: const TextStyle(fontWeight: FontWeight.w600)),
          ]),
        );
    return AlertDialog(
      title: const Text('Edit Barang'),
      content: SizedBox(
        width: 620,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(runSpacing: 10, children: [
              info('Barang', '${x['nama']}'),
              info('Mobil', '${x['mobil']}'.isEmpty ? '-' : '${x['mobil']}'),
              info('Merk', '${x['merk']}'),
              info('Total stok cabang', '$stok'),
              info('Total stok ideal', ideal > 0 ? '$ideal' : '-'),
              info('Kosong', kosong),
              info('Stok toko ini', '${x['stok_sini']}'),
            ]),
            const SizedBox(height: 16),
            Row(children: [
              SizedBox(
                width: 120,
                child: TextField(
                  controller: _qty,
                  autofocus: true,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: const InputDecoration(labelText: 'Jumlah', isDense: true),
                ),
              ),
              const SizedBox(width: 16),
              SizedBox(
                width: 200,
                child: TextField(
                  controller: _laba,
                  decoration:
                      const InputDecoration(labelText: 'Laba / unit', hintText: 'mis. 1.000 atau 10%', isDense: true),
                ),
              ),
            ]),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Batal')),
        FilledButton(
          onPressed: () {
            final qty = int.tryParse(_qty.text) ?? 0;
            if (qty < 1) return;
            final (laba, persen) = bacaLaba(_laba.text);
            Navigator.pop(context, {'qty': qty, 'laba': laba, 'laba_persen': persen});
          },
          child: const Text('Selesai'),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------- Terapkan Laba Massal

class _Rentang {
  final dari = TextEditingController();
  final sampai = TextEditingController();
  final laba = TextEditingController();

  _Rentang([Map<String, dynamic>? a]) {
    if (a == null) return;
    dari.text = angka(a['dari'] as num);
    sampai.text = (a['sampai'] as num) > 0 ? angka(a['sampai'] as num) : '';
    laba.text = teksLaba(a['laba'] as num, a['persen'] as num);
  }

  void dispose() {
    dari.dispose();
    sampai.dispose();
    laba.dispose();
  }

  Map<String, dynamic> get json {
    final (l, p) = bacaLaba(laba.text);
    return {'dari': parseRupiah(dari.text), 'sampai': parseRupiah(sampai.text), 'laba': l, 'persen': p};
  }
}

class _DialogLabaMassal extends ConsumerStatefulWidget {
  final int jumlah;
  final bool semua;

  const _DialogLabaMassal({required this.jumlah, required this.semua});

  @override
  ConsumerState<_DialogLabaMassal> createState() => _DialogLabaMassalState();
}

class _DialogLabaMassalState extends ConsumerState<_DialogLabaMassal> {
  List<Map<String, dynamic>> _setting = const [];
  String? _pilih;
  final List<_Rentang> _rentang = [_Rentang()];
  String? _pesan;

  ApiService get _api => ref.read(apiServiceProvider);

  @override
  void initState() {
    super.initState();
    _api.get('/antar-toko/laba-massal').then((d) {
      if (mounted) setState(() => _setting = (d as List).cast<Map<String, dynamic>>());
    }).catchError((_) {});
  }

  @override
  void dispose() {
    for (final r in _rentang) {
      r.dispose();
    }
    super.dispose();
  }

  void _pakai(String? id) {
    final s = _setting.where((x) => x['id'] == id).firstOrNull;
    setState(() {
      _pilih = id;
      if (s == null) return;
      for (final r in _rentang) {
        r.dispose();
      }
      _rentang
        ..clear()
        ..addAll([for (final a in (s['aturan'] as List).cast<Map<String, dynamic>>()) _Rentang(a)]);
    });
  }

  List<Map<String, dynamic>>? _aturan() {
    final a = [
      for (final r in _rentang)
        if (r.laba.text.trim().isNotEmpty) r.json,
    ];
    if (a.isEmpty) {
      setState(() => _pesan = 'Isi minimal satu rentang dengan labanya');
      return null;
    }
    for (final x in a) {
      if ((x['sampai'] as int) != 0 && (x['sampai'] as int) <= (x['dari'] as int)) {
        setState(() => _pesan = 'Harga "sampai" harus lebih besar dari "dari" (kosong = tanpa batas)');
        return null;
      }
    }
    return a;
  }

  Future<void> _simpanSetting() async {
    final a = _aturan();
    if (a == null) return;
    final awal = _setting.where((x) => x['id'] == _pilih).firstOrNull?['nama'] as String? ?? '';
    final nama = await _mintaNama(awal);
    if (nama == null || nama.trim().isEmpty) return;
    try {
      final d = await _api.put('/antar-toko/laba-massal', {'nama': nama.trim(), 'aturan': a}) as List;
      if (!mounted) return;
      setState(() {
        _setting = d.cast<Map<String, dynamic>>();
        _pilih = _setting.where((x) => x['nama'] == nama.trim()).firstOrNull?['id'] as String?;
        _pesan = null;
      });
      tampilkanInfo(context, 'Settingan "${nama.trim()}" disimpan');
    } on ApiException catch (e) {
      if (mounted) setState(() => _pesan = e.message);
    }
  }

  Future<String?> _mintaNama(String awal) async {
    final c = TextEditingController(text: awal);
    final hasil = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Simpan settingan'),
        content: SizedBox(
          width: 320,
          child: TextField(
            controller: c,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Nama settingan', hintText: 'mis. Settingan A'),
            onSubmitted: (v) => Navigator.pop(ctx, v),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Batal')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: const Text('Simpan')),
        ],
      ),
    );
    c.dispose();
    return hasil;
  }

  Future<void> _hapusSetting() async {
    final s = _setting.where((x) => x['id'] == _pilih).firstOrNull;
    if (s == null || !await konfirmasiHapus(context, pesan: 'Settingan "${s['nama']}"')) return;
    try {
      final d = await _api.delete('/antar-toko/laba-massal/${s['id']}') as List;
      if (mounted) {
        setState(() {
          _setting = d.cast<Map<String, dynamic>>();
          _pilih = null;
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _pesan = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    InputDecoration dek(String label, [String? hint]) =>
        InputDecoration(labelText: label, hintText: hint, isDense: true);
    return AlertDialog(
      title: const Text('Terapkan Laba Massal'),
      content: SizedBox(
        width: 600,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Untuk ${widget.jumlah} barang ${widget.semua ? '(semua di daftar)' : 'yang diceklis'}. '
              'Rentang dicocokkan dengan modal per unit; laba bisa Rp ("1.000") atau persen ("5%").',
              style: const TextStyle(fontSize: 13, color: AppColors.textSecondary),
            ),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(
                child: DropdownButtonFormField<String?>(
                  initialValue: _pilih,
                  key: ValueKey('${_setting.length}-$_pilih'),
                  decoration: dek('Pilih settingan'),
                  items: [
                    const DropdownMenuItem(value: null, child: Text('— isi manual —')),
                    for (final s in _setting) DropdownMenuItem(value: s['id'] as String, child: Text('${s['nama']}')),
                  ],
                  onChanged: _pakai,
                ),
              ),
              if (_pilih != null)
                IconButton(
                  tooltip: 'Hapus settingan',
                  onPressed: _hapusSetting,
                  icon: const Icon(Icons.delete_outline, color: Color(0xFFDC2626)),
                ),
            ]),
            const SizedBox(height: 12),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 300),
              child: SingleChildScrollView(
                child: Column(children: [
                  for (final r in _rentang)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Row(children: [
                        const Text('Dari harga  '),
                        Expanded(child: TextField(controller: r.dari, decoration: dek('Rp', '0'))),
                        const Text('  –  '),
                        Expanded(child: TextField(controller: r.sampai, decoration: dek('Rp', 'tanpa batas'))),
                        const Text('   Laba  '),
                        Expanded(child: TextField(controller: r.laba, decoration: dek('Rp / %', '1.000 / 5%'))),
                        IconButton(
                          tooltip: 'Hapus baris',
                          onPressed: _rentang.length == 1
                              ? null
                              : () => setState(() {
                                    _rentang.remove(r);
                                    r.dispose();
                                  }),
                          icon: const Icon(Icons.close, size: 18),
                        ),
                      ]),
                    ),
                ]),
              ),
            ),
            Row(children: [
              TextButton.icon(
                onPressed: () => setState(() => _rentang.add(_Rentang())),
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Tambah'),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: _simpanSetting,
                icon: const Icon(Icons.save_outlined, size: 18),
                label: const Text('Simpan Settingan'),
              ),
            ]),
            if (_pesan != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_pesan!, style: const TextStyle(color: Color(0xFFDC2626), fontSize: 13)),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Keluar')),
        FilledButton(
          onPressed: () {
            final a = _aturan();
            if (a != null) Navigator.pop(context, a);
          },
          child: const Text('Terapkan'),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------- Info kirim

class _DialogInfoKirim extends StatefulWidget {
  final String judul;
  final int totalJual;

  const _DialogInfoKirim({required this.judul, required this.totalJual});

  @override
  State<_DialogInfoKirim> createState() => _DialogInfoKirimState();
}

class _DialogInfoKirimState extends State<_DialogInfoKirim> {
  final _koli = TextEditingController();
  final _gudang = TextEditingController();
  final _kurir = TextEditingController();
  final _catatan = TextEditingController();

  @override
  void dispose() {
    for (final c in [_koli, _gudang, _kurir, _catatan]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.judul),
        content: SizedBox(
          width: 420,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Align(
              alignment: Alignment.centerLeft,
              child: Text('Total jual ke cabang ${rupiah(widget.totalJual)} (taksiran, dihitung ulang saat kirim)',
                  style: const TextStyle(fontSize: 13, color: AppColors.textSecondary)),
            ),
            TextField(
              controller: _koli,
              autofocus: true,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: const InputDecoration(labelText: 'Jumlah koli'),
            ),
            TextField(controller: _gudang, decoration: const InputDecoration(labelText: 'Staf gudang')),
            TextField(controller: _kurir, decoration: const InputDecoration(labelText: 'Kurir')),
            TextField(controller: _catatan, decoration: const InputDecoration(labelText: 'Catatan (opsional)')),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Batal')),
          FilledButton(
            onPressed: () => Navigator.pop(context, {
              if (_koli.text.trim().isNotEmpty) 'koli': int.tryParse(_koli.text.trim()) ?? 0,
              'staf_gudang': _gudang.text.trim(),
              'kurir': _kurir.text.trim(),
              'catatan': _catatan.text.trim(),
            }),
            child: const Text('Kirim Barang'),
          ),
        ],
      );
}
