import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/auth_provider.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../util/format.dart';
import '../widgets/app_table.dart';
import '../widgets/dialogs.dart';
import '../widgets/page_header.dart';

DateTime _hari(DateTime d) => DateTime(d.year, d.month, d.day);

/// Hapus Data Penjualan (Pengaturan Umum, PDF hal. 61): membersihkan data uji coba. Semua nota dalam rentang
/// tanggal beserta pembayaran bon & retur dihapus permanen, stok barang dikembalikan seperti sebelum dijual.
class HapusPenjualanScreen extends ConsumerStatefulWidget {
  const HapusPenjualanScreen({super.key});

  @override
  ConsumerState<HapusPenjualanScreen> createState() => _HapusPenjualanScreenState();
}

class _HapusPenjualanScreenState extends ConsumerState<HapusPenjualanScreen> {
  DateTimeRange? _rentang;
  Map<String, dynamic>? _preview;
  final _password = TextEditingController();
  bool _loading = false;
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Map<String, String> get _query => {'dari': isoTanggal(_rentang!.start), 'sampai': isoTanggal(_rentang!.end)};

  Future<void> _pilihTanggal() async {
    final r = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
      initialDateRange: _rentang,
      helpText: 'Rentang tanggal penjualan yang dihapus',
    );
    if (r == null) return;
    setState(() {
      _rentang = DateTimeRange(start: _hari(r.start), end: _hari(r.end));
      _preview = null;
      _error = null;
    });
    try {
      final d = await ref.read(apiServiceProvider).get('/penjualan-bersihkan', query: _query) as Map<String, dynamic>;
      if (mounted) setState(() => _preview = d);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _hapus() async {
    final p = _preview!;
    if (_password.text.isEmpty) {
      setState(() => _error = 'Isi password akun Anda');
      return;
    }
    final ok = await konfirmasiHapus(
      context,
      judul: 'Hapus ${angka((p['jumlah_nota'] as num).toInt())} nota penjualan?',
      pesan: 'Data tidak bisa dipulihkan. Stok barang dikembalikan; saldo kas, laporan, hutang customer, '
          'dan point periode ini ikut hilang.',
    );
    if (!ok || !mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await ref.read(apiServiceProvider).post('/penjualan-bersihkan', {..._query, 'password': _password.text})
          as Map<String, dynamic>;
      if (!mounted) return;
      tampilkanInfo(context,
          '${angka((r['jumlah_nota'] as num).toInt())} nota dihapus, ${angka((r['stok_kembali'] as num).toInt())} unit stok dikembalikan');
      setState(() {
        _password.clear();
        _preview = null;
        _rentang = null;
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = _rentang;
    final p = _preview;
    int n(String k) => (p?[k] as num?)?.toInt() ?? 0;
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const PageHeader(title: 'Hapus Data Penjualan'),
              const SizedBox(height: 6),
              const Text(
                'Untuk membersihkan data uji coba sebelum toko mulai memakai aplikasi. Semua nota pada rentang tanggal '
                'dihapus permanen beserta pembayaran bon dan retur-nya, lalu stok barang dikembalikan seperti sebelum dijual.',
                style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
              ),
              const SizedBox(height: 16),
              Panel(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_error != null)
                      Container(
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.all(10),
                        decoration:
                            BoxDecoration(color: const Color(0xFFFEF2F2), borderRadius: BorderRadius.circular(8)),
                        child: Text(_error!, style: const TextStyle(color: Color(0xFFB91C1C), fontSize: 13)),
                      ),
                    FieldBaris(
                      label: 'Tanggal penjualan',
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: OutlinedButton.icon(
                          onPressed: _loading ? null : _pilihTanggal,
                          icon: const Icon(Icons.calendar_today_outlined, size: 16),
                          label: Text(r == null
                              ? 'Pilih rentang tanggal'
                              : r.start == r.end
                                  ? tanggal(r.start)
                                  : '${tanggal(r.start)} – ${tanggal(r.end)}'),
                        ),
                      ),
                    ),
                    if (p != null) ...[
                      Container(
                        padding: const EdgeInsets.all(12),
                        margin: const EdgeInsets.only(bottom: 12),
                        decoration:
                            BoxDecoration(color: const Color(0xFFFFF7ED), borderRadius: BorderRadius.circular(8)),
                        child: Text(
                          n('jumlah_nota') == 0
                              ? 'Tidak ada penjualan pada rentang ini.'
                              : 'Akan dihapus: ${angka(n('jumlah_nota'))} nota (${angka(n('jumlah_barang'))} baris barang, '
                                  'penjualan ${rupiah(n('total_penjualan'))}), ${angka(n('jumlah_bayar_bon'))} pembayaran bon, '
                                  '${angka(n('jumlah_retur'))} retur.',
                          style: const TextStyle(fontSize: 13.5, color: Color(0xFF9A3412)),
                        ),
                      ),
                      if (n('jumlah_nota') > 0) ...[
                        FieldBaris(
                          label: 'Password Anda',
                          child: TextField(
                            controller: _password,
                            obscureText: true,
                            decoration: const InputDecoration(isDense: true, hintText: 'untuk konfirmasi'),
                            onSubmitted: (_) => _hapus(),
                          ),
                        ),
                        Align(
                          alignment: Alignment.centerRight,
                          child: FilledButton.icon(
                            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFDC2626)),
                            onPressed: _loading ? null : _hapus,
                            icon: const Icon(Icons.delete_forever_outlined, size: 18),
                            label: const Text('Hapus Data Penjualan'),
                          ),
                        ),
                      ],
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
