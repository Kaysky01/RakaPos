import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../katalog/ui.dart';
import '../providers/auth_provider.dart';
import '../theme/app_theme.dart';
import '../util/format.dart';
import '../widgets/dialogs.dart';
import 'pengaturan_toko.dart';

/// Setting Kode (PDF hal. 54) "Pembulatan Tampilan Harga Modal": kode modal yang dilihat penjual dibulatkan ke atas
/// per rentang harga. Modal asli (untuk laba & laporan) tidak berubah.
class KartuPembulatanModal extends ConsumerStatefulWidget {
  const KartuPembulatanModal({super.key});

  @override
  ConsumerState<KartuPembulatanModal> createState() => _KartuPembulatanModalState();
}

class _Baris {
  final dari = TextEditingController();
  final sampai = TextEditingController();
  final bulat = TextEditingController();

  _Baris([Map<String, dynamic>? j]) {
    if (j == null) return;
    dari.text = angka((j['dari'] as num).toInt());
    sampai.text = angka((j['sampai'] as num).toInt());
    bulat.text = angka((j['bulat'] as num).toInt());
  }

  Map<String, int> get json =>
      {'dari': parseRupiah(dari.text), 'sampai': parseRupiah(sampai.text), 'bulat': parseRupiah(bulat.text)};

  bool get kosong => dari.text.trim().isEmpty && sampai.text.trim().isEmpty && bulat.text.trim().isEmpty;

  void dispose() {
    dari.dispose();
    sampai.dispose();
    bulat.dispose();
  }
}

class _KartuPembulatanModalState extends ConsumerState<KartuPembulatanModal> {
  final List<_Baris> _baris = [];
  bool _siap = false;
  bool _menyimpan = false;
  bool _berubah = false;

  @override
  void initState() {
    super.initState();
    _muat();
  }

  @override
  void dispose() {
    for (final b in _baris) {
      b.dispose();
    }
    super.dispose();
  }

  void _isi(Map<String, dynamic> d) {
    for (final b in _baris) {
      b.dispose();
    }
    _baris
      ..clear()
      ..addAll(
          [for (final p in (d['pembulatan_modal'] as List? ?? const [])) _pantau(_Baris(p as Map<String, dynamic>))]);
    _siap = true;
    _berubah = false;
  }

  /// Ketikan di baris mana pun menandai ada perubahan (contoh ikut dihitung ulang).
  _Baris _pantau(_Baris b) {
    for (final c in [b.dari, b.sampai, b.bulat]) {
      c.addListener(() {
        if (mounted && _siap) setState(() => _berubah = true);
      });
    }
    return b;
  }

  Future<void> _muat() async {
    try {
      final d = await ref.read(apiServiceProvider).get('/setting/kode-harga') as Map<String, dynamic>;
      if (mounted) setState(() => _isi(d));
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    }
  }

  Future<void> _simpan() async {
    setState(() => _menyimpan = true);
    try {
      final d = await ref.read(apiServiceProvider).put('/setting/pembulatan-modal', {
        'pembulatan': [for (final b in _baris.where((b) => !b.kosong)) b.json],
      }) as Map<String, dynamic>;
      if (!mounted) return;
      setState(() => _isi(d));
      tampilkanInfo(
          context, _baris.isEmpty ? 'Pembulatan tampilan modal dimatikan' : 'Pembulatan tampilan modal disimpan');
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    } finally {
      if (mounted) setState(() => _menyimpan = false);
    }
  }

  /// Sama dengan bulatkan() di server: ke atas, di luar semua rentang apa adanya.
  int _bulatkan(int n) {
    for (final b in _baris.where((b) => !b.kosong)) {
      final (dari, sampai, bulat) = (b.json['dari']!, b.json['sampai']!, b.json['bulat']!);
      if (n >= dari && n <= sampai && bulat > 0) return (n + bulat - 1) ~/ bulat * bulat;
    }
    return n;
  }

  Widget _barisIsian(int i, _Baris b) {
    Widget isian(TextEditingController c) => SizedBox(
          width: 130,
          child: IsianAngka(controller: c, rupiah: true),
        );
    const label = TextStyle(fontSize: 13.5);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          SizedBox(width: 70, child: Text('${i + 1}. Harga', style: label)),
          isian(b.dari),
          const Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: Text('sampai', style: label)),
          isian(b.sampai),
          const Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: Text('pembulatan ke', style: label)),
          isian(b.bulat),
          IconButton(
            tooltip: 'Hapus baris',
            onPressed: () => setState(() {
              _baris.removeAt(i).dispose();
              _berubah = true;
            }),
            icon: const Icon(Icons.close, size: 18, color: AppColors.textMuted),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final contoh = [12300, 47250];
    return KartuPengaturan(
      ikon: Icons.price_change_outlined,
      judul: 'Pembulatan Tampilan Harga Modal',
      keterangan: 'Kode modal di layar penjualan, Cari Item, dan Order dibulatkan ke atas supaya angka modal asli '
          'tidak mudah ditebak. Modal asli untuk laba & laporan tidak berubah. Harga di luar semua rentang tidak '
          'dibulatkan; kosongkan semua baris untuk mematikan.',
      child: !_siap
          ? const Padding(padding: EdgeInsets.all(12), child: LinearProgressIndicator())
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var i = 0; i < _baris.length; i++) _barisIsian(i, _baris[i]),
                Row(
                  children: [
                    OutlinedButton.icon(
                      onPressed: () => setState(() {
                        _baris.add(_pantau(_Baris()));
                        _berubah = true;
                      }),
                      icon: const Icon(Icons.add, size: 16),
                      label: const Text('Tambah'),
                    ),
                    const SizedBox(width: 12),
                    FilledButton.icon(
                      onPressed: _menyimpan || !_berubah ? null : _simpan,
                      icon: const Icon(Icons.save_outlined, size: 18),
                      label: Text(_berubah ? 'Simpan' : 'Tersimpan'),
                    ),
                  ],
                ),
                if (_baris.any((b) => !b.kosong)) ...[
                  const SizedBox(height: 10),
                  Text(
                    'Contoh: ${[
                      for (final n in contoh) 'modal ${rupiah(n)} tampil ${rupiah(_bulatkan(n))}'
                    ].join('  ·  ')}',
                    style: const TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
                  ),
                ],
              ],
            ),
    );
  }
}
