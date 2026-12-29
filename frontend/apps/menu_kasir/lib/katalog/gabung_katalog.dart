import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../util/format.dart';
import 'models.dart';

String _rapi(String s) => s.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();

/// Barang yang disarankan jadi tujuan: namanya rapi (tanpa spasi dobel), lalu merk & stoknya terbanyak.
KatalogRow saranTujuan(List<KatalogRow> barang) {
  int nilai(KatalogRow r) => r.nama == r.nama.trim().replaceAll(RegExp(r'\s+'), ' ') ? 1 : 0;
  return barang.reduce((a, b) {
    for (final (x, y) in [
      (nilai(a), nilai(b)),
      (a.jumlahMerk, b.jumlahMerk),
      (a.totalStok, b.totalStok),
    ]) {
      if (x != y) return x > y ? a : b;
    }
    return a;
  });
}

/// Pilih barang mana yang dipakai saat barang dobel digabung. Hasil: produk_id tujuan, null = batal.
Future<String?> dialogGabung(BuildContext context, List<KatalogRow> barang) =>
    showDialog<String>(context: context, builder: (_) => _DialogGabung(barang: barang));

class _DialogGabung extends StatefulWidget {
  final List<KatalogRow> barang;

  const _DialogGabung({required this.barang});

  @override
  State<_DialogGabung> createState() => _DialogGabungState();
}

class _DialogGabungState extends State<_DialogGabung> {
  late String _tujuan = saranTujuan(widget.barang).produkId;

  @override
  Widget build(BuildContext context) {
    final barang = widget.barang;
    final namaBeda = barang.map((r) => _rapi(r.nama)).toSet().length > 1;
    final mobilBeda = barang.map((r) => _rapi(r.mobil)).toSet().length > 1;
    final total = barang.fold(0, (n, r) => n + r.totalStok);
    return AlertDialog(
      title: Text('Gabungkan ${barang.length} barang jadi satu?',
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
      content: SizedBox(
        width: 620,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Pilih barang yang dipakai. Barang lainnya masuk ke sini, lalu hilang dari katalog.'),
            const SizedBox(height: 12),
            Flexible(
              child: SingleChildScrollView(
                child: Column(children: [for (final r in barang) _pilihan(r)]),
              ),
            ),
            if (namaBeda || mobilBeda) ...[
              const SizedBox(height: 4),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFFEF3C7),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '${[if (namaBeda) 'Nama', if (mobilBeda) 'Mobil'].join(' dan ')} barang ini berbeda. '
                  'Pastikan memang barang yang sama.',
                  style: const TextStyle(color: Color(0xFF92400E), fontWeight: FontWeight.w600),
                ),
              ),
            ],
            const SizedBox(height: 12),
            Text('Stok setelah digabung: ${angka(total)} (${barang.map((r) => angka(r.totalStok)).join(' + ')})',
                style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            const Text(
              'Merk yang sama jadi satu. Barcode yang sudah ditempel tetap bisa di-scan. Nama, mobil, dan harga mengikuti '
              'barang yang dipilih. Tidak bisa dibatalkan.',
              style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Batal')),
        FilledButton(onPressed: () => Navigator.pop(context, _tujuan), child: const Text('Ya, Gabungkan')),
      ],
    );
  }

  Widget _pilihan(KatalogRow r) {
    final aktif = r.produkId == _tujuan;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        onTap: () => setState(() => _tujuan = r.produkId),
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: aktif ? AppColors.accentLight : null,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: aktif ? AppColors.accent : AppColors.border),
          ),
          child: Row(
            children: [
              Icon(aktif ? Icons.radio_button_checked : Icons.radio_button_off,
                  size: 20, color: aktif ? AppColors.accent : AppColors.textSecondary),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(r.nama, style: const TextStyle(fontWeight: FontWeight.w600)),
                    Text(r.mobil.isEmpty ? 'Tanpa mobil' : r.mobil,
                        style: const TextStyle(fontSize: 13, color: AppColors.textSecondary)),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Text('${r.jumlahMerk} merk · stok ${angka(r.totalStok)}', style: const TextStyle(fontSize: 13)),
            ],
          ),
        ),
      ),
    );
  }
}
