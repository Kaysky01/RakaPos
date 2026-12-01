import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../util/cetak.dart';
import '../util/perangkat.dart';
import '../widgets/dialogs.dart';
import '../widgets/page_header.dart';
import 'kalibrasi_label.dart';
import 'pengaturan_toko.dart';

/// Setting Print: printer nota (struk 80 mm) dan printer + kalibrasi stiker barcode. Semua pengaturan disimpan
/// di komputer ini karena tiap komputer bisa tersambung ke printer yang berbeda.
class SettingPrintScreen extends StatelessWidget {
  const SettingPrintScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: const [
        PageHeader(title: 'Setting Print'),
        SizedBox(height: 16),
        _KartuPrinterNota(),
        SizedBox(height: 16),
        KartuKalibrasiLabel(),
      ],
    );
  }
}

class _KartuPrinterNota extends ConsumerStatefulWidget {
  const _KartuPrinterNota();

  @override
  ConsumerState<_KartuPrinterNota> createState() => _KartuPrinterNotaState();
}

class _KartuPrinterNotaState extends ConsumerState<_KartuPrinterNota> {
  List<String>? _daftar;
  String? _printer;
  bool _sibuk = false;

  @override
  void initState() {
    super.initState();
    _muat();
  }

  Future<void> _muat() async {
    final p = await Perangkat.printerNota();
    List<String> daftar = const [];
    try {
      daftar = await daftarPrinter();
    } catch (_) {}
    if (mounted) {
      setState(() {
        _printer = p;
        _daftar = daftar;
      });
    }
  }

  Future<void> _pilih(String? p) async {
    final nama = p == null || p.isEmpty ? null : p;
    await Perangkat.setPrinterNota(nama);
    if (!mounted) return;
    setState(() => _printer = nama);
    tampilkanInfo(context, nama == null ? 'Printer nota: tanya setiap cetak' : 'Printer nota: $nama');
  }

  Future<void> _tes() async {
    setState(() => _sibuk = true);
    try {
      final toko = await ref.read(tokoProvider.future).catchError((_) => const Toko(nama: 'Toko'));
      final sekarang = DateTime.now().toIso8601String();
      await cetakNota({
        'no_nota': 'TES',
        'waktu': sekarang,
        'kasir': 'Tes',
        'customer': 'Reguler',
        'metode': 'cash',
        'items': [
          {'nama': 'Kampas Rem Depan', 'merk': 'Aspira', 'barcode': 'KY4H4J8', 'qty': 2, 'harga_satuan': 75000, 'total': 150000},
          {'nama': 'Busi', 'merk': 'NGK', 'barcode': 'BS1N2K3', 'qty': 1, 'harga_satuan': 25000, 'total': 25000},
        ],
        'subtotal': 175000,
        'total': 175000,
        'bayar': 200000,
        'kembalian': 25000,
        'keterangan': 'Cetak tes printer nota',
      }, toko);
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    } finally {
      if (mounted) setState(() => _sibuk = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final daftar = _daftar;
    return KartuPengaturan(
      ikon: Icons.receipt_long_outlined,
      judul: 'Printer Nota',
      keterangan: 'Printer struk 80 mm untuk nota penjualan di komputer ini. '
          'Pilih "Tanya setiap cetak" kalau ingin memilih printer tiap kali mencetak.',
      child: daftar == null
          ? const Padding(padding: EdgeInsets.all(12), child: LinearProgressIndicator())
          : Wrap(
              spacing: 12,
              runSpacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                  width: 430,
                  child: DropdownButtonFormField<String>(
                    initialValue: daftar.contains(_printer) ? _printer : '',
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Printer nota', isDense: true),
                    items: [
                      const DropdownMenuItem(value: '', child: Text('Tanya setiap cetak')),
                      for (final p in daftar) DropdownMenuItem(value: p, child: Text(p)),
                    ],
                    onChanged: _pilih,
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: _sibuk ? null : _tes,
                  icon: const Icon(Icons.print_outlined, size: 18),
                  label: const Text('Cetak Tes Nota'),
                ),
              ],
            ),
    );
  }
}
