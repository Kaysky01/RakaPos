import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/auth_provider.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/dialogs.dart';

/// Toko yang bisa diberi akses di dialog ini.
class _Toko {
  final String id, nama, tipe, kelompok;
  final bool aktif;

  const _Toko(this.id, this.nama, this.tipe, this.kelompok, {this.aktif = true});
}

/// Atur toko & panel satu akun. Pemilik: semua toko; admin toko: hanya toko yang sedang dibuka
/// dan hanya panel yang ia punya sendiri (dicek juga di server).
Future<bool> dialogAturAkses(BuildContext context, {required String akunId, required String nama}) async =>
    await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _DialogAkses(akunId: akunId, nama: nama),
    ) ??
    false;

class _DialogAkses extends ConsumerStatefulWidget {
  final String akunId;
  final String nama;

  const _DialogAkses({required this.akunId, required this.nama});

  @override
  ConsumerState<_DialogAkses> createState() => _DialogAksesState();
}

class _DialogAksesState extends ConsumerState<_DialogAkses> {
  List<(String, String)> _panel = const []; // (kode, nama)
  Map<String, List<String>> _template = const {};
  List<_Toko> _toko = const [];
  final Map<String, Set<String>> _pilih = {}; // store id -> panel
  bool _targetPemilik = false;
  bool _loading = true;
  bool _simpan = false;
  String? _pesan;

  ApiService get _api => ref.read(apiServiceProvider);
  UserResponse? get _saya => ref.read(authProvider).user;

  @override
  void initState() {
    super.initState();
    _muat();
  }

  Future<void> _muat() async {
    try {
      final saya = _saya!;
      final hasil = await Future.wait([
        _api.get('/auth/panel'),
        _api.get('/akun/${widget.akunId}/akses'),
        if (saya.pemilik) _api.get('/kelola-toko'),
      ]);
      final p = hasil[0] as Map<String, dynamic>;
      final a = hasil[1] as Map<String, dynamic>;
      _panel = [
        for (final x in p['panel'] as List) ((x as Map)['kode'] as String, x['nama'] as String),
      ];
      _template = {
        for (final e in (p['template'] as Map).entries) e.key as String: [for (final k in e.value as List) k as String],
      };
      _targetPemilik = a['pemilik'] as bool? ?? false;
      for (final t in a['akses'] as List) {
        final m = t as Map<String, dynamic>;
        _pilih[m['id'] as String] = {for (final k in m['panel'] as List) k as String};
      }
      _toko = saya.pemilik
          ? [
              for (final t in hasil[2] as List)
                _Toko(t['id'] as String, t['nama'] as String, t['tipe'] as String, t['kelompok_nama'] as String? ?? '',
                    aktif: t['aktif'] as bool? ?? true),
            ]
          : [_Toko(saya.storeId, saya.tokoNama, saya.tipeToko, '')];
    } catch (e) {
      _pesan = e.toString();
    }
    if (mounted) setState(() => _loading = false);
  }

  /// Panel yang boleh dicentang: pemilik semua, admin toko hanya panel miliknya.
  bool _bolehBeri(String panel) => _saya!.punya(panel);

  Future<void> _kirim() async {
    setState(() {
      _simpan = true;
      _pesan = null;
    });
    try {
      await _api.put('/akun/${widget.akunId}/akses', {
        'akses': [
          for (final t in _toko)
            if ((_pilih[t.id] ?? const {}).isNotEmpty) {'store_id': t.id, 'panel': _pilih[t.id]!.toList()},
        ],
      });
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _pesan = e.message);
    } finally {
      if (mounted) setState(() => _simpan = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return FormDialog(
      judul: 'Akses ${widget.nama}',
      labelAksi: 'Simpan Akses',
      loading: _simpan,
      onAksi: _loading || _targetPemilik ? null : _kirim,
      lebar: 760,
      child: _loading
          ? const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()))
          : _targetPemilik
              ? const Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: Text('Akun ini pemilik: selalu bisa membuka semua toko dan semua panel.'),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_pesan != null)
                      Container(
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(color: AppColors.errorLight, borderRadius: BorderRadius.circular(8)),
                        child: Text(_pesan!, style: const TextStyle(color: AppColors.error, fontSize: 13)),
                      ),
                    const Text(
                      'Centang panel yang boleh dibuka di tiap toko. Toko tanpa centang = tidak bisa dibuka. '
                      'Perubahan langsung berlaku, termasuk untuk yang sedang login.',
                      style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
                    ),
                    const SizedBox(height: 12),
                    ConstrainedBox(
                      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.6),
                      child: ListView(
                        shrinkWrap: true,
                        children: [for (final t in _toko) _kartuToko(t)],
                      ),
                    ),
                  ],
                ),
    );
  }

  Widget _kartuToko(_Toko t) {
    final dipilih = _pilih.putIfAbsent(t.id, () => <String>{});
    final ada = dipilih.isNotEmpty;
    Widget template(String label, String peran) {
      final isi = _template[peran] ?? const [];
      final boleh = isi.every(_bolehBeri);
      return TextButton(
        style: TextButton.styleFrom(
            visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 8)),
        onPressed: boleh
            ? () => setState(() => dipilih
              ..clear()
              ..addAll(isi))
            : null,
        child: Text(label),
      );
    }

    return Container(
      margin: EdgeInsets.only(bottom: 10, left: t.tipe == 'cabang' ? 20 : 0),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
      decoration: BoxDecoration(
        color: ada ? AppColors.surface : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: ada ? AppColors.accent.withValues(alpha: 0.4) : AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(t.tipe == 'cabang' ? Icons.subdirectory_arrow_right : Icons.storefront,
                  size: 17, color: AppColors.accent),
              const SizedBox(width: 8),
              Flexible(
                child: Text(t.nama,
                    overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
              ),
              const SizedBox(width: 6),
              Text(
                [
                  t.tipe == 'cabang' ? 'Cabang' : 'Pusat',
                  if (t.kelompok.isNotEmpty) t.kelompok,
                  if (!t.aktif) 'nonaktif'
                ].join(' · '),
                style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
              ),
              const Spacer(),
              const Text('Template:', style: TextStyle(fontSize: 12, color: AppColors.textSecondary)),
              template('Admin', 'admin'),
              template('Kasir', 'kasir'),
              template('Penjualan', 'penjualan'),
              TextButton(
                style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    foregroundColor: AppColors.error,
                    padding: const EdgeInsets.symmetric(horizontal: 8)),
                onPressed: ada ? () => setState(dipilih.clear) : null,
                child: const Text('Cabut'),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final (kode, nama) in _panel)
                FilterChip(
                  label: Text(nama, style: const TextStyle(fontSize: 12.5)),
                  selected: dipilih.contains(kode),
                  visualDensity: VisualDensity.compact,
                  onSelected:
                      _bolehBeri(kode) ? (v) => setState(() => v ? dipilih.add(kode) : dipilih.remove(kode)) : null,
                ),
            ],
          ),
        ],
      ),
    );
  }
}
