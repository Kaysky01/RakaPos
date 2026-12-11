import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/auth_provider.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../util/format.dart';
import '../widgets/app_table.dart';
import '../widgets/dialogs.dart';

/// Strip "Notifikasi Bayar Sales / Hutang Customer" di layar kasir (PDF hal. 4-5): nota sales yang jatuh tempo
/// ≤ 3 hari lagi (termasuk yang lewat) dan bon customer yang sudah jatuh tempo. Klik → daftar; nota sales bisa
/// langsung dibayar kasir. Tidak tampil kalau tidak ada apa-apa.
class StripNotifKasir extends ConsumerStatefulWidget {
  /// Dipanggil setelah nota sales dibayar cash (buka laci).
  final VoidCallback onBayarCash;

  const StripNotifKasir({super.key, required this.onBayarCash});

  @override
  ConsumerState<StripNotifKasir> createState() => _StripNotifKasirState();
}

class _StripNotifKasirState extends ConsumerState<StripNotifKasir> {
  Map<String, dynamic>? _d;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _muat();
    _timer = Timer.periodic(const Duration(seconds: 60), (_) => _muat());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _muat() async {
    try {
      final d = await ref.read(apiServiceProvider).get('/kasir/notifikasi') as Map<String, dynamic>;
      if (mounted) setState(() => _d = d);
    } catch (_) {
      // Server lama / terputus: strip disembunyikan sampai berhasil lagi.
    }
  }

  Future<void> _buka() async {
    await showDialog<void>(
      context: context,
      builder: (_) => _DialogNotif(awal: _d!, onBayarCash: widget.onBayarCash),
    );
    _muat();
  }

  @override
  Widget build(BuildContext context) {
    final d = _d;
    if (d == null) return const SizedBox.shrink();
    final sales = (d['sales'] as List).length, customer = (d['customer'] as List).length;
    if (sales == 0 && customer == 0) return const SizedBox.shrink();
    final lewat = (d['sales'] as List).where((x) => (x['sisa_hari'] as num) < 0).length;
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Material(
        color: const Color(0xFF2563EB),
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: _buka,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            child: Row(children: [
              const Icon(Icons.notifications_active_outlined, color: Colors.white, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  [
                    if (sales > 0)
                      'Bayar sales: $sales nota ${rupiah((d['total_sales'] as num).toInt())}'
                          '${lewat > 0 ? ' ($lewat lewat jatuh tempo)' : ''}',
                    if (customer > 0)
                      'Hutang customer jatuh tempo: $customer customer ${rupiah((d['total_customer'] as num).toInt())}',
                  ].join('   ·   '),
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 14.5),
                ),
              ),
              const Text('Lihat', style: TextStyle(color: Colors.white, decoration: TextDecoration.underline)),
            ]),
          ),
        ),
      ),
    );
  }
}

class _DialogNotif extends ConsumerStatefulWidget {
  final Map<String, dynamic> awal;
  final VoidCallback onBayarCash;

  const _DialogNotif({required this.awal, required this.onBayarCash});

  @override
  ConsumerState<_DialogNotif> createState() => _DialogNotifState();
}

class _DialogNotifState extends ConsumerState<_DialogNotif> {
  late Map<String, dynamic> _d = widget.awal;

  ApiService get _api => ref.read(apiServiceProvider);

  Future<void> _muat() async {
    try {
      final d = await _api.get('/kasir/notifikasi') as Map<String, dynamic>;
      if (mounted) setState(() => _d = d);
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    }
  }

  Future<void> _bayar(Map<String, dynamic> n) async {
    final hasil = await showDialog<({int jumlah, String metode})>(
      context: context,
      builder: (_) => _DialogBayarSales(nota: n),
    );
    if (hasil == null || !mounted) return;
    try {
      await _api.post('/nota-sales/${n['id']}/bayar', {'jumlah': hasil.jumlah, 'metode': hasil.metode});
      if (hasil.metode == 'cash') widget.onBayarCash();
      if (mounted) tampilkanInfo(context, 'Nota ${n['no_nota']} ${n['sales']} dibayar ${rupiah(hasil.jumlah)}');
      _muat();
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    }
  }

  static String _tempo(Map<String, dynamic> x) {
    final h = (x['sisa_hari'] as num).toInt();
    return '${tanggal(x['jatuh_tempo'])}  ·  ${h < 0 ? 'lewat ${-h} hari' : h == 0 ? 'hari ini' : '$h hari lagi'}';
  }

  @override
  Widget build(BuildContext context) {
    final sales = (_d['sales'] as List).cast<Map<String, dynamic>>();
    final customer = (_d['customer'] as List).cast<Map<String, dynamic>>();
    return AlertDialog(
      title: const Text('Notifikasi Bayar Sales / Hutang Customer'),
      content: SizedBox(
        width: 920,
        height: 520,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Nota sales jatuh tempo ≤ ${_d['hari']} hari  ·  total ${rupiah((_d['total_sales'] as num).toInt())}',
              style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Expanded(
            flex: 3,
            child: AppTable<Map<String, dynamic>>(
              kolom: const [
                Kolom('Sales', flex: 3),
                Kolom('No nota', flex: 2),
                Kolom('Barang masuk', flex: 2),
                Kolom('Jatuh tempo', flex: 4),
                Kolom('Sisa bon', flex: 2, align: TextAlign.right),
                Kolom('', flex: 2, align: TextAlign.center),
              ],
              rows: sales,
              kosong: 'Tidak ada nota sales yang jatuh tempo',
              sel: (x, _) => [
                Sel('${x['sales']}', tebal: true),
                Sel('${x['no_nota']}'),
                Sel(tanggal(x['tanggal_masuk'])),
                Sel(_tempo(x), warna: (x['sisa_hari'] as num) < 0 ? AppColors.error : null),
                Sel(rupiah((x['sisa'] as num).toInt()), tebal: true),
                Center(
                  child: FilledButton(
                    style: FilledButton.styleFrom(visualDensity: VisualDensity.compact),
                    onPressed: () => _bayar(x),
                    child: const Text('Bayar'),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Text('Bon customer lewat jatuh tempo  ·  total ${rupiah((_d['total_customer'] as num).toInt())}',
              style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Expanded(
            flex: 2,
            child: AppTable<Map<String, dynamic>>(
              kolom: const [
                Kolom('Customer', flex: 3),
                Kolom('Telp', flex: 2),
                Kolom('Jumlah nota', flex: 2, align: TextAlign.center),
                Kolom('Jatuh tempo terlama', flex: 2),
                Kolom('Sisa hutang', flex: 2, align: TextAlign.right),
              ],
              rows: customer,
              kosong: 'Tidak ada bon customer yang lewat jatuh tempo',
              sel: (x, _) => [
                Sel('${x['customer']}', tebal: true),
                Sel('${x['telp']}'.isEmpty ? '-' : '${x['telp']}'),
                Sel('${x['jumlah_nota']}'),
                Sel(tanggal(x['jatuh_tempo'])),
                Sel(rupiah((x['sisa'] as num).toInt()), tebal: true),
              ],
            ),
          ),
          const SizedBox(height: 6),
          const Text(
              'Bon customer dibayar dari layar Penjualan (Bayar Bon); struk cicilan tercetak di kasir ini, '
              'pelunasan dicetak di penjualan (di kasir hanya pemberitahuan).',
              style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary)),
        ]),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Tutup'))],
    );
  }
}

class _DialogBayarSales extends StatefulWidget {
  final Map<String, dynamic> nota;

  const _DialogBayarSales({required this.nota});

  @override
  State<_DialogBayarSales> createState() => _DialogBayarSalesState();
}

class _DialogBayarSalesState extends State<_DialogBayarSales> {
  late final _jumlah = TextEditingController(text: angka((widget.nota['sisa'] as num).toInt()));
  String _metode = 'cash';
  String? _pesan;

  @override
  void dispose() {
    _jumlah.dispose();
    super.dispose();
  }

  Future<void> _ok() async {
    final sisa = (widget.nota['sisa'] as num).toInt();
    final j = parseRupiah(_jumlah.text);
    if (j < 1 || j > sisa) return setState(() => _pesan = 'Jumlah 1 – ${rupiah(sisa)}');
    if (!await konfirmasi(context,
        judul: 'Apakah sudah benar?',
        pesan: 'Bayar ${rupiah(j)} (${_metode == 'cash' ? 'cash' : 'transfer'}) ke ${widget.nota['sales']}',
        ya: 'Ya, Bayar')) {
      return;
    }
    if (mounted) Navigator.pop(context, (jumlah: j, metode: _metode));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text('Bayar nota ${widget.nota['no_nota']} · ${widget.nota['sales']}'),
        content: SizedBox(
          width: 380,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Sisa bon ${rupiah((widget.nota['sisa'] as num).toInt())}'),
            const SizedBox(height: 10),
            TextField(
              controller: _jumlah,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'Jumlah bayar', prefixText: 'Rp '),
              onSubmitted: (_) => _ok(),
            ),
            const SizedBox(height: 12),
            SegmentedButton<String>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: 'cash', label: Text('Cash')),
                ButtonSegment(value: 'transfer', label: Text('Transfer')),
              ],
              selected: {_metode},
              onSelectionChanged: (s) => setState(() => _metode = s.first),
            ),
            if (_pesan != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_pesan!, style: const TextStyle(color: AppColors.error)),
              ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Batal')),
          FilledButton(onPressed: _ok, child: const Text('Bayar')),
        ],
      );
}
