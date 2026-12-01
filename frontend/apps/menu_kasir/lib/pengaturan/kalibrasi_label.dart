import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:printing/printing.dart';

import '../theme/app_theme.dart';
import '../util/cetak.dart';
import '../util/perangkat.dart';
import '../widgets/dialogs.dart';
import 'pengaturan_toko.dart';

/// Kalibrasi stiker barcode untuk printer label di komputer ini: printer, ukuran stiker, geser posisi,
/// ukuran tulisan, putar 180°. Disimpan di komputer ini (bukan di server) karena tiap printer bisa beda.
class KartuKalibrasiLabel extends StatefulWidget {
  const KartuKalibrasiLabel({super.key});

  @override
  State<KartuKalibrasiLabel> createState() => _KartuKalibrasiLabelState();
}

class _KartuKalibrasiLabelState extends State<KartuKalibrasiLabel> {
  KalibrasiLabel? _k;
  KalibrasiLabel? _tersimpan;
  String? _printer;
  List<String> _daftarPrinter = const [];
  Uint8List? _pratinjau;
  Timer? _tunda;
  bool _sibuk = false;

  @override
  void initState() {
    super.initState();
    _muat();
  }

  @override
  void dispose() {
    _tunda?.cancel();
    super.dispose();
  }

  Future<void> _muat() async {
    final k = await Perangkat.kalibrasiLabel();
    final p = await Perangkat.printerLabel();
    List<String> daftar = const [];
    try {
      daftar = await daftarPrinter();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _k = k;
      _tersimpan = k;
      _printer = p;
      _daftarPrinter = daftar;
    });
    _buatPratinjau();
  }

  void _ubah(KalibrasiLabel k) {
    setState(() => _k = KalibrasiLabel.fromJson(k.toJson())); // fromJson membatasi nilai ke rentang wajar
    _tunda?.cancel();
    _tunda = Timer(const Duration(milliseconds: 300), _buatPratinjau);
  }

  Future<void> _buatPratinjau() async {
    final k = _k;
    if (k == null) return;
    try {
      final pdf = await pdfLabel(const [labelContoh], k, tes: true);
      final hal = await Printing.raster(pdf, dpi: 200).first;
      final png = await hal.toPng();
      if (mounted && identical(k, _k)) setState(() => _pratinjau = png);
    } catch (_) {}
  }

  bool get _berubah => _k != null && _tersimpan != null && _k!.toJson().toString() != _tersimpan!.toJson().toString();

  Future<void> _simpan() async {
    await Perangkat.setKalibrasiLabel(_k!);
    if (!mounted) return;
    setState(() => _tersimpan = _k);
    tampilkanInfo(context, 'Kalibrasi stiker disimpan untuk komputer ini');
  }

  Future<void> _cetakTes() async {
    setState(() => _sibuk = true);
    try {
      await cetakTesLabel(_k!);
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    } finally {
      if (mounted) setState(() => _sibuk = false);
    }
  }

  Future<void> _pilihPrinter(String? p) async {
    await Perangkat.setPrinterLabel(p == null || p.isEmpty ? null : p);
    if (mounted) setState(() => _printer = p == null || p.isEmpty ? null : p);
  }

  KalibrasiLabel _salin({
    double? lebar,
    double? tinggi,
    double? geserX,
    double? geserY,
    double? tepi,
    double? skalaTulisan,
    bool? putar,
  }) {
    final k = _k!;
    return KalibrasiLabel(
      lebar: lebar ?? k.lebar,
      tinggi: tinggi ?? k.tinggi,
      geserX: geserX ?? k.geserX,
      geserY: geserY ?? k.geserY,
      tepi: tepi ?? k.tepi,
      skalaTulisan: skalaTulisan ?? k.skalaTulisan,
      putar: putar ?? k.putar,
    );
  }

  @override
  Widget build(BuildContext context) {
    final k = _k;
    return KartuPengaturan(
      ikon: Icons.qr_code_2,
      judul: 'Kalibrasi Stiker Barcode',
      keterangan: 'Atur supaya cetakan pas di stiker printer barcode komputer ini. Cetak tes dulu: bingkai hitam '
          'harus tepat di pinggir stiker. Kalau bergeser, ubah "Geser" lalu cetak tes lagi.',
      child: k == null
          ? const Padding(padding: EdgeInsets.all(12), child: LinearProgressIndicator())
          : Wrap(
              spacing: 32,
              runSpacing: 16,
              crossAxisAlignment: WrapCrossAlignment.start,
              children: [
                SizedBox(
                  width: 430,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      DropdownButtonFormField<String>(
                        initialValue: _daftarPrinter.contains(_printer) ? _printer : '',
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: 'Printer barcode', isDense: true),
                        items: [
                          const DropdownMenuItem(value: '', child: Text('Tanya setiap cetak')),
                          for (final p in _daftarPrinter) DropdownMenuItem(value: p, child: Text(p)),
                        ],
                        onChanged: _pilihPrinter,
                      ),
                      const SizedBox(height: 14),
                      const _Judul('Ukuran stiker'),
                      _Angka(label: 'Lebar', nilai: k.lebar, satuan: 'mm', langkah: 1,
                          onUbah: (v) => _ubah(_salin(lebar: v))),
                      _Angka(label: 'Tinggi', nilai: k.tinggi, satuan: 'mm', langkah: 1,
                          onUbah: (v) => _ubah(_salin(tinggi: v))),
                      const SizedBox(height: 10),
                      const _Judul('Posisi cetakan'),
                      _Angka(label: 'Geser kanan (−kiri)', nilai: k.geserX, satuan: 'mm', langkah: 0.5,
                          onUbah: (v) => _ubah(_salin(geserX: v))),
                      _Angka(label: 'Geser bawah (−atas)', nilai: k.geserY, satuan: 'mm', langkah: 0.5,
                          onUbah: (v) => _ubah(_salin(geserY: v))),
                      _Angka(label: 'Jarak tepi', nilai: k.tepi, satuan: 'mm', langkah: 0.5,
                          onUbah: (v) => _ubah(_salin(tepi: v))),
                      const SizedBox(height: 10),
                      const _Judul('Tulisan'),
                      _Angka(label: 'Ukuran tulisan', nilai: k.skalaTulisan * 100, satuan: '%', langkah: 10,
                          onUbah: (v) => _ubah(_salin(skalaTulisan: v / 100))),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        title: const Text('Putar 180° (stiker keluar terbalik)'),
                        value: k.putar,
                        onChanged: (v) => _ubah(_salin(putar: v)),
                      ),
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
                            onPressed: _sibuk ? null : _cetakTes,
                            icon: const Icon(Icons.print_outlined, size: 18),
                            label: const Text('Cetak Tes'),
                          ),
                          TextButton(
                            onPressed: () => _ubah(KalibrasiLabel.bawaan),
                            child: const Text('Kembalikan bawaan'),
                          ),
                        ],
                      ),
                      if (_berubah)
                        const Padding(
                          padding: EdgeInsets.only(top: 6),
                          child: Text('Belum disimpan. Cetak Tes memakai nilai di atas walau belum disimpan.',
                              style: TextStyle(fontSize: 12, color: AppColors.textSecondary)),
                        ),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const _Judul('Pratinjau (bingkai = pinggir stiker)'),
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF1F1F1),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: SizedBox(
                        // Skala tetap: 5 px per mm supaya perubahan ukuran terlihat.
                        width: k.lebar * 5,
                        height: k.tinggi * 5,
                        child: _pratinjau == null
                            ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
                            : DecoratedBox(
                                decoration: const BoxDecoration(color: Colors.white),
                                child: Image.memory(_pratinjau!, fit: BoxFit.fill, gaplessPlayback: true),
                              ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text('${_fmt(k.lebar)} x ${_fmt(k.tinggi)} mm',
                        style: const TextStyle(fontSize: 12, color: AppColors.textSecondary)),
                  ],
                ),
              ],
            ),
    );
  }
}

String _fmt(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(1);

class _Judul extends StatelessWidget {
  final String teks;

  const _Judul(this.teks);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Text(teks, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
      );
}

/// Baris angka dengan tombol −/+ dan kolom ketik.
class _Angka extends StatefulWidget {
  final String label;
  final double nilai;
  final String satuan;
  final double langkah;
  final ValueChanged<double> onUbah;

  const _Angka({
    required this.label,
    required this.nilai,
    required this.satuan,
    required this.langkah,
    required this.onUbah,
  });

  @override
  State<_Angka> createState() => _AngkaState();
}

class _AngkaState extends State<_Angka> {
  late final _c = TextEditingController(text: _fmt(widget.nilai));
  final _fokus = FocusNode();

  @override
  void initState() {
    super.initState();
    _fokus.addListener(() {
      if (!_fokus.hasFocus) _kirim();
    });
  }

  @override
  void didUpdateWidget(_Angka old) {
    super.didUpdateWidget(old);
    if (!_fokus.hasFocus && _c.text != _fmt(widget.nilai)) _c.text = _fmt(widget.nilai);
  }

  @override
  void dispose() {
    _c.dispose();
    _fokus.dispose();
    super.dispose();
  }

  void _kirim() {
    final v = double.tryParse(_c.text.replaceAll(',', '.').trim());
    if (v == null) {
      _c.text = _fmt(widget.nilai);
    } else if (v != widget.nilai) {
      widget.onUbah(v);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(child: Text(widget.label, style: const TextStyle(fontSize: 13.5))),
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.remove, size: 18),
            onPressed: () => widget.onUbah(widget.nilai - widget.langkah),
          ),
          SizedBox(
            width: 70,
            child: TextField(
              controller: _c,
              focusNode: _fokus,
              textAlign: TextAlign.center,
              decoration: const InputDecoration(isDense: true),
              onSubmitted: (_) => _kirim(),
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.add, size: 18),
            onPressed: () => widget.onUbah(widget.nilai + widget.langkah),
          ),
          SizedBox(width: 28, child: Text(widget.satuan, style: const TextStyle(color: AppColors.textSecondary))),
        ],
      ),
    );
  }
}
