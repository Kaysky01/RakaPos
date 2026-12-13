import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../util/format.dart';
import 'ui.dart';

/// Pembulatan Tampilan Harga Modal (PDF hal. 54), diatur di popup Setting Harga Modal: kode modal yang dilihat
/// penjual dibulatkan ke atas per rentang harga. Modal asli (untuk laba & laporan) tidak berubah.
class DaftarPembulatan {
  final List<(TextEditingController, TextEditingController, TextEditingController)> baris = [];

  void isi(List? data) {
    dispose();
    baris.clear();
    for (final p in data ?? const []) {
      final j = p as Map<String, dynamic>;
      baris.add(_baru(j['dari'], j['sampai'], j['bulat']));
    }
  }

  (TextEditingController, TextEditingController, TextEditingController) _baru([Object? a, Object? b, Object? c]) {
    TextEditingController t(Object? v) => TextEditingController(text: v == null ? '' : angka((v as num).toInt()));
    return (t(a), t(b), t(c));
  }

  void tambah() => baris.add(_baru());

  void hapus(int i) {
    final b = baris.removeAt(i);
    for (final c in [b.$1, b.$2, b.$3]) {
      c.dispose();
    }
  }

  static bool _kosong((TextEditingController, TextEditingController, TextEditingController) b) =>
      [b.$1, b.$2, b.$3].every((c) => c.text.trim().isEmpty);

  /// Baris kosong diabaikan; daftar kosong = pembulatan dimatikan.
  List<Map<String, int>> get json => [
        for (final b in baris.where((b) => !_kosong(b)))
          {'dari': parseRupiah(b.$1.text), 'sampai': parseRupiah(b.$2.text), 'bulat': parseRupiah(b.$3.text)},
      ];

  /// Sama dengan bulatkan() di server: ke atas; celah antar rentang ikut rentang di bawahnya;
  /// di bawah rentang pertama / di atas rentang terakhir apa adanya.
  int bulatkan(int n) {
    Map<String, int>? pakai;
    var atas = -1;
    for (final b in json) {
      if (b['bulat']! <= 0) continue;
      if (b['dari']! <= n && (pakai == null || b['dari']! > pakai['dari']!)) pakai = b;
      if (b['sampai']! > atas) atas = b['sampai']!;
    }
    if (pakai == null || n > atas) return n;
    final bulat = pakai['bulat']!;
    return (n + bulat - 1) ~/ bulat * bulat;
  }

  void dispose() {
    for (final b in baris) {
      for (final c in [b.$1, b.$2, b.$3]) {
        c.dispose();
      }
    }
  }
}

class IsianPembulatanModal extends StatefulWidget {
  final DaftarPembulatan data;

  const IsianPembulatanModal({super.key, required this.data});

  @override
  State<IsianPembulatanModal> createState() => _IsianPembulatanModalState();
}

class _IsianPembulatanModalState extends State<IsianPembulatanModal> {
  @override
  Widget build(BuildContext context) {
    final d = widget.data;
    const label = TextStyle(fontSize: 13.5);
    Widget isian(TextEditingController c) => SizedBox(
          width: 130,
          child: IsianAngka(controller: c, rupiah: true, onChanged: (_) => setState(() {})),
        );
    const contoh = [12300, 47250];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Pembulatan Tampilan Harga Modal', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5)),
        const SizedBox(height: 4),
        const TeksKecil(
            'Kode modal di layar penjualan, Cari Item, dan Order dibulatkan ke atas supaya angka modal asli '
            'tidak mudah ditebak. Modal asli untuk laba & laporan tidak berubah. Harga di luar semua rentang tidak '
            'dibulatkan; kosongkan semua baris untuk mematikan.'),
        const SizedBox(height: 10),
        for (var i = 0; i < d.baris.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              children: [
                SizedBox(width: 70, child: Text('${i + 1}. Harga', style: label)),
                isian(d.baris[i].$1),
                const Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: Text('sampai', style: label)),
                isian(d.baris[i].$2),
                const Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: Text('pembulatan ke', style: label)),
                isian(d.baris[i].$3),
                IconButton(
                  tooltip: 'Hapus baris',
                  onPressed: () => setState(() => d.hapus(i)),
                  icon: const Icon(Icons.close, size: 18, color: AppColors.textMuted),
                ),
              ],
            ),
          ),
        OutlinedButton.icon(
          onPressed: () => setState(d.tambah),
          icon: const Icon(Icons.add, size: 16),
          label: const Text('Tambah'),
        ),
        if (d.json.isNotEmpty) ...[
          const SizedBox(height: 8),
          TeksKecil('Contoh: ${[
            for (final n in contoh) 'modal ${rupiah(n)} tampil ${rupiah(d.bulatkan(n))}'
          ].join('  ·  ')}'),
        ],
      ],
    );
  }
}
