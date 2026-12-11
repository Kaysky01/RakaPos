import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:printing/printing.dart';

import '../tampilan/logo.dart';
import '../theme/app_theme.dart';
import '../util/cetak.dart';
import '../util/laci.dart';
import '../util/perangkat.dart';
import '../widgets/dialogs.dart';
import '../widgets/page_header.dart';
import 'kalibrasi_label.dart';
import 'pengaturan_toko.dart';

/// Setting Print: printer + setelan nota (struk) dan printer + setingan stiker barcode. Semua pengaturan disimpan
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
        KartuPrinterNota(),
        SizedBox(height: 16),
        KartuKalibrasiLabel(),
      ],
    );
  }
}

/// Popup setelan printer nota untuk aplikasi Kasir & Penjualan (setelan tersimpan per aplikasi di komputer itu).
Future<void> dialogSettingNota(BuildContext context) => showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        insetPadding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 8, 0),
                child: Row(
                  children: [
                    const Expanded(
                        child:
                            Text('Setting Printer Nota', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700))),
                    IconButton(onPressed: () => Navigator.pop(ctx), icon: const Icon(Icons.close)),
                  ],
                ),
              ),
              const Flexible(
                child: SingleChildScrollView(padding: EdgeInsets.all(16), child: KartuPrinterNota()),
              ),
            ],
          ),
        ),
      ),
    );

class KartuPrinterNota extends ConsumerStatefulWidget {
  const KartuPrinterNota({super.key});

  @override
  ConsumerState<KartuPrinterNota> createState() => _KartuPrinterNotaState();
}

class _KartuPrinterNotaState extends ConsumerState<KartuPrinterNota> {
  List<String>? _daftar;
  String? _printer;
  SetelanNota? _s;
  SetelanNota? _tersimpan;
  Uint8List? _pratinjau;
  Timer? _tunda;
  bool _sibuk = false;
  final _penutup = TextEditingController();
  final _catatan = TextEditingController();

  @override
  void initState() {
    super.initState();
    _muat();
  }

  @override
  void dispose() {
    _tunda?.cancel();
    _penutup.dispose();
    _catatan.dispose();
    super.dispose();
  }

  Future<void> _muat() async {
    final p = await Perangkat.printerNota();
    final s = await Perangkat.setelanNota();
    List<String> daftar = const [];
    try {
      daftar = await daftarPrinter();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _printer = p;
      _daftar = daftar;
      _s = s;
      _tersimpan = s;
      _penutup.text = s.teksPenutup;
      _catatan.text = s.catatanBawah;
    });
    _buatPratinjau();
  }

  bool get _berubah => _s != null && _s!.toJson().toString() != _tersimpan!.toJson().toString();

  void _ubah(Map<String, dynamic> ubah) {
    setState(() => _s = _s!.salin(ubah));
    _tunda?.cancel();
    _tunda = Timer(const Duration(milliseconds: 300), _buatPratinjau);
  }

  Future<Toko> _toko() => ref.read(tokoProvider.future).catchError((_) => const Toko(nama: 'Toko'));

  Future<Uint8List?> _logo() async {
    try {
      return await ref.read(logoProvider.future);
    } catch (_) {
      return null;
    }
  }

  Future<void> _buatPratinjau() async {
    final s = _s;
    if (s == null) return;
    try {
      final pdf = await pdfNota(notaContoh(), await _toko(), s, logo: await _logo());
      final hal = await Printing.raster(pdf, dpi: 150).first;
      final png = await hal.toPng();
      if (mounted && identical(s, _s)) setState(() => _pratinjau = png);
    } catch (_) {}
  }

  Future<void> _pilih(String? p) async {
    final nama = p == null || p.isEmpty ? null : p;
    await Perangkat.setPrinterNota(nama);
    if (!mounted) return;
    setState(() => _printer = nama);
    tampilkanInfo(context, nama == null ? 'Printer nota: printer default Windows' : 'Printer nota: $nama');
  }

  Future<void> _simpan() async {
    await Perangkat.setSetelanNota(_s!);
    if (!mounted) return;
    setState(() => _tersimpan = _s);
    tampilkanInfo(context, 'Setelan nota disimpan untuk komputer ini');
  }

  Future<void> _tesLaci() async {
    try {
      await bukaLaci(pin: _s!.pinLaci);
      if (mounted) tampilkanInfo(context, 'Perintah buka laci dikirim ke printer nota');
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    }
  }

  Future<void> _tes() async {
    setState(() => _sibuk = true);
    try {
      // Tes cukup satu lembar walau jumlah salinan lebih dari satu.
      await cetakNota(notaContoh(), await _toko(), logo: await _logo(), setelan: _s!.salin({'salinan': 1}));
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    } finally {
      if (mounted) setState(() => _sibuk = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final daftar = _daftar;
    final s = _s;
    return KartuPengaturan(
      ikon: Icons.receipt_long_outlined,
      judul: 'Printer & Setelan Nota',
      keterangan: 'Printer struk untuk nota penjualan di komputer ini. Nota langsung tercetak tanpa dialog; '
          'kalau printer belum dipilih, dipakai printer default Windows.',
      child: daftar == null || s == null
          ? const Padding(padding: EdgeInsets.all(12), child: LinearProgressIndicator())
          : Wrap(
              spacing: 32,
              runSpacing: 16,
              crossAxisAlignment: WrapCrossAlignment.start,
              children: [
                SizedBox(
                  width: 460,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      DropdownButtonFormField<String>(
                        initialValue: daftar.contains(_printer) ? _printer : '',
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: 'Printer nota'),
                        items: [
                          const DropdownMenuItem(value: '', child: Text('Printer default Windows')),
                          for (final p in daftar) DropdownMenuItem(value: p, child: Text(p)),
                        ],
                        onChanged: _pilih,
                      ),
                      const SizedBox(height: 6),
                      TextButton.icon(
                        onPressed: () => bukaSetelanPrinter(context, _printer),
                        icon: const Icon(Icons.open_in_new, size: 16),
                        label: Text(_printer == null ? 'Buka daftar printer Windows' : 'Buka Printing Preferences'),
                      ),
                      const SizedBox(height: 8),
                      const JudulKecil('Kertas'),
                      const _Ket(
                          'Lihat lebar gulungan kertas struk: biasanya tertulis 58 mm atau 80 mm di kemasannya.'),
                      Row(
                        children: [
                          const Expanded(child: Text('Lebar kertas', style: TextStyle(fontSize: 13.5))),
                          SegmentedButton<double>(
                            segments: const [
                              ButtonSegment(value: 58, label: Text('58 mm')),
                              ButtonSegment(value: 80, label: Text('80 mm')),
                            ],
                            selected: {s.lebarKertas == 58 ? 58 : 80},
                            onSelectionChanged: (v) =>
                                _ubah({'lebar_kertas': v.first, 'lebar_cetak': v.first == 58 ? 48 : 72}),
                          ),
                        ],
                      ),
                      InputAngka(
                          label: 'Lebar area cetak',
                          nilai: s.lebarCetak,
                          satuan: 'mm',
                          langkah: 1,
                          onUbah: (v) => _ubah({'lebar_cetak': v})),
                      const Padding(
                        padding: EdgeInsets.only(bottom: 4),
                        child: Text(
                            'Kanan terpotong? kecilkan lebar area cetak (80 mm biasanya 72, 58 mm biasanya 48).',
                            style: TextStyle(fontSize: 12, color: AppColors.textSecondary)),
                      ),
                      InputAngka(
                          label: 'Geser isi ke kanan (minus = kiri)',
                          nilai: s.geserX,
                          satuan: 'mm',
                          langkah: 0.5,
                          onUbah: (v) => _ubah({'geser_x': v})),
                      InputAngka(
                          label: 'Jarak tepi kiri/kanan',
                          nilai: s.tepi,
                          satuan: 'mm',
                          langkah: 0.5,
                          onUbah: (v) => _ubah({'tepi': v})),
                      InputAngka(
                          label: 'Kertas kosong di bawah',
                          nilai: s.jarakBawah,
                          satuan: 'mm',
                          langkah: 2,
                          onUbah: (v) => _ubah({'jarak_bawah': v})),
                      const _Ket('Kertas kosong di bawah supaya tulisan terakhir tidak ikut tersobek. Printer tanpa '
                          'pemotong otomatis biasanya butuh 10-15 mm.'),
                      const SizedBox(height: 10),
                      const JudulKecil('Tulisan'),
                      InputAngka(
                          label: 'Nama toko',
                          nilai: s.ukuranJudul,
                          satuan: 'pt',
                          langkah: 0.5,
                          onUbah: (v) => _ubah({'ukuran_judul': v})),
                      InputAngka(
                          label: 'Isi nota',
                          nilai: s.ukuranIsi,
                          satuan: 'pt',
                          langkah: 0.5,
                          onUbah: (v) => _ubah({'ukuran_isi': v})),
                      const _Ket('Ukuran seperti di Word. Isi nota 7-8 pt umumnya pas untuk kertas 58 mm, 8-9 pt '
                          'untuk 80 mm.'),
                      const SizedBox(height: 10),
                      const JudulKecil('Isi nota'),
                      _Saklar('Tampilkan logo toko', s.tampilLogo, (v) => _ubah({'tampil_logo': v})),
                      if (s.tampilLogo)
                        InputAngka(
                            label: 'Tinggi logo',
                            nilai: s.tinggiLogo,
                            satuan: 'mm',
                            langkah: 1,
                            onUbah: (v) => _ubah({'tinggi_logo': v})),
                      _Saklar(
                          'Tampilkan alamat & nomor telepon toko', s.tampilAlamat, (v) => _ubah({'tampil_alamat': v})),
                      _Saklar('Tampilkan kode barcode barang', s.tampilBarcode, (v) => _ubah({'tampil_barcode': v})),
                      const SizedBox(height: 8),
                      TextField(
                        controller: _penutup,
                        decoration: const InputDecoration(labelText: 'Teks penutup', hintText: 'Terima Kasih'),
                        onChanged: (v) => _ubah({'teks_penutup': v}),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _catatan,
                        maxLines: 2,
                        decoration: const InputDecoration(
                            labelText: 'Catatan paling bawah (opsional)',
                            hintText: 'mis. Barang yang sudah dibeli tidak dapat ditukar'),
                        onChanged: (v) => _ubah({'catatan_bawah': v}),
                      ),
                      const SizedBox(height: 10),
                      const JudulKecil('Cetak'),
                      _Saklar('Cetak otomatis setelah kasir bayar (Enter)', s.cetakOtomatis,
                          (v) => _ubah({'cetak_otomatis': v})),
                      InputAngka(
                          label: 'Jumlah cetak per nota',
                          nilai: s.salinan.toDouble(),
                          satuan: 'lembar',
                          langkah: 1,
                          onUbah: (v) => _ubah({'salinan': v})),
                      const SizedBox(height: 10),
                      const JudulKecil('Laci kasir'),
                      _Saklar('Buka laci otomatis saat Enter (pembayaran / retur cash)', s.bukaLaci,
                          (v) => _ubah({'buka_laci': v})),
                      Row(
                        children: [
                          const Text('Colokan laci', style: TextStyle(fontSize: 13)),
                          const SizedBox(width: 12),
                          SegmentedButton<int>(
                            showSelectedIcon: false,
                            style: const ButtonStyle(visualDensity: VisualDensity.compact),
                            segments: const [
                              ButtonSegment(value: 0, label: Text('Pin 2 (umum)')),
                              ButtonSegment(value: 1, label: Text('Pin 5')),
                            ],
                            selected: {s.pinLaci},
                            onSelectionChanged: (v) => _ubah({'pin_laci': v.first}),
                          ),
                          const SizedBox(width: 8),
                          TextButton.icon(
                            onPressed: _tesLaci,
                            icon: const Icon(Icons.point_of_sale, size: 18),
                            label: const Text('Tes buka laci'),
                          ),
                        ],
                      ),
                      const _Ket(
                          'Laci dicolok ke printer nota. Kalau tombol tes tidak membuka laci, simpan dulu lalu coba '
                          'Pin 5. Pastikan printer nota di atas sudah dipilih.'),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          FilledButton.icon(
                            onPressed: _berubah ? _simpan : null,
                            icon: const Icon(Icons.save_outlined, size: 18),
                            label: const Text('Simpan'),
                          ),
                          OutlinedButton.icon(
                            onPressed: _sibuk ? null : _tes,
                            icon: const Icon(Icons.print_outlined, size: 18),
                            label: const Text('Cetak Tes Nota'),
                          ),
                          TextButton(
                            onPressed: () {
                              _penutup.text = SetelanNota.bawaan.teksPenutup;
                              _catatan.text = '';
                              _ubah(SetelanNota.bawaan.toJson());
                            },
                            child: const Text('Kembalikan bawaan'),
                          ),
                        ],
                      ),
                      if (_berubah)
                        const Padding(
                          padding: EdgeInsets.only(top: 6),
                          child: Text('Belum disimpan. Cetak Tes memakai nilai di atas walau belum disimpan.',
                              style: TextStyle(fontSize: 12, color: AppColors.warning)),
                        ),
                      const SizedBox(height: 8),
                      const MasalahUmum(daftar: _masalahNota),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const JudulKecil('Pratinjau nota'),
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(color: const Color(0xFFF1F1F1), borderRadius: BorderRadius.circular(8)),
                      child: SizedBox(
                        // 4 px per mm; yang tampil = area cetak printer.
                        width: s.lebarCetak * 4,
                        child: _pratinjau == null
                            ? const SizedBox(
                                height: 200, child: Center(child: CircularProgressIndicator(strokeWidth: 2)))
                            : DecoratedBox(
                                decoration: const BoxDecoration(color: Colors.white),
                                child: Image.memory(_pratinjau!, fit: BoxFit.fitWidth, gaplessPlayback: true),
                              ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
    );
  }
}

const _masalahNota = [
  (
    'Bagian kanan nota terpotong',
    'Kecilkan "Lebar area cetak" (80 mm biasanya 72, 58 mm biasanya 48), atau geser isi ke kiri.'
  ),
  ('Nota bergeser ke kanan / ke kiri', 'Atur "Geser isi ke kanan": angka minus memindahkan isi ke kiri.'),
  ('Tulisan terlalu kecil / besar', 'Ubah ukuran "Isi nota" dan "Nama toko", lalu lihat pratinjau di kanan.'),
  ('Tulisan terakhir ikut tersobek', 'Tambah "Kertas kosong di bawah".'),
  (
    'Nota tidak keluar sama sekali',
    'Pastikan printer dipilih dan menyala, lalu coba Cetak Tes Nota. Kalau muncul '
        'pesan ditolak, cek kabel/USB dan antrean cetak di Windows.'
  ),
  (
    'Cetakan pudar',
    'Ganti gulungan kertas thermal (sisi yang mengilap menghadap kepala printer), atau naikkan '
        'Darkness/Density di Printing Preferences.'
  ),
];

class _Ket extends StatelessWidget {
  final String teks;

  const _Ket(this.teks);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(teks, style: const TextStyle(fontSize: 12, color: AppColors.textSecondary)),
      );
}

class _Saklar extends StatelessWidget {
  final String label;
  final bool nilai;
  final ValueChanged<bool> onUbah;

  const _Saklar(this.label, this.nilai, this.onUbah);

  @override
  Widget build(BuildContext context) => SwitchListTile(
        contentPadding: EdgeInsets.zero,
        dense: true,
        title: Text(label, style: const TextStyle(fontSize: 13.5)),
        value: nilai,
        onChanged: onUbah,
      );
}
