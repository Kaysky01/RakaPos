import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/auth_provider.dart';
import '../theme/app_theme.dart';
import '../util/perangkat.dart';
import '../util/format.dart';
import '../widgets/app_table.dart';
import '../widgets/dialogs.dart';

const _catatanHapus = 'Stok tidak kembali. Gunakan Retur untuk mengembalikan barang.';
const _angkaStyle = TextStyle(fontSize: 13, fontFeatures: [FontFeature.tabularFigures()]);

class ItemTransaksi {
  final String id;
  final String nama;
  final String mobil;
  final String merk;
  final int qty;
  final int hargaSatuan;
  final int total;

  const ItemTransaksi({
    required this.id,
    required this.nama,
    required this.mobil,
    required this.merk,
    required this.qty,
    required this.hargaSatuan,
    required this.total,
  });

  factory ItemTransaksi.fromJson(Map<String, dynamic> j) => ItemTransaksi(
        id: j['id'] as String,
        nama: j['nama'] as String? ?? '',
        mobil: j['mobil'] as String? ?? '',
        merk: j['merk'] as String? ?? '',
        qty: (j['qty'] as num?)?.toInt() ?? 0,
        hargaSatuan: (j['harga_satuan'] as num?)?.toInt() ?? 0,
        total: (j['total'] as num?)?.toInt() ?? 0,
      );
}

class Nota {
  final String id;
  final String noNota;
  final String waktu;
  final String customer;
  final String metode;
  final String kasir;
  final String penjualan;
  final int jasa;
  final int total;
  final List<ItemTransaksi> items;

  const Nota({
    required this.id,
    required this.noNota,
    required this.waktu,
    required this.customer,
    required this.metode,
    required this.kasir,
    this.penjualan = '',
    required this.jasa,
    required this.total,
    required this.items,
  });

  factory Nota.fromJson(Map<String, dynamic> j) => Nota(
        id: j['id'] as String,
        noNota: j['no_nota'] as String? ?? '',
        waktu: j['waktu'] as String? ?? '',
        customer: j['customer'] as String? ?? 'Reguler',
        metode: j['metode'] as String? ?? '',
        kasir: j['kasir'] as String? ?? '',
        penjualan: j['penjualan'] as String? ?? '',
        jasa: (j['jasa'] as num?)?.toInt() ?? 0,
        total: (j['total'] as num?)?.toInt() ?? 0,
        items: [for (final i in (j['items'] as List? ?? const [])) ItemTransaksi.fromJson(i as Map<String, dynamic>)],
      );
}

enum _Tampilan { nota, barang }

enum _Aksi { hapusNota, hapusItem }

class TransaksiScreen extends ConsumerStatefulWidget {
  const TransaksiScreen({super.key});

  @override
  ConsumerState<TransaksiScreen> createState() => _TransaksiScreenState();
}

class _TransaksiScreenState extends ConsumerState<TransaksiScreen> {
  final _cari = TextEditingController();
  Timer? _debounce;

  late DateTimeRange _rentang;
  _Tampilan _tampilan = _Tampilan.nota;
  bool _terbaru = true;

  bool _loading = false;
  String? _error;
  List<Nota> _nota = [];
  int _jumlahNota = 0;
  int _jumlahBarang = 0;
  int _totalTransaksi = 0;
  int _totalKeuntungan = 0;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    final hariIni = DateTime(now.year, now.month, now.day);
    _rentang = DateTimeRange(start: hariIni, end: hariIni);
    _muat();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _cari.dispose();
    super.dispose();
  }

  Future<void> _muat() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await ref.read(apiServiceProvider).get('/transaksi', query: {
        'dari': isoTanggal(_rentang.start),
        'sampai': isoTanggal(_rentang.end),
        'q': _cari.text.trim(),
        'urut': _terbaru ? 'terbaru' : 'terlama',
      }) as Map<String, dynamic>;
      if (!mounted) return;
      final r = data['ringkasan'] as Map<String, dynamic>? ?? const {};
      setState(() {
        _nota = [for (final n in (data['nota'] as List? ?? const [])) Nota.fromJson(n as Map<String, dynamic>)];
        _jumlahNota = (r['jumlah_nota'] as num?)?.toInt() ?? _nota.length;
        _jumlahBarang = (r['jumlah_barang'] as num?)?.toInt() ?? 0;
        _totalTransaksi = (r['total_transaksi'] as num?)?.toInt() ?? 0;
        _totalKeuntungan = (r['total_keuntungan'] as num?)?.toInt() ?? 0;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _pilihTanggal() async {
    final r = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 1)),
      initialDateRange: _rentang,
      helpText: 'Pilih tanggal transaksi',
    );
    if (r == null) return;
    setState(() => _rentang = r);
    _muat();
  }

  Future<void> _hapusNota(Nota n) async {
    final ok = await konfirmasiHapus(
      context,
      judul: 'Apakah yakin nota ${n.noNota} ingin dihapus?',
      pesan: 'Total ${rupiah(n.total)} akan mengurangi omset.\n$_catatanHapus',
    );
    if (!ok) return;
    await _jalankanHapus('/transaksi/${n.id}');
  }

  Future<void> _hapusItem(ItemTransaksi i) async {
    final ok = await konfirmasiHapus(
      context,
      judul: 'Apakah yakin ingin dihapus?',
      pesan: '${i.nama} ${i.merk} × ${i.qty} (${rupiah(i.total)})\n$_catatanHapus',
    );
    if (!ok) return;
    await _jalankanHapus('/transaksi/item/${i.id}');
  }

  Future<void> _jalankanHapus(String path) async {
    try {
      await ref.read(apiServiceProvider).delete(path);
      if (!mounted) return;
      tampilkanInfo(context, 'Transaksi dihapus');
      _muat();
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    }
  }

  Future<void> _menuNota(Nota n, ItemTransaksi? item, Offset posisi) async {
    final aksi = await menuAksi<_Aksi>(context, posisi, [
      if (item != null) (_Aksi.hapusItem, 'Hapus Barang ini'),
      (_Aksi.hapusNota, 'Hapus Nota'),
    ]);
    switch (aksi) {
      case _Aksi.hapusNota:
        await _hapusNota(n);
      case _Aksi.hapusItem:
        await _hapusItem(item!);
      case null:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _barFilter(),
          const SizedBox(height: 16),
          Expanded(child: _tampilan == _Tampilan.nota && _error == null ? _isi() : Panel(child: _isi())),
          const SizedBox(height: 12),
          _footer(),
        ],
      ),
    );
  }

  Widget _barFilter() {
    final label = _rentang.start == _rentang.end
        ? tanggal(_rentang.start)
        : '${tanggal(_rentang.start)}  –  ${tanggal(_rentang.end)}';
    return Row(
      children: [
        const Text('Pilih Tanggal', style: TextStyle(fontSize: 13, color: AppColors.textSecondary)),
        const SizedBox(width: 8),
        SizedBox(
          height: 40,
          child: OutlinedButton.icon(
            onPressed: _pilihTanggal,
            icon: const Icon(Icons.calendar_today_outlined, size: 16),
            label: Text(label),
          ),
        ),
        const SizedBox(width: 20),
        const Text('Tampilkan', style: TextStyle(fontSize: 13, color: AppColors.textSecondary)),
        const SizedBox(width: 8),
        SegmentedButton<_Tampilan>(
          showSelectedIcon: false,
          style: const ButtonStyle(visualDensity: VisualDensity.compact),
          segments: const [
            ButtonSegment(value: _Tampilan.nota, label: Text('Nota')),
            ButtonSegment(value: _Tampilan.barang, label: Text('Barang')),
          ],
          selected: {_tampilan},
          onSelectionChanged: (s) => setState(() => _tampilan = s.first),
        ),
        const SizedBox(width: 20),
        const Text('Urutkan', style: TextStyle(fontSize: 13, color: AppColors.textSecondary)),
        const SizedBox(width: 8),
        Container(
          height: 40,
          padding: const EdgeInsets.only(left: 12, right: 6),
          decoration: BoxDecoration(
            color: AppColors.surface,
            border: Border.all(color: AppColors.border),
            borderRadius: BorderRadius.circular(8),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<bool>(
              value: _terbaru,
              style: const TextStyle(fontSize: 13.5, color: AppColors.textPrimary),
              items: const [
                DropdownMenuItem(value: true, child: Text('Terbaru')),
                DropdownMenuItem(value: false, child: Text('Terlama')),
              ],
              onChanged: (v) {
                if (v == null) return;
                setState(() => _terbaru = v);
                _muat();
              },
            ),
          ),
        ),
        const Spacer(),
        SizedBox(
          width: 320,
          height: 40,
          child: TextField(
            controller: _cari,
            onChanged: (_) {
              _debounce?.cancel();
              _debounce = Timer(const Duration(milliseconds: 350), _muat);
            },
            style: const TextStyle(fontSize: 13.5),
            decoration: const InputDecoration(
              hintText: 'Cari nota, customer, barang, mobil, merk',
              prefixIcon: Icon(Icons.search, size: 20),
              isDense: true,
              contentPadding: EdgeInsets.symmetric(vertical: 10),
            ),
          ),
        ),
      ],
    );
  }

  Widget _isi() {
    if (_loading && _nota.isEmpty) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_error!, style: const TextStyle(color: Color(0xFFDC2626))),
            const SizedBox(height: 8),
            TextButton(onPressed: _muat, child: const Text('Coba lagi')),
          ],
        ),
      );
    }
    return _tampilan == _Tampilan.nota ? _tabelNota() : _tabelBarang();
  }

  Widget _tabelBarang() {
    final rows = [
      for (final n in _nota)
        for (final i in n.items) (n, i)
    ];
    return AppTable<(Nota, ItemTransaksi)>(
      kolom: const [
        Kolom('Barang', flex: 3),
        Kolom('Mobil', flex: 3),
        Kolom('Merk', flex: 2),
        Kolom('Jumlah', align: TextAlign.right),
        Kolom('Harga satuan', flex: 2, align: TextAlign.right),
        Kolom('Total Harga', flex: 2, align: TextAlign.right),
        Kolom('Customer', flex: 2),
        Kolom('Waktu Transaksi', flex: 2),
      ],
      rows: rows,
      kosong: 'Tidak ada transaksi pada tanggal ini',
      sel: (r, _) {
        final (n, i) = r;
        return [
          Sel(i.nama, tebal: true),
          Sel(i.mobil),
          Sel(i.merk),
          Sel(angka(i.qty)),
          Sel(angka(i.hargaSatuan)),
          Sel(angka(i.total)),
          Sel(n.customer),
          Sel(waktu(n.waktu)),
        ];
      },
      onTapRow: (r, pos) async {
        final aksi = await menuAksi<_Aksi>(context, pos, const [(_Aksi.hapusItem, 'Hapus')]);
        if (aksi == _Aksi.hapusItem) await _hapusItem(r.$2);
      },
    );
  }

  Widget _tabelNota() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: _nota.isEmpty
              ? const Center(
                  child: Text('Tidak ada transaksi pada tanggal ini', style: TextStyle(color: AppColors.textMuted)),
                )
              : ListView.separated(
                  padding: const EdgeInsets.only(bottom: 4),
                  itemCount: _nota.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 12),
                  itemBuilder: (_, i) => _KartuNota(
                    nota: _nota[i],
                    onTap: (item, pos) => _menuNota(_nota[i], item, pos),
                  ),
                ),
        ),
      ],
    );
  }

  Widget _footer() {
    Widget stat(String label, String nilai, {Color? warna}) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(label, style: const TextStyle(fontSize: 12.5, color: AppColors.textMuted)),
            const SizedBox(width: 8),
            Text(
              nilai,
              style: _angkaStyle.copyWith(
                  fontSize: 15, fontWeight: FontWeight.w700, color: warna ?? AppColors.textPrimary),
            ),
          ],
        );
    return Panel(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          stat('Jumlah nota', angka(_jumlahNota)),
          const SizedBox(width: 32),
          stat('Jumlah barang', angka(_jumlahBarang)),
          // Pengaturan Umum "Matikan total nilai transaksi".
          if (ref.watch(tokoProvider).valueOrNull?.tampilNilaiTransaksi ?? true) ...[
            const SizedBox(width: 32),
            stat('Total Transaksi', rupiah(_totalTransaksi), warna: AppColors.accent),
            const SizedBox(width: 32),
            stat('Total Keuntungan', rupiah(_totalKeuntungan), warna: const Color(0xFF16A34A)),
          ],
          const Spacer(),
          if (_loading) const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
        ],
      ),
    );
  }
}

const _flexBarang = 4, _flexMobil = 4, _flexMerk = 2, _flexJumlah = 1, _flexHarga = 2, _flexTotalHarga = 2;
const _padSel = EdgeInsets.symmetric(horizontal: 14, vertical: 10);

/// Satu pesanan = satu blok: kepala nota (no, waktu, customer, metode, total) lalu daftar barangnya.
class _KartuNota extends StatelessWidget {
  final Nota nota;
  final void Function(ItemTransaksi? item, Offset posisi) onTap;

  const _KartuNota({required this.nota, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final n = nota;
    final jumlahBarang = n.items.fold(0, (s, i) => s + i.qty);
    const kecil = TextStyle(fontSize: 12, color: AppColors.textSecondary);
    final w = _warnaMetode(n.metode);
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.border),
        boxShadow: const [BoxShadow(color: Color(0x0F000000), blurRadius: 6, offset: Offset(0, 2))],
      ),
      child: Container(
        decoration: BoxDecoration(border: Border(left: BorderSide(color: w.garis, width: 4))),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Kepala nota
            Container(
              padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
              color: w.latar,
              child: Row(
                children: [
                  Icon(Icons.receipt_long_outlined, size: 18, color: w.teks),
                  const SizedBox(width: 8),
                  Text(n.noNota, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: w.teks)),
                  const SizedBox(width: 12),
                  Text(waktu(n.waktu), style: kecil),
                  if (n.penjualan.isNotEmpty) Text('  ·  Penjualan ${n.penjualan}', style: kecil),
                  if (n.kasir.isNotEmpty) Text('  ·  Kasir ${n.kasir}', style: kecil),
                  const SizedBox(width: 16),
                  const Icon(Icons.person_outline, size: 15, color: AppColors.textMuted),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(n.customer,
                        overflow: TextOverflow.ellipsis,
                        style:
                            const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textPrimary)),
                  ),
                  const Spacer(),
                  Text('$jumlahBarang barang', style: kecil),
                  const SizedBox(width: 12),
                  _BadgeMetode(n.metode),
                  const SizedBox(width: 12),
                  Text(rupiah(n.total),
                      style: _angkaStyle.copyWith(fontSize: 15, fontWeight: FontWeight.w700, color: w.teks)),
                  const SizedBox(width: 4),
                  Builder(
                    builder: (c) => IconButton(
                      tooltip: 'Aksi nota',
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.more_vert, size: 18),
                      onPressed: () {
                        final box = c.findRenderObject() as RenderBox;
                        onTap(null, box.localToGlobal(box.size.bottomLeft(Offset.zero)));
                      },
                    ),
                  ),
                ],
              ),
            ),
            const _KepalaItem(),
            for (final i in n.items) _BarisItem(item: i, onTap: (pos) => onTap(i, pos)),
            if (n.jasa > 0) _BarisJasa(jasa: n.jasa),
          ],
        ),
      ),
    );
  }
}

/// Warna blok nota mengikuti metode bayar: cash hijau, bon kuning, transfer biru.
({Color garis, Color latar, Color teks, Color badge}) _warnaMetode(String metode) => switch (metode.toLowerCase()) {
      'bon' => (
          garis: AppColors.warning,
          latar: const Color(0xFFFFFBEB),
          teks: const Color(0xFFB45309),
          badge: AppColors.warningLight
        ),
      'transfer' => (
          garis: AppColors.accent,
          latar: AppColors.accentLight,
          teks: const Color(0xFF1D4ED8),
          badge: const Color(0xFFDBEAFE)
        ),
      _ => (
          garis: AppColors.success,
          latar: AppColors.successLight,
          teks: const Color(0xFF15803D),
          badge: const Color(0xFFDCFCE7)
        ),
    };

class _KepalaItem extends StatelessWidget {
  const _KepalaItem();

  @override
  Widget build(BuildContext context) {
    const s = TextStyle(fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 0.5, color: AppColors.textMuted);
    Widget h(String t, int flex, [TextAlign a = TextAlign.left]) => Expanded(
          flex: flex,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 6),
            child: Text(t.toUpperCase(), style: s, textAlign: a),
          ),
        );
    return Container(
      decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.border))),
      child: Row(
        children: [
          h('Barang', _flexBarang),
          h('Mobil', _flexMobil),
          h('Merk', _flexMerk),
          h('Qty', _flexJumlah, TextAlign.right),
          h('Harga Satuan', _flexHarga, TextAlign.right),
          h('Subtotal', _flexTotalHarga, TextAlign.right),
        ],
      ),
    );
  }
}

const _garisTipis = Border(top: BorderSide(color: Color(0xFFEEF1F5)));

class _BarisItem extends StatefulWidget {
  final ItemTransaksi item;
  final ValueChanged<Offset> onTap;

  const _BarisItem({required this.item, required this.onTap});

  @override
  State<_BarisItem> createState() => _BarisItemState();
}

class _BarisItemState extends State<_BarisItem> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final i = widget.item;
    Widget sel(int flex, String t, {bool kanan = false, bool tebal = false}) => Expanded(
          flex: flex,
          child: Padding(
            padding: _padSel,
            child: Text(
              t.isEmpty ? '-' : t,
              textAlign: kanan ? TextAlign.right : TextAlign.left,
              overflow: TextOverflow.ellipsis,
              maxLines: 1,
              style: _angkaStyle.copyWith(fontWeight: tebal ? FontWeight.w600 : FontWeight.w400),
            ),
          ),
        );
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: (d) => widget.onTap(d.globalPosition),
        child: Container(
          decoration: BoxDecoration(color: _hover ? AppColors.accentSurface : null, border: _garisTipis),
          child: Row(
            children: [
              sel(_flexBarang, i.nama, tebal: true),
              sel(_flexMobil, i.mobil),
              sel(_flexMerk, i.merk),
              sel(_flexJumlah, angka(i.qty), kanan: true),
              sel(_flexHarga, angka(i.hargaSatuan), kanan: true),
              sel(_flexTotalHarga, angka(i.total), kanan: true),
            ],
          ),
        ),
      ),
    );
  }
}

class _BarisJasa extends StatelessWidget {
  final int jasa;

  const _BarisJasa({required this.jasa});

  @override
  Widget build(BuildContext context) {
    const muted = TextStyle(fontSize: 13, color: AppColors.textSecondary);
    return Container(
      decoration: const BoxDecoration(border: _garisTipis),
      child: Row(
        children: [
          const Expanded(
            flex: _flexBarang + _flexMobil + _flexMerk + _flexJumlah + _flexHarga,
            child: Padding(
              padding: _padSel,
              child: Row(
                children: [
                  Icon(Icons.build_outlined, size: 14, color: AppColors.textMuted),
                  SizedBox(width: 6),
                  Text('Jasa', style: muted),
                ],
              ),
            ),
          ),
          Expanded(
            flex: _flexTotalHarga,
            child: Padding(
              padding: _padSel,
              child: Text(angka(jasa),
                  textAlign: TextAlign.right, style: _angkaStyle.copyWith(color: AppColors.textSecondary)),
            ),
          ),
        ],
      ),
    );
  }
}

class _BadgeMetode extends StatelessWidget {
  final String metode;

  const _BadgeMetode(this.metode);

  @override
  Widget build(BuildContext context) {
    final w = _warnaMetode(metode);
    final (fg, bg) = (w.teks, w.badge);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(4)),
      child: Text(metode.toUpperCase(),
          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: fg, letterSpacing: 0.4)),
    );
  }
}
