import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../katalog/dialog_retur.dart';
import '../katalog/ui.dart';
import '../providers/auth_provider.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../util/cetak.dart';
import '../util/export_excel.dart';
import '../util/format.dart';
import '../widgets/app_table.dart';
import '../widgets/dialogs.dart';
import '../widgets/widgets.dart';

const _merah = Color(0xFFDC2626);

/// Nota Sales (PDF hal. 44-46): hutang ke sales per nota, pelunasan bertahap, dan riwayatnya.
class NotaSalesScreen extends ConsumerStatefulWidget {
  const NotaSalesScreen({super.key});

  @override
  ConsumerState<NotaSalesScreen> createState() => _NotaSalesScreenState();
}

class _NotaSalesScreenState extends ConsumerState<NotaSalesScreen> {
  bool _lunas = false;
  String _q = '';
  List<Map<String, dynamic>> _nota = const [];
  int _totalSisa = 0;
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
      final d = await _api.get('/nota-sales', query: {'status': _lunas ? 'lunas' : 'hutang', 'q': _q})
          as Map<String, dynamic>;
      if (mounted) {
        setState(() {
          _nota = (d['nota'] as List).cast<Map<String, dynamic>>();
          _totalSisa = (d['total_sisa'] as num).toInt();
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

  Future<void> _buka(Map<String, dynamic> n) async {
    await bukaDetailNotaSales(context, _api, n['id'] as String);
  }

  Future<void> _bayar(Map<String, dynamic> n) async {
    final ok = await showDialog<bool>(context: context, builder: (_) => _DialogBayar(api: _api, nota: n));
    if (ok == true) {
      if (mounted) tampilkanInfo(context, 'Pembayaran ke ${n['sales']} dicatat');
      _muat();
    }
  }

  Future<void> _retur() async {
    if (!await dialogReturSales(context, _api) || !mounted) return;
    tampilkanInfo(context, 'Retur barang sales dicatat');
    _muat();
  }

  Future<void> _export() async {
    try {
      final path = await exportExcel(
        nama: _lunas ? 'Nota Sales Lunas' : 'Nota Sales Hutang',
        header: ['Sales', 'No Nota', 'Tanggal Order', 'Tanggal Masuk', 'Jatuh Tempo', 'Total', 'Sisa', 'Tanggal Lunas'],
        rows: [
          for (final n in _nota)
            [
              n['sales'],
              n['no_nota'],
              tanggal(n['tanggal_order']),
              tanggal(n['tanggal_masuk']),
              tanggal(n['jatuh_tempo']),
              n['total'],
              n['sisa'],
              n['lunas_at'] == null ? '' : tanggal(n['lunas_at'])
            ],
        ],
        footer: _lunas ? null : ['Jumlah Bon Sales', _totalSisa],
      );
      if (mounted) tampilkanInfo(context, 'Tersimpan: $path');
    } catch (e) {
      if (mounted) tampilkanError(context, 'Gagal export: $e');
    }
  }

  bool _lewat(Map<String, dynamic> n) {
    final jt = DateTime.tryParse(n['jatuh_tempo'] as String? ?? '');
    if (jt == null) return false;
    final hari = DateTime.now();
    return jt.isBefore(DateTime(hari.year, hari.month, hari.day));
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PageHeader(
            title: 'Nota Sales',
            action: Row(
              children: [
                OutlinedButton.icon(
                  onPressed: _retur,
                  icon: const Icon(Icons.assignment_return_outlined, size: 18),
                  label: const Text('Retur Barang Sales'),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: const Color(0xFF15803D)),
                  onPressed: _nota.isEmpty ? null : _export,
                  icon: const Icon(Icons.file_download_outlined, size: 18),
                  label: const Text('Export Excel'),
                ),
              ],
            ),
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
                        const Text('Nota', style: TextStyle(fontSize: 13, color: AppColors.textSecondary)),
                        const SizedBox(width: 10),
                        SegmentedButton<bool>(
                          showSelectedIcon: false,
                          segments: const [
                            ButtonSegment(value: false, label: Text('Hutang')),
                            ButtonSegment(value: true, label: Text('Lunas')),
                          ],
                          selected: {_lunas},
                          onSelectionChanged: (s) {
                            setState(() => _lunas = s.first);
                            _muat();
                          },
                        ),
                        const SizedBox(width: 16),
                        KotakCari(
                          hint: 'Cari sales, no nota, barang, barcode...',
                          lebar: 360,
                          onCari: (q) {
                            _q = q;
                            _muat();
                          },
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: _error != null
                        ? MuatGagal(error: _error!, onUlang: _muat)
                        : _loading && _nota.isEmpty
                            ? const Memuat()
                            : _lunas
                                ? AppTable<Map<String, dynamic>>(
                                    kolom: const [
                                      Kolom('Sales', flex: 3),
                                      Kolom('No Nota', flex: 2),
                                      Kolom('Tanggal Lunas', flex: 2),
                                      Kolom('Jatuh Tempo', flex: 2),
                                      Kolom('Tanggal Barang Masuk', flex: 2),
                                      Kolom('Total', flex: 2, align: TextAlign.right),
                                      Kolom('Aksi', flex: 1, align: TextAlign.center),
                                    ],
                                    rows: _nota,
                                    kosong: 'Belum ada nota lunas',
                                    onTapRow: (n, _) => _buka(n),
                                    sel: (n, _) => [
                                      Sel('${n['sales']}', tebal: true),
                                      Sel('${n['no_nota']}'),
                                      Sel(tanggalPanjang(n['lunas_at'])),
                                      Sel(n['jatuh_tempo'] == null ? 'Cash' : tanggalPanjang(n['jatuh_tempo'])),
                                      Sel(tanggalPanjang(n['tanggal_masuk'])),
                                      Sel(rupiah((n['total'] as num).toInt()), tebal: true),
                                      TombolAksi(onBuka: () => _buka(n)),
                                    ],
                                  )
                                : AppTable<Map<String, dynamic>>(
                                    kolom: const [
                                      Kolom('Jatuh Tempo', flex: 2),
                                      Kolom('Sales', flex: 3),
                                      Kolom('No Nota', flex: 2),
                                      Kolom('Tanggal Barang Masuk', flex: 2),
                                      Kolom('Tanggal Order', flex: 2),
                                      Kolom('Total Bon', flex: 2, align: TextAlign.right),
                                      Kolom('Sisa Bon', flex: 2, align: TextAlign.right),
                                      Kolom('Aksi', flex: 2, align: TextAlign.center),
                                    ],
                                    rows: _nota,
                                    kosong: 'Tidak ada hutang ke sales',
                                    warnaBaris: (n) => _lewat(n) ? const Color(0xFFFEF2F2) : null,
                                    onTapRow: (n, _) => _bayar(n),
                                    sel: (n, _) => [
                                      Sel(tanggalPanjang(n['jatuh_tempo']),
                                          tebal: _lewat(n), warna: _lewat(n) ? _merah : null),
                                      Sel('${n['sales']}', tebal: true),
                                      Sel('${n['no_nota']}'),
                                      Sel(tanggalPanjang(n['tanggal_masuk'])),
                                      Sel(tanggalPanjang(n['tanggal_order'])),
                                      Sel(rupiah((n['total'] as num).toInt())),
                                      Sel(rupiah((n['sisa'] as num).toInt()), tebal: true, warna: _merah),
                                      Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          TombolAksi(onBuka: () => _buka(n)),
                                          const SizedBox(width: 4),
                                          FilledButton.tonal(
                                            onPressed: () => _bayar(n),
                                            style: FilledButton.styleFrom(visualDensity: VisualDensity.compact),
                                            child: const Text('Bayar'),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                  ),
                  if (!_lunas)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                      decoration: const BoxDecoration(
                        color: AppColors.accentLight,
                        border: Border(top: BorderSide(color: AppColors.border)),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          const Text('Jumlah Bon Sales: ', style: TextStyle(color: AppColors.textSecondary)),
                          Text(rupiah(_totalSisa),
                              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: _merah)),
                        ],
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

/// Detail nota sales (daftar barang + riwayat bayar). Dipakai juga dari Laporan KAS (tanpa tombol cetak barcode).
Future<void> bukaDetailNotaSales(BuildContext context, ApiService api, String id, {bool bolehCetak = true}) =>
    showDialog<void>(context: context, builder: (_) => _DialogDetail(api: api, id: id, bolehCetak: bolehCetak));

class _DialogDetail extends StatelessWidget {
  final ApiService api;
  final String id;
  final bool bolehCetak;

  const _DialogDetail({required this.api, required this.id, this.bolehCetak = true});

  @override
  Widget build(BuildContext context) {
    return Dialog(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 900, maxHeight: MediaQuery.of(context).size.height * 0.9),
        child: FutureBuilder(
          future: api.get('/nota-sales/$id'),
          builder: (context, snap) {
            if (snap.hasError) return Padding(padding: const EdgeInsets.all(24), child: Text('${snap.error}'));
            if (!snap.hasData) return const SizedBox(height: 200, child: Memuat());
            final d = snap.data as Map<String, dynamic>;
            final n = d['nota'] as Map<String, dynamic>;
            final items = (d['items'] as List).cast<Map<String, dynamic>>();
            final bayar = (d['pembayaran'] as List).cast<Map<String, dynamic>>();
            return Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Text('Nota ${n['no_nota']} — ${n['sales']}',
                          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                      const Spacer(),
                      IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close)),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Barang masuk ${tanggalPanjang(n['tanggal_masuk'])}  ·  Jatuh tempo ${n['jatuh_tempo'] == null ? 'Cash' : tanggalPanjang(n['jatuh_tempo'])}'
                    '  ·  Total ${rupiah((n['total'] as num).toInt())}  ·  Sisa ${rupiah((n['sisa'] as num).toInt())}',
                    style: const TextStyle(color: AppColors.textSecondary),
                  ),
                  const SizedBox(height: 14),
                  const Text('Daftar Barang', style: TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  Flexible(
                    child: AppTable<Map<String, dynamic>>(
                      shrinkWrap: true,
                      kolom: const [
                        Kolom('Nama', flex: 3),
                        Kolom('Mobil', flex: 3),
                        Kolom('Merk', flex: 2),
                        Kolom('Jumlah', flex: 1, align: TextAlign.center),
                        Kolom('Harga Satuan', flex: 2, align: TextAlign.right),
                        Kolom('Kode Barcode', flex: 2),
                        Kolom('Rak', flex: 1),
                      ],
                      rows: items,
                      sel: (it, _) => [
                        Sel('${it['nama']}', tebal: true),
                        Sel('${it['mobil']}'),
                        Sel('${it['merk']}'),
                        Sel('${it['jumlah']}'),
                        Sel(angka((it['harga_satuan'] as num).toInt())),
                        Sel('${it['barcode']}', warna: AppColors.accent),
                        Sel('${it['rak']}'.isEmpty ? '-' : '${it['rak']}'),
                      ],
                    ),
                  ),
                  if (bayar.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    const Text('Riwayat Pembayaran', style: TextStyle(fontWeight: FontWeight.w600)),
                    const SizedBox(height: 6),
                    for (final b in bayar)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Text(
                          '${waktu(b['waktu'])}  ·  ${rupiah((b['jumlah'] as num).toInt())}  ·  ${b['metode'] == 'cash' ? 'Cash' : 'Transfer'}  ·  ${b['user']}',
                        ),
                      ),
                  ],
                  const SizedBox(height: 16),
                  if (bolehCetak)
                    Align(
                      alignment: Alignment.centerRight,
                      child: OutlinedButton.icon(
                        onPressed: () => cetakLabel([
                          for (final it in items)
                            LabelBarcode(
                              nama: '${it['nama']}',
                              mobil: '${it['mobil_label'] ?? it['mobil']}',
                              merk: '${it['merk']}',
                              barcode: '${it['barcode']}',
                              rak: '${it['rak']}',
                              jumlah: (it['jumlah'] as num).toInt(),
                            ),
                        ]).catchError((Object e) {
                          if (context.mounted) tampilkanError(context, 'Gagal cetak: $e');
                        }),
                        icon: const Icon(Icons.print_outlined),
                        label: const Text('Cetak ulang barcode'),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Bayar Nota Sales (PDF hal. 44): jumlah bayar boleh sebagian; mengurangi kas toko.
class _DialogBayar extends StatefulWidget {
  final ApiService api;
  final Map<String, dynamic> nota;

  const _DialogBayar({required this.api, required this.nota});

  @override
  State<_DialogBayar> createState() => _DialogBayarState();
}

class _DialogBayarState extends State<_DialogBayar> {
  late final _jumlah = TextEditingController(text: angka((widget.nota['sisa'] as num).toInt()));
  String _metode = 'cash';
  bool _loading = false;

  @override
  void dispose() {
    _jumlah.dispose();
    super.dispose();
  }

  Future<void> _bayar() async {
    final jumlah = parseRupiah(_jumlah.text);
    final sisa = (widget.nota['sisa'] as num).toInt();
    if (jumlah < 1 || jumlah > sisa) {
      tampilkanError(context, 'Jumlah bayar harus antara 1 dan ${rupiah(sisa)}');
      return;
    }
    if (!await konfirmasi(context,
        judul: 'Apakah Sudah Benar?',
        ya: 'Ya, Bayar',
        pesan: '${rupiah(jumlah)} ke ${widget.nota['sales']} (${_metode == 'cash' ? 'Cash' : 'Transfer'})')) {
      return;
    }
    setState(() => _loading = true);
    try {
      await widget.api.post('/nota-sales/${widget.nota['id']}/bayar', {'jumlah': jumlah, 'metode': _metode});
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        tampilkanError(context, e);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final n = widget.nota;
    return FormDialog(
      judul: 'Bayar Nota Sales ${n['sales']} | No nota ${n['no_nota']}',
      labelAksi: 'Bayar',
      loading: _loading,
      onAksi: _bayar,
      lebar: 520,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Jatuh tempo ${tanggalPanjang(n['jatuh_tempo'])}  ·  Barang masuk ${tanggalPanjang(n['tanggal_masuk'])}',
              style: const TextStyle(color: AppColors.textSecondary)),
          const SizedBox(height: 14),
          FieldBaris(label: 'Total Hutang', child: Text(rupiah((n['total'] as num).toInt()))),
          FieldBaris(
            label: 'Sisa Bon',
            child: Text(rupiah((n['sisa'] as num).toInt()),
                style: const TextStyle(fontWeight: FontWeight.w700, color: _merah)),
          ),
          FieldBaris(
            label: 'Jumlah Bayar',
            child: TextField(
              controller: _jumlah,
              autofocus: true,
              inputFormatters: [RibuanFormatter()],
              textAlign: TextAlign.right,
              decoration: const InputDecoration(prefixText: 'Rp '),
              onSubmitted: (_) => _bayar(),
            ),
          ),
          FieldBaris(
            label: 'Metode',
            child: SegmentedButton<String>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: 'cash', label: Text('Cash')),
                ButtonSegment(value: 'transfer', label: Text('Transfer'))
              ],
              selected: {_metode},
              onSelectionChanged: (s) => setState(() => _metode = s.first),
            ),
          ),
        ],
      ),
    );
  }
}
