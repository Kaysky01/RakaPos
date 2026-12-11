import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../util/format.dart';
import '../widgets/app_table.dart';

/// Bagian bersama menu Laporan dan Pembukuan.

const angkaStyle = TextStyle(fontSize: 13, fontFeatures: [FontFeature.tabularFigures()]);

int nInt(Object? v) => (v as num?)?.toInt() ?? 0;

List<Map<String, dynamic>> daftar(Object? v) => [for (final e in (v as List? ?? const [])) e as Map<String, dynamic>];

const _labelMetode = {'cash': 'Cash', 'transfer': 'Transfer', 'bon': 'Bon'};
String labelMetode(Object? m) => _labelMetode[m] ?? '$m';

const _labelJenis = {'harian': 'Uang Harian', 'bon': 'Bon/Hutang', 'gaji': 'Ambil Gaji Bulanan'};
String labelJenis(Object? j) => _labelJenis[j] ?? '$j';

/// Rupiah yang boleh minus: "-Rp 1.000".
String rupiahTanda(int n) => n < 0 ? '-${rupiah(-n)}' : rupiah(n);

/// Nominal per cara bayar dari API (cash / transfer / bon / total).
/// Kategori penarikan saldo: ke pemilik atau ke toko pusat (masuk kas toko pusat setelah dikonfirmasi).
String kategoriPenarikan(Map<String, dynamic> p) =>
    p['tujuan'] == 'toko' ? 'Ke Toko Pusat${p['ke_toko'] == null ? '' : ' (${p['ke_toko']})'}' : 'Ke Pemilik';

class Kanal {
  final int cash;
  final int transfer;
  final int bon;
  final int total;

  const Kanal(this.cash, this.transfer, this.bon, this.total);

  factory Kanal.dari(Object? j) {
    final m = j as Map<String, dynamic>? ?? const {};
    return Kanal(nInt(m['cash']), nInt(m['transfer']), nInt(m['bon']), nInt(m['total']));
  }
}

/// Judul kecil di atas panel.
class JudulSeksi extends StatelessWidget {
  final String teks;
  final Widget? aksi;

  const JudulSeksi(this.teks, {super.key, this.aksi});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(
          children: [
            Text(teks,
                style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: AppColors.textPrimary)),
            if (aksi != null) ...[const SizedBox(width: 12), aksi!],
          ],
        ),
      );
}

/// Baris "Label : Nilai" di kartu ringkasan.
class BarisAngka extends StatelessWidget {
  final String label;
  final String nilai;
  final bool tebal;
  final Color? warna;

  const BarisAngka(this.label, this.nilai, {super.key, this.tebal = false, this.warna});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          children: [
            Expanded(child: Text(label, style: const TextStyle(fontSize: 13.5, color: AppColors.textSecondary))),
            Text(
              nilai,
              style: angkaStyle.copyWith(
                fontSize: tebal ? 15 : 14,
                fontWeight: tebal ? FontWeight.w700 : FontWeight.w500,
                color: warna ?? AppColors.textPrimary,
              ),
            ),
          ],
        ),
      );
}

/// Garis jumlah (seperti coretan "+/-" di PDF) sebelum baris total.
class GarisTotal extends StatelessWidget {
  const GarisTotal({super.key});

  @override
  Widget build(BuildContext context) => const Padding(
        padding: EdgeInsets.symmetric(vertical: 4),
        child: Divider(height: 1, color: AppColors.border),
      );
}

/// Kartu putih berjudul berisi baris angka.
class KartuAngka extends StatelessWidget {
  final String judul;
  final List<Widget> isi;
  final Widget? bawah;

  const KartuAngka({super.key, required this.judul, required this.isi, this.bawah});

  @override
  Widget build(BuildContext context) => Panel(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(judul,
                style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: AppColors.textPrimary)),
            const SizedBox(height: 8),
            ...isi,
            if (bawah != null) ...[const SizedBox(height: 10), bawah!],
          ],
        ),
      );
}

/// Tabel ringkas di dalam panel, dengan baris "Total" di bawahnya.
class TabelTotal<T> extends StatelessWidget {
  final List<Kolom> kolom;
  final List<T> rows;
  final List<Widget> Function(T row, int index) sel;
  final String kosong;
  final String? total;
  final void Function(T row)? onTapRow;

  const TabelTotal({
    super.key,
    required this.kolom,
    required this.rows,
    required this.sel,
    this.kosong = 'Belum ada data',
    this.total,
    this.onTapRow,
  });

  @override
  Widget build(BuildContext context) => Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AppTable<T>(
              kolom: kolom,
              rows: rows,
              sel: sel,
              kosong: kosong,
              shrinkWrap: true,
              onTapRow: onTapRow == null ? null : (r, _) => onTapRow!(r),
            ),
            if (total != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                child: Row(
                  children: [
                    const Text('Total', style: TextStyle(fontSize: 13, color: AppColors.textSecondary)),
                    const SizedBox(width: 12),
                    Text(total!, style: angkaStyle.copyWith(fontSize: 14, fontWeight: FontWeight.w700)),
                  ],
                ),
              ),
          ],
        ),
      );
}

/// Pemberitahuan hijau (PDF: kotak "(Notifikasi)").
class Notifikasi extends StatelessWidget {
  final String teks;
  final String? labelAksi;
  final VoidCallback? onAksi;

  const Notifikasi({super.key, required this.teks, this.labelAksi, this.onAksi});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: AppColors.successLight,
          border: Border.all(color: const Color(0xFF86EFAC)),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            const Icon(Icons.notifications_active_outlined, size: 18, color: AppColors.success),
            const SizedBox(width: 10),
            Expanded(child: Text(teks, style: const TextStyle(fontSize: 13.5, color: Color(0xFF14532D)))),
            if (labelAksi != null) ...[
              const SizedBox(width: 12),
              FilledButton(
                onPressed: onAksi,
                style: FilledButton.styleFrom(backgroundColor: AppColors.success, visualDensity: VisualDensity.compact),
                child: Text(labelAksi!),
              ),
            ],
          ],
        ),
      );
}

/// Pilihan Cash / Transfer.
class PilihMetode extends StatelessWidget {
  final String nilai;
  final ValueChanged<String> onChanged;

  const PilihMetode({super.key, required this.nilai, required this.onChanged});

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.centerLeft,
        child: SegmentedButton<String>(
          showSelectedIcon: false,
          style: const ButtonStyle(visualDensity: VisualDensity.compact),
          segments: const [
            ButtonSegment(value: 'cash', label: Text('Cash')),
            ButtonSegment(value: 'transfer', label: Text('Transfer')),
          ],
          selected: {nilai},
          onSelectionChanged: (s) => onChanged(s.first),
        ),
      );
}

/// Tombol hapus kecil di kolom aksi tabel.
class TombolHapus extends StatelessWidget {
  final VoidCallback onTap;

  const TombolHapus({super.key, required this.onTap});

  @override
  Widget build(BuildContext context) => TombolAksi(onHapus: onTap, kecil: true);
}

/// Teks angka rata kanan untuk sel tabel.
Widget selAngka(String teks, {bool tebal = false, Color? warna}) => Text(
      teks,
      textAlign: TextAlign.right,
      style: angkaStyle.copyWith(
          fontWeight: tebal ? FontWeight.w600 : FontWeight.w400, color: warna ?? AppColors.textPrimary),
    );
