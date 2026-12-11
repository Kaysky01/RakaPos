import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../katalog/ui.dart';
import '../providers/auth_provider.dart';
import '../theme/app_theme.dart';
import '../util/format.dart';
import '../widgets/app_table.dart';
import '../widgets/dialogs.dart';
import '../widgets/page_header.dart';

/// Recycle bin (Pengaturan Umum, PDF hal. 61): data yang dihapus — produk, merk produk, nama master, nota & barang
/// di nota, customer, karyawan — bisa dipulihkan atau dihapus permanen.
class RecycleBinScreen extends ConsumerStatefulWidget {
  const RecycleBinScreen({super.key});

  @override
  ConsumerState<RecycleBinScreen> createState() => _RecycleBinScreenState();
}

class _RecycleBinScreenState extends ConsumerState<RecycleBinScreen> {
  List<Map<String, dynamic>> _isi = const [];
  String? _jenis;
  String _q = '';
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
      final d = await ref.read(apiServiceProvider).get('/recycle-bin') as List;
      if (mounted) setState(() => _isi = d.cast<Map<String, dynamic>>());
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<Map<String, dynamic>> get _tampil {
    final q = _q.toLowerCase();
    return [
      for (final x in _isi)
        if ((_jenis == null || x['jenis'] == _jenis) &&
            (q.isEmpty || '${x['judul']} ${x['oleh']}'.toLowerCase().contains(q)))
          x,
    ];
  }

  Future<void> _pulihkan(Map<String, dynamic> x) async {
    final ok = await konfirmasi(context,
        judul: 'Pulihkan ${x['jenis'].toString().toLowerCase()} ini?', pesan: '${x['judul']}', ya: 'Ya, Pulihkan');
    if (!ok || !mounted) return;
    try {
      await ref.read(apiServiceProvider).post('/recycle-bin/${x['id']}/pulihkan');
      if (!mounted) return;
      tampilkanInfo(context, '${x['judul']} dipulihkan');
      _muat();
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    }
  }

  Future<void> _hapus(Map<String, dynamic> x) async {
    final ok = await konfirmasiHapus(context,
        judul: 'Hapus permanen?', pesan: '${x['judul']}\nData ini tidak bisa dipulihkan lagi.');
    if (!ok || !mounted) return;
    try {
      await ref.read(apiServiceProvider).delete('/recycle-bin/${x['id']}');
      if (!mounted) return;
      tampilkanInfo(context, 'Dihapus permanen');
      _muat();
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final daftarJenis = {for (final x in _isi) x['jenis'] as String}.toList()..sort();
    final tampil = _tampil;
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PageHeader(
            title: 'Recycle Bin',
            badge: '${_isi.length} data',
            action: IconButton(tooltip: 'Muat ulang', onPressed: _muat, icon: const Icon(Icons.refresh)),
          ),
          const SizedBox(height: 6),
          const Text(
            'Data yang dihapus bisa dipulihkan seperti semula. Produk & merk produk pulih beserta stok dan harganya.',
            style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
          ),
          const SizedBox(height: 14),
          Row(children: [
            SizedBox(
              width: 220,
              child: DropdownButtonFormField<String?>(
                key: ValueKey(daftarJenis.length),
                initialValue: _jenis,
                isDense: true,
                isExpanded: true,
                items: [
                  const DropdownMenuItem<String?>(value: null, child: Text('Semua jenis data')),
                  for (final j in daftarJenis) DropdownMenuItem<String?>(value: j, child: Text(j)),
                ],
                onChanged: (v) => setState(() => _jenis = v),
              ),
            ),
            const SizedBox(width: 10),
            KotakCari(hint: 'Cari data atau yang menghapus...', lebar: 300, onCari: (q) => setState(() => _q = q)),
          ]),
          const SizedBox(height: 12),
          Expanded(
            child: Panel(
              child: _error != null
                  ? Center(child: TextButton(onPressed: _muat, child: Text('$_error  ·  Coba lagi')))
                  : _loading && _isi.isEmpty
                      ? const Center(child: CircularProgressIndicator())
                      : AppTable<Map<String, dynamic>>(
                          kolom: const [
                            Kolom('Dihapus', flex: 3),
                            Kolom('Jenis', flex: 2),
                            Kolom('Data', flex: 7),
                            Kolom('Oleh', flex: 2),
                            Kolom('', flex: 4, align: TextAlign.right),
                          ],
                          rows: tampil,
                          kosong: 'Recycle bin kosong.',
                          sel: (x, _) => [
                            Text(waktu(x['waktu']), style: const TextStyle(fontSize: 13)),
                            Text(x['jenis'] as String? ?? '',
                                style: const TextStyle(fontSize: 13, color: AppColors.textSecondary)),
                            Text(x['judul'] as String? ?? '',
                                overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
                            Text((x['oleh'] as String?)?.isNotEmpty == true ? x['oleh'] as String : '-',
                                style: const TextStyle(fontSize: 13, color: AppColors.textSecondary)),
                            Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                              OutlinedButton.icon(
                                onPressed: () => _pulihkan(x),
                                icon: const Icon(Icons.restore, size: 16),
                                label: const Text('Pulihkan'),
                              ),
                              if (x['bisa_hapus'] == true)
                                IconButton(
                                  tooltip: 'Hapus permanen',
                                  onPressed: () => _hapus(x),
                                  icon: const Icon(Icons.delete_forever_outlined, size: 18, color: Color(0xFFDC2626)),
                                ),
                            ]),
                          ],
                        ),
            ),
          ),
        ],
      ),
    );
  }
}
