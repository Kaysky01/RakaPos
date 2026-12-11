import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../katalog/ui.dart';
import '../providers/auth_provider.dart';
import '../theme/app_theme.dart';
import '../util/format.dart';
import '../widgets/app_table.dart';
import '../widgets/page_header.dart';

/// Satu aksi simpan/hapus (beberapa kolom yang berubah sekaligus).
class _Aksi {
  final String waktu, toko, jenis, judul, aksi, user, perangkat, sumber;
  final List<({String label, String? lama, String? baru})> ubah;

  _Aksi(this.waktu, this.toko, this.jenis, this.judul, this.aksi, this.user, this.perangkat, this.sumber, this.ubah);
}

/// Riwayat Perubahan: siapa mengubah data apa, kapan, dari komputer mana, nilai lama → baru.
/// Pemilik bisa melihat semua toko; admin toko (panel Kelola Akun) hanya toko yang sedang dibuka.
class RiwayatScreen extends ConsumerStatefulWidget {
  const RiwayatScreen({super.key});

  @override
  ConsumerState<RiwayatScreen> createState() => _RiwayatScreenState();
}

DateTime _hari(DateTime d) => DateTime(d.year, d.month, d.day);

class _RiwayatScreenState extends ConsumerState<RiwayatScreen> {
  DateTimeRange _rentang = DateTimeRange(start: _hari(DateTime.now()), end: _hari(DateTime.now()));
  String _preset = 'hari';
  String _q = '';
  String? _jenis;
  bool _semua = false;
  List<String> _daftarJenis = const [];
  List<_Aksi> _aksi = const [];
  int _jumlahBaris = 0;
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
      final d = await ref.read(apiServiceProvider).get('/riwayat', query: {
        'dari': isoTanggal(_rentang.start),
        'sampai': isoTanggal(_rentang.end),
        'q': _q,
        'jenis': _jenis,
        if (_semua) 'semua': '1',
      }) as Map<String, dynamic>;
      final rows = (d['rows'] as List).cast<Map<String, dynamic>>();
      // Gabungkan baris per grup (satu kali simpan) supaya beberapa kolom yang berubah tampil bersama.
      final grup = <String, _Aksi>{};
      final urut = <_Aksi>[];
      for (final r in rows) {
        final g = r['grup'] as String;
        var a = grup[g];
        if (a == null) {
          a = _Aksi('${r['waktu']}', '${r['toko']}', '${r['jenis']}', '${r['judul']}', '${r['aksi']}', '${r['user']}',
              '${r['perangkat']}', '${r['sumber']}', []);
          grup[g] = a;
          urut.add(a);
        }
        a.ubah.add((label: '${r['label']}', lama: r['lama'] as String?, baru: r['baru'] as String?));
      }
      if (!mounted) return;
      setState(() {
        _aksi = urut;
        _jumlahBaris = rows.length;
        _daftarJenis = (d['jenis'] as List).cast<String>();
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
      _ => DateTimeRange(start: now, end: now),
    };
    _muat();
  }

  Future<void> _pilihTanggal() async {
    final r = await showDateRangePicker(
        context: context, firstDate: DateTime(2020), lastDate: DateTime.now(), initialDateRange: _rentang);
    if (r == null) return;
    _preset = '';
    _rentang = DateTimeRange(start: _hari(r.start), end: _hari(r.end));
    _muat();
  }

  @override
  Widget build(BuildContext context) {
    final pemilik = ref.watch(authProvider).user?.pemilik ?? false;
    final r = _rentang;
    final periode = r.start == r.end ? tanggal(r.start) : '${tanggal(r.start)} – ${tanggal(r.end)}';
    Widget preset(String kode, String label) => Padding(
          padding: const EdgeInsets.only(right: 6),
          child: ChoiceChip(label: Text(label), selected: _preset == kode, onSelected: (_) => _pakaiPreset(kode)),
        );

    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PageHeader(
            title: 'Riwayat Perubahan',
            badge: '${_aksi.length} perubahan',
            action: IconButton(tooltip: 'Muat ulang', onPressed: _muat, icon: const Icon(Icons.refresh)),
          ),
          const SizedBox(height: 6),
          const Text(
            'Setiap edit & hapus data tercatat: siapa, kapan, dari komputer mana, dan nilai sebelum → sesudah.',
            style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 4,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              preset('hari', 'Hari ini'),
              preset('7hari', '7 hari'),
              preset('bulan', 'Bulan ini'),
              OutlinedButton.icon(
                onPressed: _pilihTanggal,
                icon: const Icon(Icons.calendar_today_outlined, size: 16),
                label: Text(periode),
              ),
              const SizedBox(width: 10),
              SizedBox(
                width: 220,
                child: DropdownButtonFormField<String?>(
                  initialValue: _jenis,
                  isDense: true,
                  isExpanded: true,
                  items: [
                    const DropdownMenuItem<String?>(value: null, child: Text('Semua jenis data')),
                    for (final j in _daftarJenis) DropdownMenuItem<String?>(value: j, child: Text(j)),
                  ],
                  onChanged: (v) {
                    _jenis = v;
                    _muat();
                  },
                ),
              ),
              const SizedBox(width: 6),
              KotakCari(
                hint: 'Cari data, user, komputer, nilai...',
                lebar: 300,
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
                  : _loading && _aksi.isEmpty
                      ? const Center(child: CircularProgressIndicator())
                      : AppTable<_Aksi>(
                          kolom: [
                            const Kolom('Waktu', flex: 2),
                            const Kolom('Oleh', flex: 3),
                            const Kolom('Data', flex: 4),
                            if (_semua) const Kolom('Toko', flex: 2),
                            const Kolom('Perubahan', flex: 8),
                          ],
                          rows: _aksi,
                          kosong: 'Belum ada perubahan data di periode ini',
                          sel: (a, _) => [
                            _DuaBaris(a.waktu.substring(11, 19), tanggal(a.waktu)),
                            _DuaBaris(a.user, a.perangkat.isEmpty ? '-' : a.perangkat),
                            _DuaBaris(a.judul.isEmpty ? a.jenis : a.judul, a.jenis, tebal: true),
                            if (_semua) Sel(a.toko),
                            _Perubahan(a),
                          ],
                        ),
            ),
          ),
          if (_jumlahBaris >= 500)
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text(
                  'Menampilkan 500 perubahan terbaru. Persempit tanggal atau pencarian untuk melihat yang lain.',
                  style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
            ),
        ],
      ),
    );
  }
}

class _DuaBaris extends StatelessWidget {
  final String atas, bawah;
  final bool tebal;

  const _DuaBaris(this.atas, this.bawah, {this.tebal = false});

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(atas,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontWeight: tebal ? FontWeight.w700 : FontWeight.w600, color: AppColors.textPrimary)),
          Text(bawah,
              overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted)),
        ],
      );
}

/// Daftar "Label: lama → baru", atau isi data yang dihapus.
class _Perubahan extends StatelessWidget {
  final _Aksi a;

  const _Perubahan(this.a);

  static String _nilai(String? v) => v == null || v.isEmpty ? '(kosong)' : v;

  @override
  Widget build(BuildContext context) {
    if (a.aksi == 'hapus') {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Text.rich(TextSpan(children: [
          const TextSpan(
              text: 'DIHAPUS  ', style: TextStyle(fontWeight: FontWeight.w800, color: AppColors.error, fontSize: 12)),
          TextSpan(
              text: _nilai(a.ubah.first.lama), style: const TextStyle(fontSize: 12.5, color: AppColors.textSecondary)),
        ])),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final u in a.ubah)
            Text.rich(
              TextSpan(children: [
                TextSpan(
                    text: '${u.label}: ',
                    style: const TextStyle(fontWeight: FontWeight.w600, color: AppColors.textPrimary)),
                TextSpan(
                  text: _nilai(u.lama),
                  style: const TextStyle(color: AppColors.error, decoration: TextDecoration.lineThrough),
                ),
                const TextSpan(text: '  →  ', style: TextStyle(color: AppColors.textMuted)),
                TextSpan(
                    text: _nilai(u.baru),
                    style: const TextStyle(color: AppColors.success, fontWeight: FontWeight.w600)),
              ]),
              style: const TextStyle(fontSize: 12.5),
            ),
        ],
      ),
    );
  }
}
