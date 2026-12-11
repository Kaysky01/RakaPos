import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/auth_provider.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/app_table.dart';
import '../widgets/dialogs.dart';
import '../widgets/page_header.dart';

/// Server Lokal: server cadangan di komputer kasir yang menyalin data toko ini dari server online, supaya
/// toko tetap bisa login & melihat harga/stok saat internet mati. Kunci dibuat per toko (toko yang sedang dibuka).
class ServerLokalScreen extends ConsumerStatefulWidget {
  const ServerLokalScreen({super.key});

  @override
  ConsumerState<ServerLokalScreen> createState() => _ServerLokalScreenState();
}

class _ServerLokalScreenState extends ConsumerState<ServerLokalScreen> {
  List<Map<String, dynamic>> _list = const [];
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
      final d = await _api.get('/server-lokal') as List;
      if (mounted) setState(() => _list = d.cast<Map<String, dynamic>>());
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _buat() async {
    final nama = await showDialog<String>(context: context, builder: (_) => const _DialogNama());
    if (nama == null || !mounted) return;
    try {
      final d = await _api.post('/server-lokal', {'nama': nama}) as Map<String, dynamic>;
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _DialogKunci(nama: nama, kunci: d['kunci'] as String),
      );
      _muat();
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    }
  }

  Future<void> _cabut(Map<String, dynamic> s) async {
    if (!await konfirmasiHapus(context,
        judul: 'Cabut kunci ${s['nama']}?',
        pesan:
            'Server lokal yang memakai kunci ini langsung berhenti menyalin data. Datanya yang sudah tersalin tetap ada.')) {
      return;
    }
    try {
      await _api.delete('/server-lokal/${s['id']}');
      _muat();
      if (mounted) tampilkanInfo(context, 'Kunci dicabut');
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    }
  }

  /// Tersambung = sinkron dalam 10 menit terakhir (server lokal menarik data setiap 2 menit).
  static (String, Color) _status(Map<String, dynamic> s) {
    final t = DateTime.tryParse('${s['terakhir_sinkron'] ?? ''}');
    if (t == null) return ('Belum pernah tersambung', AppColors.textMuted);
    final menit = DateTime.now().difference(t).inMinutes;
    if (menit <= 10) return ('Tersambung · ${menit < 1 ? 'baru saja' : '$menit menit lalu'}', AppColors.success);
    if (menit < 60 * 24) {
      return ('Terakhir ${(menit / 60).floor()} jam ${menit % 60} menit lalu', const Color(0xFFB45309));
    }
    return ('Terakhir ${(menit / 60 / 24).floor()} hari lalu', AppColors.error);
  }

  @override
  Widget build(BuildContext context) {
    final toko = ref.watch(authProvider).user?.tokoNama ?? '';
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PageHeader(
            title: 'Server Lokal',
            badge: toko,
            action: FilledButton.icon(
              onPressed: _buat,
              icon: const Icon(Icons.vpn_key_outlined, size: 18),
              label: const Text('Buat Kunci'),
            ),
          ),
          const SizedBox(height: 8),
          const _Penjelasan(),
          const SizedBox(height: 14),
          Expanded(
            child: Panel(
              child: _error != null
                  ? Center(child: TextButton(onPressed: _muat, child: Text('$_error  ·  Coba lagi')))
                  : _loading && _list.isEmpty
                      ? const Center(child: CircularProgressIndicator())
                      : AppTable<Map<String, dynamic>>(
                          kolom: const [
                            Kolom('Nama', flex: 4),
                            Kolom('Status', flex: 4),
                            Kolom('IP terakhir', flex: 3),
                            Kolom('Dibuat', flex: 3),
                            Kolom('', flex: 2, align: TextAlign.center),
                          ],
                          rows: _list,
                          kosong: 'Belum ada server lokal untuk toko ini. Klik Buat Kunci.',
                          sel: (s, _) {
                            final (teks, warna) = _status(s);
                            return [
                              Sel('${s['nama']}', tebal: true),
                              Row(
                                children: [
                                  Container(
                                      width: 8,
                                      height: 8,
                                      decoration: BoxDecoration(color: warna, shape: BoxShape.circle)),
                                  const SizedBox(width: 8),
                                  Flexible(child: Sel(teks, warna: warna)),
                                ],
                              ),
                              Sel('${s['terakhir_ip']}'.isEmpty ? '-' : '${s['terakhir_ip']}'),
                              Sel('${s['dibuat']}'),
                              TextButton(
                                onPressed: () => _cabut(s),
                                style: TextButton.styleFrom(foregroundColor: AppColors.error),
                                child: const Text('Cabut'),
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

class _Penjelasan extends StatelessWidget {
  const _Penjelasan();

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppColors.accentLight,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: const Color(0xFFBFD3FB)),
        ),
        child: const Text(
          'Server lokal dipasang di komputer kasir toko ini (installer Kasir, pilih "Kasir + Server lokal"; MySQL harus '
          'sudah terpasang). Server lokal menyalin data toko ini setiap 2 menit: katalog & harga, stok, customer, nota, '
          'bon, dan akun yang punya akses ke toko ini. Saat internet mati, komputer toko bisa login ke server lokal dan '
          'melihat data terakhir. Untuk sementara server lokal hanya untuk melihat; transaksi offline menyusul.',
          style: TextStyle(fontSize: 13, color: AppColors.textSecondary, height: 1.45),
        ),
      );
}

class _DialogNama extends StatefulWidget {
  const _DialogNama();

  @override
  State<_DialogNama> createState() => _DialogNamaState();
}

class _DialogNamaState extends State<_DialogNama> {
  final _nama = TextEditingController(text: 'Komputer Kasir');

  @override
  void dispose() {
    _nama.dispose();
    super.dispose();
  }

  void _ok() {
    if (_nama.text.trim().isNotEmpty) Navigator.pop(context, _nama.text.trim());
  }

  @override
  Widget build(BuildContext context) => FormDialog(
        judul: 'Buat Kunci Server Lokal',
        labelAksi: 'Buat',
        onAksi: _ok,
        child: FieldBaris(
          label: 'Nama komputer',
          child: TextField(controller: _nama, autofocus: true, onSubmitted: (_) => _ok()),
        ),
      );
}

/// Kunci hanya ditampilkan sekali (server hanya menyimpan hash-nya).
class _DialogKunci extends StatelessWidget {
  final String nama;
  final String kunci;

  const _DialogKunci({required this.nama, required this.kunci});

  @override
  Widget build(BuildContext context) {
    final server = ApiService.akar(ApiService.server);
    final env = 'MODE=lokal\nSINKRON_URL=$server\nSINKRON_KUNCI=$kunci';
    Widget kotak(String teks) => Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: const Color(0xFF0F172A), borderRadius: BorderRadius.circular(8)),
          child: SelectableText(teks,
              style: const TextStyle(fontFamily: 'Consolas', fontSize: 13.5, color: Color(0xFFE2E8F0), height: 1.5)),
        );
    return AlertDialog(
      title: Text('Kunci untuk $nama'),
      content: SizedBox(
        width: 560,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Kunci ini hanya ditampilkan SEKALI. Salin sekarang.',
                style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.error)),
            const SizedBox(height: 10),
            kotak(kunci),
            const SizedBox(height: 14),
            const Text(
                'Di komputer kasir: jalankan installer Kasir, pilih "Kasir + Server lokal", lalu isi alamat server '
                'online dan kunci di atas. Untuk memasang manual, isi .env server lokal dengan:',
                style: TextStyle(fontSize: 13, color: AppColors.textSecondary)),
            const SizedBox(height: 8),
            kotak(env),
          ],
        ),
      ),
      actions: [
        TextButton.icon(
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: kunci));
            if (context.mounted) tampilkanInfo(context, 'Kunci disalin');
          },
          icon: const Icon(Icons.copy, size: 16),
          label: const Text('Salin kunci'),
        ),
        TextButton.icon(
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: env));
            if (context.mounted) tampilkanInfo(context, 'Isi .env disalin');
          },
          icon: const Icon(Icons.copy_all, size: 16),
          label: const Text('Salin isi .env'),
        ),
        FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Sudah disalin')),
      ],
    );
  }
}
