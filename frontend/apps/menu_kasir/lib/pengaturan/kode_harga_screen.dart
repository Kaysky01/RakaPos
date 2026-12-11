import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/auth_provider.dart';
import '../theme/app_theme.dart';
import '../widgets/dialogs.dart';
import '../widgets/page_header.dart';
import 'pengaturan_toko.dart';

/// Angka yang punya huruf pengganti, urut seperti di Setting Kode.
const _kunci = ['1', '2', '3', '4', '5', '6', '7', '8', '9', '0', '00', '000'];

/// Isian awal kalau belum pernah diatur (contoh owner).
const _bawaan = {
  '1': 'A', '2': 'B', '3': 'C', '4': 'D', '5': 'E', '6': 'F', '7': 'G', '8': 'H', '9': 'I', //
  '0': 'L', '00': 'U', '000': 'M',
};

/// Sama dengan EncodeKode di server: digit depan → huruf, lalu "000" per tiga nol, lalu "00"/"0".
String _encode(int n, Map<String, String> peta) {
  if (n <= 0) return peta['0'] ?? '';
  final s = '$n';
  final depan = s.replaceFirst(RegExp(r'0+$'), '');
  final nol = s.length - depan.length;
  final b = StringBuffer();
  for (final d in depan.split('')) {
    b.write(peta[d] ?? '?');
  }
  for (var i = 0; i < nol ~/ 3; i++) {
    b.write(peta['000'] ?? '?');
  }
  if (nol % 3 == 2) b.write(peta['00'] ?? '?');
  if (nol % 3 == 1) b.write(peta['0'] ?? '?');
  return b.toString();
}

/// Huruf acak (dari huruf yang tidak dipakai peta) diselipkan di posisi acak.
String _sisipAcak(String kode, Map<String, String> peta, int jumlah, Random rng) {
  final dipakai = peta.values.join().toUpperCase();
  final bebas = [for (var c = 65; c <= 90; c++) String.fromCharCode(c)].where((h) => !dipakai.contains(h)).toList();
  if (jumlah <= 0 || bebas.isEmpty || kode.isEmpty) return kode;
  final out = kode.split('');
  for (var i = 0; i < jumlah; i++) {
    out.insert(rng.nextInt(out.length + 1), bebas[rng.nextInt(bebas.length)]);
  }
  return out.join();
}

/// Setting Kode (PDF hal. 47): huruf pengganti angka untuk menyamarkan harga modal dan harga pasaran.
/// Kode modal diberi huruf acak di posisi acak supaya tidak mudah terbaca, mis. 125000 → ABEM → PABQEMY.
class SettingKodeScreen extends ConsumerStatefulWidget {
  const SettingKodeScreen({super.key});

  @override
  ConsumerState<SettingKodeScreen> createState() => _SettingKodeScreenState();
}

class _SettingKodeScreenState extends ConsumerState<SettingKodeScreen> {
  final Map<String, TextEditingController> _modal = {for (final k in _kunci) k: TextEditingController()};
  final Map<String, TextEditingController> _pasaran = {for (final k in _kunci) k: TextEditingController()};
  final _contoh = TextEditingController(text: '125000');
  int _acak = 3;
  int _maksAcak = 5;
  int _seed = 1;
  bool _siap = false;
  bool _menyimpan = false;
  bool _berubah = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _muat();
  }

  @override
  void dispose() {
    for (final c in [..._modal.values, ..._pasaran.values, _contoh]) {
      c.dispose();
    }
    super.dispose();
  }

  void _isi(Map<String, TextEditingController> ctrl, Object? data) {
    final m = (data as Map?)?.cast<String, dynamic>() ?? const {};
    for (final k in _kunci) {
      ctrl[k]!.text = (m[k] as String?)?.isNotEmpty == true ? m[k] as String : _bawaan[k]!;
    }
  }

  Future<void> _muat() async {
    try {
      final d = await ref.read(apiServiceProvider).get('/setting/kode-harga') as Map<String, dynamic>;
      if (!mounted) return;
      setState(() {
        _isi(_modal, d['modal']);
        _isi(_pasaran, d['pasaran']);
        _acak = (d['acak_modal'] as num?)?.toInt() ?? 3;
        _maksAcak = (d['maks_acak'] as num?)?.toInt() ?? 5;
        _siap = true;
        _berubah = false;
      });
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Map<String, String> _peta(Map<String, TextEditingController> c) =>
      {for (final k in _kunci) k: c[k]!.text.trim().toUpperCase()};

  Future<void> _simpan() async {
    setState(() => _menyimpan = true);
    try {
      await ref.read(apiServiceProvider).put('/setting/kode-harga', {
        'modal': _peta(_modal),
        'pasaran': _peta(_pasaran),
        'acak_modal': _acak,
      });
      if (!mounted) return;
      setState(() => _berubah = false);
      tampilkanInfo(context, 'Setting kode disimpan');
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    } finally {
      if (mounted) setState(() => _menyimpan = false);
    }
  }

  /// Huruf yang dipakai lebih dari sekali di satu jenis kode (tidak boleh, kode jadi tidak bisa dibaca).
  Set<String> _kembar(Map<String, TextEditingController> c) {
    final hitung = <String, int>{};
    for (final v in _peta(c).values.where((v) => v.isNotEmpty)) {
      hitung[v] = (hitung[v] ?? 0) + 1;
    }
    return {
      for (final e in hitung.entries)
        if (e.value > 1) e.key
    };
  }

  Widget _grid(Map<String, TextEditingController> ctrl) {
    final kembar = _kembar(ctrl);
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      children: [
        for (final k in _kunci)
          SizedBox(
            width: 92,
            child: Row(
              children: [
                SizedBox(
                  width: 38,
                  child: Text(k,
                      textAlign: TextAlign.right, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                ),
                const Padding(padding: EdgeInsets.symmetric(horizontal: 6), child: Text('=')),
                Expanded(
                  child: TextField(
                    controller: ctrl[k],
                    textAlign: TextAlign.center,
                    maxLength: 1,
                    textCapitalization: TextCapitalization.characters,
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp('[a-zA-Z]')),
                      TextInputFormatter.withFunction((_, v) => v.copyWith(text: v.text.toUpperCase())),
                    ],
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: kembar.contains(ctrl[k]!.text.toUpperCase()) ? AppColors.error : AppColors.textPrimary,
                    ),
                    decoration: const InputDecoration(
                        counterText: '', isDense: true, contentPadding: EdgeInsets.symmetric(vertical: 8)),
                    onChanged: (_) => setState(() => _berubah = true),
                  ),
                ),
              ],
            ),
          ),
        if (kembar.isNotEmpty)
          SizedBox(
            width: double.infinity,
            child: Text('Huruf ${kembar.join(', ')} dipakai lebih dari sekali',
                style: const TextStyle(color: AppColors.error, fontSize: 12.5)),
          ),
      ],
    );
  }

  Widget _barisContoh(String label, String kode, {bool tebal = false}) => Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Row(
          children: [
            SizedBox(
                width: 150, child: Text(label, style: const TextStyle(fontSize: 13, color: AppColors.textSecondary))),
            Text(kode.isEmpty ? '-' : kode,
                style: TextStyle(
                    fontSize: 16,
                    letterSpacing: 2,
                    fontFamily: 'Consolas',
                    fontWeight: tebal ? FontWeight.w700 : FontWeight.w500)),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    if (_error != null) return Center(child: TextButton(onPressed: _muat, child: Text('$_error  ·  Coba lagi')));
    if (!_siap) return const Center(child: CircularProgressIndicator());

    final n = int.tryParse(_contoh.text.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
    final petaModal = _peta(_modal);
    final dasarModal = _encode(n, petaModal);

    final modal = KartuPengaturan(
      ikon: Icons.lock_outline,
      judul: 'Kode Harga Modal',
      keterangan:
          'Huruf pengganti angka untuk harga modal. Ditambah huruf acak di posisi acak supaya tidak mudah terbaca.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _grid(_modal),
          const SizedBox(height: 16),
          Row(
            children: [
              const Text('Jumlah kode acak', style: TextStyle(fontSize: 13.5)),
              const SizedBox(width: 12),
              IconButton.outlined(
                onPressed: _acak > 0 ? () => setState(() => [_acak--, _berubah = true]) : null,
                icon: const Icon(Icons.remove, size: 16),
                visualDensity: VisualDensity.compact,
              ),
              SizedBox(
                  width: 36,
                  child:
                      Text('$_acak', textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700))),
              IconButton.outlined(
                onPressed: _acak < _maksAcak ? () => setState(() => [_acak++, _berubah = true]) : null,
                icon: const Icon(Icons.add, size: 16),
                visualDensity: VisualDensity.compact,
              ),
              const SizedBox(width: 8),
              const Text('huruf', style: TextStyle(fontSize: 13.5)),
            ],
          ),
          const SizedBox(height: 4),
          const Text(
            'Huruf acak diambil dari huruf yang tidak dipakai di atas, posisinya acak (depan / tengah / belakang). '
            'Satu batch stok selalu menampilkan kode yang sama.',
            style: TextStyle(fontSize: 12, color: AppColors.textMuted),
          ),
        ],
      ),
    );

    final pasaran = KartuPengaturan(
      ikon: Icons.sell_outlined,
      judul: 'Kode Harga Pasaran',
      keterangan: 'Huruf pengganti angka untuk harga pasaran. Bisa berbeda dari kode modal.',
      child: _grid(_pasaran),
    );

    final contoh = KartuPengaturan(
      ikon: Icons.visibility_outlined,
      judul: 'Contoh',
      keterangan: 'Ketik harga untuk melihat kodenya',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 200,
            child: TextField(
              controller: _contoh,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: const InputDecoration(prefixText: 'Rp ', isDense: true),
              onChanged: (_) => setState(() {}),
            ),
          ),
          const SizedBox(height: 8),
          _barisContoh('Kode modal (asli)', dasarModal),
          Row(
            children: [
              Expanded(
                  child: _barisContoh('Kode modal + acak', _sisipAcak(dasarModal, petaModal, _acak, Random(_seed + n)),
                      tebal: true)),
              TextButton.icon(
                onPressed: () => setState(() => _seed++),
                icon: const Icon(Icons.shuffle, size: 16),
                label: const Text('Acak lagi'),
              ),
            ],
          ),
          _barisContoh('Kode pasaran', _encode(n, _peta(_pasaran)), tebal: true),
        ],
      ),
    );

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        PageHeader(
          title: 'Setting Kode',
          action: FilledButton.icon(
            onPressed: _menyimpan || !_berubah ? null : _simpan,
            icon: const Icon(Icons.save_outlined, size: 18),
            label: Text(_berubah ? 'Simpan' : 'Tersimpan'),
          ),
        ),
        const SizedBox(height: 16),
        LayoutBuilder(
          builder: (context, c) => c.maxWidth >= 1100
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: modal),
                    const SizedBox(width: 16),
                    Expanded(child: pasaran),
                  ],
                )
              : Column(children: [modal, const SizedBox(height: 16), pasaran]),
        ),
        const SizedBox(height: 16),
        contoh,
      ],
    );
  }
}
