import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../katalog/ui.dart';
import '../providers/auth_provider.dart';
import '../theme/app_theme.dart';
import '../util/format.dart';
import '../widgets/app_table.dart';
import '../widgets/page_header.dart';

DateTime _hari(DateTime d) => DateTime(d.year, d.month, d.day);

/// History login akun (Pengaturan Umum, PDF hal. 61): siapa login, kapan, dari aplikasi & komputer mana, berhasil
/// atau gagal. Pemilik bisa melihat semua toko.
class HistoryLoginScreen extends ConsumerStatefulWidget {
  const HistoryLoginScreen({super.key});

  @override
  ConsumerState<HistoryLoginScreen> createState() => _HistoryLoginScreenState();
}

class _HistoryLoginScreenState extends ConsumerState<HistoryLoginScreen> {
  DateTimeRange _rentang =
      DateTimeRange(start: _hari(DateTime.now()).subtract(const Duration(days: 6)), end: _hari(DateTime.now()));
  String _q = '';
  String _status = '';
  bool _semua = false;
  List<Map<String, dynamic>> _data = const [];
  bool _loading = true;
  Object? _error;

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
      final d = await ref.read(apiServiceProvider).get('/history-login', query: {
        'dari': isoTanggal(_rentang.start),
        'sampai': isoTanggal(_rentang.end),
        'q': _q,
        'status': _status,
        if (_semua) 'semua': '1',
      }) as List;
      if (mounted) setState(() => _data = d.cast<Map<String, dynamic>>());
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _pilihTanggal() async {
    final r = await showDateRangePicker(
        context: context, firstDate: DateTime(2020), lastDate: DateTime.now(), initialDateRange: _rentang);
    if (r == null) return;
    _rentang = DateTimeRange(start: _hari(r.start), end: _hari(r.end));
    _muat();
  }

  @override
  Widget build(BuildContext context) {
    final pemilik = ref.watch(authProvider).user?.pemilik ?? false;
    final r = _rentang;
    final periode = r.start == r.end ? tanggal(r.start) : '${tanggal(r.start)} – ${tanggal(r.end)}';
    final gagal = _data.where((x) => x['berhasil'] != true).length;
    Widget status(String kode, String label) => Padding(
          padding: const EdgeInsets.only(right: 6),
          child: ChoiceChip(
            label: Text(label),
            selected: _status == kode,
            onSelected: (_) {
              _status = kode;
              _muat();
            },
          ),
        );
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PageHeader(
            title: 'History Login Akun',
            badge: '${_data.length} login${gagal > 0 ? ' · $gagal gagal' : ''}',
            action: IconButton(tooltip: 'Muat ulang', onPressed: _muat, icon: const Icon(Icons.refresh)),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 4,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              OutlinedButton.icon(
                onPressed: _pilihTanggal,
                icon: const Icon(Icons.calendar_today_outlined, size: 16),
                label: Text(periode),
              ),
              const SizedBox(width: 10),
              status('', 'Semua'),
              status('berhasil', 'Berhasil'),
              status('gagal', 'Gagal'),
              const SizedBox(width: 6),
              KotakCari(
                hint: 'Cari username, nama, komputer...',
                lebar: 280,
                onCari: (q) {
                  _q = q;
                  _muat();
                },
              ),
              if (pemilik) ...[
                const SizedBox(width: 6),
                FilterChip(
                  label: const Text('Semua toko'),
                  selected: _semua,
                  onSelected: (v) {
                    _semua = v;
                    _muat();
                  },
                ),
              ],
            ],
          ),
          const SizedBox(height: 12),
          Expanded(
            child: Panel(
              child: _error != null
                  ? Center(child: TextButton(onPressed: _muat, child: Text('$_error  ·  Coba lagi')))
                  : _loading && _data.isEmpty
                      ? const Center(child: CircularProgressIndicator())
                      : AppTable<Map<String, dynamic>>(
                          kolom: const [
                            Kolom('Waktu', flex: 3),
                            Kolom('Akun', flex: 4),
                            Kolom('Aplikasi', flex: 2),
                            Kolom('Toko', flex: 3),
                            Kolom('Komputer', flex: 3),
                            Kolom('IP', flex: 2),
                            Kolom('Status', flex: 4),
                          ],
                          rows: _data,
                          kosong: 'Belum ada login di periode ini.',
                          sel: (x, _) {
                            final ok = x['berhasil'] == true;
                            final nama = (x['nama'] as String?) ?? '';
                            return [
                              Text(waktu(x['waktu']), style: const TextStyle(fontSize: 13)),
                              Text(nama.isEmpty ? '${x['username']}' : '$nama (${x['username']})',
                                  overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
                              Text('${x['aplikasi']}', style: const TextStyle(fontSize: 13)),
                              Text('${x['toko'] ?? ''}'.isEmpty ? '-' : '${x['toko']}',
                                  overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
                              Text('${x['perangkat']}'.isEmpty ? '-' : '${x['perangkat']}',
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 13, color: AppColors.textSecondary)),
                              Text('${x['ip']}', style: const TextStyle(fontSize: 12.5, color: AppColors.textMuted)),
                              Text(
                                ok ? 'Berhasil' : 'Gagal · ${x['keterangan']}',
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: ok ? const Color(0xFF15803D) : const Color(0xFFDC2626)),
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
