import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../providers/auth_provider.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../util/format.dart';
import '../widgets/app_table.dart';
import '../widgets/dialogs.dart';
import '../widgets/page_header.dart';

/// Jumlah yang perlu diputuskan: transaksi offline yang ditolak server online & stok minus.
/// Dicek tiap menit oleh bar atas Menu Admin (akun pemilik / Kelola Akun / Katalog).
final ringkasOfflineProvider = StateProvider<({int masalah, int stokMinus})>((ref) {
  ref.watch(tokoAktifProvider);
  return (masalah: 0, stokMinus: 0);
});

bool bolehDataOffline(UserResponse? u) => u != null && (u.punya('kelola_akun') || u.punya('katalog'));

/// Tombol "N data offline perlu dicek" di bar atas + popup sekali per sesi saat pertama ada.
class TandaDataOffline extends ConsumerStatefulWidget {
  const TandaDataOffline({super.key});

  @override
  ConsumerState<TandaDataOffline> createState() => _TandaDataOfflineState();
}

class _TandaDataOfflineState extends ConsumerState<TandaDataOffline> {
  Timer? _timer;
  static bool _sudahPopup = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _cek());
    _timer = Timer.periodic(const Duration(minutes: 1), (_) => _cek());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _cek() async {
    if (!bolehDataOffline(ref.read(authProvider).user)) return;
    try {
      final d = await ref.read(apiServiceProvider).get('/sinkron-masalah/ringkas') as Map<String, dynamic>;
      if (!mounted) return;
      final r = (masalah: (d['masalah'] as num).toInt(), stokMinus: (d['stok_minus'] as num).toInt());
      ref.read(ringkasOfflineProvider.notifier).state = r;
      if (!_sudahPopup && r.masalah + r.stokMinus > 0) {
        _sudahPopup = true;
        _popup(r);
      }
    } catch (_) {}
  }

  Future<void> _popup(({int masalah, int stokMinus}) r) async {
    final lihat = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        icon: const Icon(Icons.sync_problem, color: Color(0xFFB45309), size: 36),
        title: const Text('Ada data dari mode offline yang perlu dicek'),
        content: Text([
          if (r.masalah > 0)
            '• ${r.masalah} transaksi offline ditolak server online (perlu dipilih: coba lagi atau lewati).',
          if (r.stokMinus > 0)
            '• ${r.stokMinus} barang stoknya jadi minus karena penjualan offline (perlu dicek / stok opname).',
        ].join('\n')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Nanti')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Lihat sekarang')),
        ],
      ),
    );
    if (lihat == true && mounted) context.go('/data-offline');
  }

  @override
  Widget build(BuildContext context) {
    final r = ref.watch(ringkasOfflineProvider);
    final n = r.masalah + r.stokMinus;
    if (n == 0) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(right: 12),
      child: FilledButton.icon(
        style: FilledButton.styleFrom(backgroundColor: const Color(0xFFB45309), visualDensity: VisualDensity.compact),
        onPressed: () => context.go('/data-offline'),
        icon: const Icon(Icons.sync_problem, size: 17),
        label: Text('$n data offline perlu dicek'),
      ),
    );
  }
}

/// Halaman Data Offline: transaksi offline yang ditolak server online & stok minus.
class DataOfflineScreen extends ConsumerStatefulWidget {
  const DataOfflineScreen({super.key});

  @override
  ConsumerState<DataOfflineScreen> createState() => _DataOfflineScreenState();
}

class _DataOfflineScreenState extends ConsumerState<DataOfflineScreen> {
  List<Map<String, dynamic>> _masalah = const [];
  List<Map<String, dynamic>> _minus = const [];
  bool _loading = true;
  Object? _error;
  final _proses = <String>{};

  ApiService get _api => ref.read(apiServiceProvider);
  bool get _bolehMasalah => ref.read(authProvider).user?.punya('kelola_akun') ?? false;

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
      final hasil = await Future.wait([
        if (_bolehMasalah) _api.get('/sinkron-masalah') else Future.value(const []),
        _api.get('/stok-minus'),
      ]);
      if (!mounted) return;
      setState(() {
        _masalah = (hasil[0] as List).cast<Map<String, dynamic>>();
        _minus = (hasil[1] as List).cast<Map<String, dynamic>>();
      });
      ref.read(ringkasOfflineProvider.notifier).state = (masalah: _masalah.length, stokMinus: _minus.length);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _aksi(String id, Future<void> Function() f) async {
    setState(() => _proses.add(id));
    try {
      await f();
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    } finally {
      if (mounted) setState(() => _proses.remove(id));
    }
    _muat();
  }

  Future<void> _coba(Map<String, dynamic> m) => _aksi(m['id'] as String, () async {
        final d = await _api.post('/sinkron-masalah/${m['id']}/coba') as Map<String, dynamic>;
        if (!mounted) return;
        d['ok'] == true
            ? tampilkanInfo(context, '${m['jenis']} berhasil masuk server online')
            : tampilkanError(context, 'Masih ditolak: ${d['alasan']}');
      });

  Future<void> _lewati(Map<String, dynamic> m) async {
    if (!await konfirmasi(context,
        judul: 'Lewati ${m['jenis']}?',
        pesan:
            'Transaksi offline ini tidak akan dimasukkan ke server online. Keputusan Anda tercatat di Riwayat Perubahan.',
        ya: 'Ya, Lewati',
        bahaya: true)) {
      return;
    }
    await _aksi(m['id'] as String, () => _api.post('/sinkron-masalah/${m['id']}/lewati'));
  }

  /// Ringkasan isi transaksi offline untuk tabel.
  static String _isi(Map<String, dynamic> m) {
    final isi = m['isi'];
    if (isi is! Map) return '-';
    String rp(Object? v) => rupiah((v as num?) ?? 0);
    return switch (m['rute']) {
      'POST /api/v1/penjualan/kirim' =>
        '${(isi['items'] as List?)?.length ?? 0} barang · ${isi['metode'] ?? ''}${isi['customer_id'] != null ? ' · dengan customer' : ''}',
      'POST /api/v1/customer' => '${isi['nama'] ?? ''}${isi['telp'] != null ? ' · ${isi['telp']}' : ''}',
      'POST /api/v1/pengeluaran' => '${isi['keterangan'] ?? ''} · ${rp(isi['jumlah'])} · ${isi['metode'] ?? ''}',
      'POST /api/v1/hutang-customer/:id/bayar' => 'Bayar ${rp(isi['jumlah'])} · ${isi['metode'] ?? ''}',
      'POST /api/v1/kasir/:id/bayar' => 'Bayar ${rp(isi['bayar'])} · ${isi['metode'] ?? ''}',
      'POST /api/v1/kasir/:id/batal' => 'Alasan: ${isi['alasan'] ?? '-'}',
      _ => '-',
    };
  }

  @override
  Widget build(BuildContext context) {
    final pemilik = ref.watch(authProvider).user?.pemilik ?? false;
    return DefaultTabController(
      length: 2,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PageHeader(
              title: 'Data Offline',
              badge: '${_masalah.length + _minus.length} perlu dicek',
              action: IconButton(tooltip: 'Muat ulang', onPressed: _muat, icon: const Icon(Icons.refresh)),
            ),
            const SizedBox(height: 6),
            Text(
              'Transaksi saat internet mati dikirim otomatis ke server online begitu internet kembali, dengan nomor nota '
              'dan waktu aslinya. Yang ditolak server online (mis. bon sudah lunas, akses akun dicabut) menunggu keputusan '
              'di sini.${pemilik ? ' Anda melihat semua toko.' : ''}',
              style: const TextStyle(fontSize: 13, color: AppColors.textSecondary),
            ),
            const SizedBox(height: 10),
            TabBar(
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              tabs: [
                Tab(text: 'Transaksi offline ditolak (${_masalah.length})'),
                Tab(text: 'Stok minus (${_minus.length})'),
              ],
            ),
            const SizedBox(height: 10),
            Expanded(
              child: _error != null
                  ? Center(child: TextButton(onPressed: _muat, child: Text('$_error  ·  Coba lagi')))
                  : _loading && _masalah.isEmpty && _minus.isEmpty
                      ? const Center(child: CircularProgressIndicator())
                      : TabBarView(children: [_tabMasalah(), _tabMinus()]),
            ),
          ],
        ),
      ),
    );
  }

  Widget _tabMasalah() {
    if (!_bolehMasalah) {
      return const Center(child: Text('Butuh panel Kelola Akun untuk memutuskan transaksi offline yang ditolak.'));
    }
    return Panel(
      child: AppTable<Map<String, dynamic>>(
        kosong: 'Tidak ada transaksi offline yang ditolak',
        kolom: const [
          Kolom('Waktu offline', flex: 3),
          Kolom('Toko', flex: 2),
          Kolom('Oleh', flex: 3),
          Kolom('Transaksi', flex: 5),
          Kolom('Alasan ditolak', flex: 5),
          Kolom('', flex: 3, align: TextAlign.center),
        ],
        rows: _masalah,
        sel: (m, _) {
          final sibuk = _proses.contains(m['id']);
          return [
            Sel('${m['waktu_offline']}'),
            Sel('${m['toko']}'),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Sel('${m['user']}', tebal: true),
                Text('${m['perangkat']}'.isEmpty ? '-' : '${m['perangkat']}',
                    style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted)),
              ],
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Sel('${m['jenis']}', tebal: true),
                Text(_isi(m), style: const TextStyle(fontSize: 12, color: AppColors.textSecondary)),
              ],
            ),
            Sel('${m['alasan']}', warna: AppColors.error),
            sibuk
                ? const Center(child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)))
                : Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      TextButton(onPressed: () => _coba(m), child: const Text('Coba lagi')),
                      TextButton(
                        onPressed: () => _lewati(m),
                        style: TextButton.styleFrom(foregroundColor: AppColors.error),
                        child: const Text('Lewati'),
                      ),
                    ],
                  ),
          ];
        },
      ),
    );
  }

  Widget _tabMinus() => Panel(
        child: AppTable<Map<String, dynamic>>(
          kosong: 'Tidak ada stok minus',
          kolom: const [
            Kolom('Waktu', flex: 2),
            Kolom('Toko', flex: 2),
            Kolom('Barang', flex: 5),
            Kolom('Kurang', flex: 1, align: TextAlign.right),
            Kolom('Nota', flex: 2),
            Kolom('Stok sekarang', flex: 2, align: TextAlign.right),
            Kolom('', flex: 2, align: TextAlign.center),
          ],
          rows: _minus,
          sel: (x, _) {
            final stok = (x['stok_sekarang'] as num).toInt();
            return [
              Sel('${x['waktu']}'),
              Sel('${x['toko']}'),
              Sel('${x['barang']}', tebal: true),
              Sel('${x['kurang']}', warna: AppColors.error, tebal: true),
              Sel('${x['no_nota']}'),
              Sel(angka(stok), warna: stok < 0 ? AppColors.error : null, tebal: stok < 0),
              _proses.contains(x['id'])
                  ? const Center(
                      child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)))
                  : TextButton(
                      onPressed: () => _aksi(x['id'] as String, () => _api.post('/stok-minus/${x['id']}/selesai')),
                      child: const Text('Sudah dicek'),
                    ),
            ];
          },
        ),
      );
}
