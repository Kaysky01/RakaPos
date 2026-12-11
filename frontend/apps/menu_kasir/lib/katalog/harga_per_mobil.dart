import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../util/format.dart';
import 'models.dart';
import 'ui.dart';

/// Isian "harga pasaran lain per mobil": baris-baris [pilih mobil] [harga] [hapus], bisa ditambah.
/// Mobil yang bisa dipilih = mobil di daftar mobil produk (satu harga per mobil).
class DaftarHargaMobil {
  /// (mobil_id, nama tampil) unik dari daftar mobil produk.
  final List<(String, String)> pilihan;
  final List<(ValueNotifier<String?>, TextEditingController)> baris = [];

  DaftarHargaMobil(List<MobilProduk> mobil, List<HargaMobil> awal) : pilihan = _unik(mobil) {
    for (final h in awal) {
      if (h.harga > 0 && pilihan.any((p) => p.$1 == h.mobilId)) {
        baris.add((ValueNotifier(h.mobilId), ctrlAngka(h.harga, rupiah: true)));
      }
    }
  }

  static List<(String, String)> _unik(List<MobilProduk> mobil) {
    final out = <(String, String)>[];
    for (final m in mobil) {
      if (m.mobilId.isEmpty || out.any((p) => p.$1 == m.mobilId)) continue;
      out.add((m.mobilId, m.namaLayar.isEmpty ? m.nama : m.namaLayar));
    }
    return out;
  }

  Set<String> get terpakai => {
        for (final b in baris)
          if (b.$1.value != null) b.$1.value!,
      };

  bool get bisaTambah => baris.length < pilihan.length;

  void tambah() {
    final bebas = pilihan.where((p) => !terpakai.contains(p.$1)).firstOrNull;
    baris.add((ValueNotifier(bebas?.$1), ctrlAngka(0, rupiah: true)));
  }

  void hapus(int i) {
    final b = baris.removeAt(i);
    b.$1.dispose();
    b.$2.dispose();
  }

  /// Isi body 'harga_mobil' (server mengganti seluruh daftar; baris tanpa mobil/harga diabaikan).
  List<Map<String, dynamic>> get json => [
        for (final b in baris)
          if (b.$1.value != null && parseRupiah(b.$2.text) > 0)
            {'mobil_id': b.$1.value, 'harga': parseRupiah(b.$2.text)},
      ];

  void dispose() {
    for (final b in baris) {
      b.$1.dispose();
      b.$2.dispose();
    }
  }
}

class IsianHargaMobil extends StatefulWidget {
  final DaftarHargaMobil data;

  const IsianHargaMobil({super.key, required this.data});

  @override
  State<IsianHargaMobil> createState() => _IsianHargaMobilState();
}

class _IsianHargaMobilState extends State<IsianHargaMobil> {
  @override
  Widget build(BuildContext context) {
    final d = widget.data;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 4),
        const Text('Harga Pasaran per Mobil', style: TextStyle(fontSize: 13.5, color: AppColors.textSecondary)),
        const SizedBox(height: 6),
        if (d.pilihan.isEmpty)
          const TeksKecil('Produk ini belum punya daftar mobil, jadi harga per mobil belum bisa diisi.')
        else ...[
          for (final (i, b) in d.baris.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  Expanded(
                    flex: 5,
                    child: DropdownButtonFormField<String>(
                      key: ObjectKey(b),
                      initialValue: b.$1.value,
                      isExpanded: true,
                      hint: const Text('Pilih mobil'),
                      items: [
                        for (final p in d.pilihan)
                          // Mobil yang sudah dipakai baris lain tidak bisa dipilih lagi.
                          if (p.$1 == b.$1.value || !d.terpakai.contains(p.$1))
                            DropdownMenuItem(value: p.$1, child: Text(p.$2, overflow: TextOverflow.ellipsis)),
                      ],
                      onChanged: (v) => setState(() => b.$1.value = v),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(flex: 4, child: IsianAngka(controller: b.$2, rupiah: true, hint: 'Harga')),
                  IconButton(
                    tooltip: 'Hapus harga mobil ini',
                    onPressed: () => setState(() => d.hapus(i)),
                    icon: const Icon(Icons.close, size: 18, color: AppColors.textMuted),
                  ),
                ],
              ),
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: d.bisaTambah ? () => setState(d.tambah) : null,
              icon: const Icon(Icons.add, size: 18),
              label: Text(d.bisaTambah ? 'Tambah harga pasaran per mobil' : 'Semua mobil sudah diberi harga'),
            ),
          ),
        ],
      ],
    );
  }
}

/// Isian "Tambah Pasaran" (PDF hal. 31-32): harga pasaran tambahan bernama, mis. Bengkel / Grosir / Oper toko.
/// Baris: [nama] [harga] [hapus]. Server mengganti seluruh daftar; harga 0 dibuang.
class DaftarHargaLain {
  static const saran = ['Bengkel', 'Grosir', 'Oper toko'];
  static const maks = 10;

  final List<(TextEditingController, TextEditingController)> baris = [];

  DaftarHargaLain(List<HargaLain> awal) {
    for (final h in awal) {
      if (h.harga > 0) baris.add((TextEditingController(text: h.nama), ctrlAngka(h.harga, rupiah: true)));
    }
  }

  Set<String> get _namaKecil => {for (final b in baris) b.$1.text.trim().toLowerCase()};

  /// Saran nama yang belum dipakai.
  List<String> get saranBebas => [
        for (final s in saran)
          if (!_namaKecil.contains(s.toLowerCase())) s,
      ];

  bool get bisaTambah => baris.length < maks;

  void tambah([String nama = '']) => baris.add((TextEditingController(text: nama), ctrlAngka(0, rupiah: true)));

  void hapus(int i) {
    final b = baris.removeAt(i);
    b.$1.dispose();
    b.$2.dispose();
  }

  /// Pesan salah isian (null = boleh disimpan).
  String? get salah {
    final dipakai = <String>{};
    for (final b in baris) {
      final nama = b.$1.text.trim().replaceAll(RegExp(r'\s+'), ' ');
      final harga = parseRupiah(b.$2.text);
      if (nama.isEmpty) {
        if (harga > 0) return 'Nama harga tambahan belum diisi (mis. Bengkel / Grosir / Oper toko)';
        continue;
      }
      if (harga <= 0) continue;
      if (nama.length > 40) return 'Nama harga tambahan "$nama" terlalu panjang (maks 40 huruf)';
      if (!dipakai.add(nama.toLowerCase())) return 'Nama harga tambahan "$nama" dobel';
    }
    return null;
  }

  /// Isi body 'harga_lain' (urutan = urutan baris; baris tanpa nama/harga diabaikan).
  List<Map<String, dynamic>> get json => [
        for (final b in baris)
          if (b.$1.text.trim().isNotEmpty && parseRupiah(b.$2.text) > 0)
            {'nama': b.$1.text.trim().replaceAll(RegExp(r'\s+'), ' '), 'harga': parseRupiah(b.$2.text)},
      ];

  void dispose() {
    for (final b in baris) {
      b.$1.dispose();
      b.$2.dispose();
    }
  }
}

class IsianHargaLain extends StatefulWidget {
  final DaftarHargaLain data;

  const IsianHargaLain({super.key, required this.data});

  @override
  State<IsianHargaLain> createState() => _IsianHargaLainState();
}

class _IsianHargaLainState extends State<IsianHargaLain> {
  @override
  Widget build(BuildContext context) {
    final d = widget.data;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 4),
        const Text('Harga Pasaran Tambahan', style: TextStyle(fontSize: 13.5, color: AppColors.textSecondary)),
        const SizedBox(height: 6),
        for (final (i, b) in d.baris.indexed)
          Padding(
            key: ObjectKey(b),
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              children: [
                Expanded(
                  flex: 5,
                  child: TextField(
                    controller: b.$1,
                    maxLength: 40,
                    decoration: const InputDecoration(hintText: 'Nama, mis. Grosir', counterText: ''),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(flex: 4, child: IsianAngka(controller: b.$2, rupiah: true, hint: 'Harga')),
                IconButton(
                  tooltip: 'Hapus harga tambahan ini',
                  onPressed: () => setState(() => d.hapus(i)),
                  icon: const Icon(Icons.close, size: 18, color: AppColors.textMuted),
                ),
              ],
            ),
          ),
        if (d.bisaTambah)
          Wrap(
            spacing: 6,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Text('Tambah Pasaran:', style: TextStyle(fontSize: 13, color: AppColors.textMuted)),
              for (final s in d.saranBebas)
                ActionChip(
                  avatar: const Icon(Icons.add, size: 16),
                  label: Text(s),
                  visualDensity: VisualDensity.compact,
                  onPressed: () => setState(() => d.tambah(s)),
                ),
              ActionChip(
                avatar: const Icon(Icons.add, size: 16),
                label: const Text('Lainnya'),
                visualDensity: VisualDensity.compact,
                onPressed: () => setState(d.tambah),
              ),
            ],
          )
        else
          const TeksKecil('Maksimal ${DaftarHargaLain.maks} harga tambahan.'),
      ],
    );
  }
}
