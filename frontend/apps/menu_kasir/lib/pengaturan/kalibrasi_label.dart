import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:printing/printing.dart';

import '../theme/app_theme.dart';
import '../util/cetak.dart';
import '../util/perangkat.dart';
import '../widgets/dialogs.dart';
import 'pengaturan_toko.dart';

/// Setingan stiker barcode untuk printer label di komputer ini. Bisa beberapa setingan bernama (mis. "5x4",
/// "4x3") supaya ganti ukuran stiker cukup memilih setingan, tanpa menyetel ulang. Disimpan di komputer ini
/// (bukan di server) karena tiap printer bisa beda.
class KartuKalibrasiLabel extends StatefulWidget {
  const KartuKalibrasiLabel({super.key});

  @override
  State<KartuKalibrasiLabel> createState() => _KartuKalibrasiLabelState();
}

class _KartuKalibrasiLabelState extends State<KartuKalibrasiLabel> {
  SetinganLabel? _setingan;
  int _indeks = 0;
  KalibrasiLabel? _k; // nilai yang sedang diedit (belum tentu disimpan)
  String? _printer;
  List<String> _daftarPrinter = const [];
  Uint8List? _pratinjau;
  Timer? _tunda;
  bool _sibuk = false;
  late final _nama = TextEditingController();

  @override
  void initState() {
    super.initState();
    _muat();
  }

  @override
  void dispose() {
    _tunda?.cancel();
    _nama.dispose();
    super.dispose();
  }

  Future<void> _muat() async {
    final s = await Perangkat.setinganLabel();
    final p = await Perangkat.printerLabel();
    List<String> daftar = const [];
    try {
      daftar = await daftarPrinter();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _setingan = s;
      _indeks = s.indeksAktif;
      _k = s.aktif;
      _nama.text = s.aktif.nama;
      _printer = p;
      _daftarPrinter = daftar;
    });
    _buatPratinjau();
  }

  KalibrasiLabel get _tersimpan => _setingan!.daftar[_indeks];

  bool get _berubah => _k != null && _k!.toJson().toString() != _tersimpan.toJson().toString();

  void _ubah(Map<String, dynamic> ubah) {
    setState(() => _k = _k!.salin(ubah));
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

  Future<void> _tulis(SetinganLabel s, {String? pesan}) async {
    await Perangkat.setSetinganLabel(s);
    if (!mounted) return;
    setState(() => _setingan = s);
    if (pesan != null) tampilkanInfo(context, pesan);
  }

  Future<void> _simpan() async {
    final daftar = [..._setingan!.daftar];
    daftar[_indeks] = _k!;
    await _tulis(SetinganLabel(daftar, _indeks), pesan: 'Setingan "${_k!.nama}" disimpan dan dipakai untuk cetak');
  }

  /// Pilih setingan lain: langsung jadi setingan yang dipakai untuk cetak.
  Future<void> _pilih(int i) async {
    if (i == _indeks) return;
    if (_berubah &&
        !await konfirmasi(context,
            judul: 'Perubahan belum disimpan', pesan: 'Perubahan pada "${_tersimpan.nama}" akan dibuang.', ya: 'Buang')) {
      return;
    }
    final s = SetinganLabel(_setingan!.daftar, i);
    await _tulis(s);
    setState(() {
      _indeks = i;
      _k = s.aktif;
      _nama.text = s.aktif.nama;
      _pratinjau = null;
    });
    _buatPratinjau();
  }

  Future<void> _tambah() async {
    final c = TextEditingController(text: _saranNama(_k!));
    final nama = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Tambah setingan stiker'),
        content: SizedBox(
          width: 360,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: c,
                autofocus: true,
                decoration: const InputDecoration(labelText: 'Nama setingan', hintText: 'mis. 5x4'),
                onSubmitted: (v) => Navigator.pop(ctx, v),
              ),
              const SizedBox(height: 8),
              const Text('Nilai awal disalin dari setingan yang sedang dibuka, lalu bisa diubah.',
                  style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary)),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Batal')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: const Text('Tambah')),
        ],
      ),
    );
    c.dispose();
    if (nama == null || nama.trim().isEmpty || !mounted) return;
    final baru = _k!.salin({'nama': nama.trim()});
    final daftar = [..._setingan!.daftar, baru];
    await _tulis(SetinganLabel(daftar, daftar.length - 1), pesan: 'Setingan "${baru.nama}" ditambahkan');
    setState(() {
      _indeks = daftar.length - 1;
      _k = baru;
      _nama.text = baru.nama;
    });
    _buatPratinjau();
  }

  Future<void> _hapus() async {
    final daftar = [..._setingan!.daftar];
    if (daftar.length <= 1) return;
    if (!await konfirmasiHapus(context, pesan: 'Setingan "${_tersimpan.nama}" dihapus dari komputer ini.')) return;
    final nama = _tersimpan.nama;
    daftar.removeAt(_indeks);
    final s = SetinganLabel(daftar, 0);
    await _tulis(s, pesan: 'Setingan "$nama" dihapus');
    setState(() {
      _indeks = 0;
      _k = s.aktif;
      _nama.text = s.aktif.nama;
      _pratinjau = null;
    });
    _buatPratinjau();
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

  @override
  Widget build(BuildContext context) {
    final k = _k;
    final s = _setingan;
    return KartuPengaturan(
      ikon: Icons.qr_code_2,
      judul: 'Setingan Stiker Barcode',
      keterangan: 'Buat satu setingan untuk tiap ukuran stiker (mis. "5x4", "4x3"), lalu tinggal pilih saat ganti '
          'stiker. Setingan yang dipilih dipakai untuk semua cetak barcode di komputer ini. Cetak tes dulu: '
          'bingkai hitam harus tepat di pinggir stiker.',
      child: k == null || s == null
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
                        initialValue: _daftarPrinter.contains(_printer) ? _printer : '',
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: 'Printer barcode'),
                        items: [
                          const DropdownMenuItem(value: '', child: Text('Tanya setiap cetak')),
                          for (final p in _daftarPrinter) DropdownMenuItem(value: p, child: Text(p)),
                        ],
                        onChanged: _pilihPrinter,
                      ),
                      const SizedBox(height: 16),
                      const JudulKecil('Setingan dipakai'),
                      Row(
                        children: [
                          Expanded(
                            child: DropdownButtonFormField<int>(
                              key: ValueKey('setingan-${s.daftar.length}-$_indeks'),
                              initialValue: _indeks,
                              isExpanded: true,
                              decoration: const InputDecoration(),
                              items: [
                                for (final (i, x) in s.daftar.indexed)
                                  DropdownMenuItem(
                                    value: i,
                                    child: Text('${x.nama}   (${_fmt(x.lebar)}x${_fmt(x.tinggi)} mm, ${x.kolom} line)'),
                                  ),
                              ],
                              onChanged: (i) => i == null ? null : _pilih(i),
                            ),
                          ),
                          const SizedBox(width: 8),
                          IconButton.outlined(
                            tooltip: 'Tambah setingan',
                            onPressed: _tambah,
                            icon: const Icon(Icons.add),
                          ),
                          const SizedBox(width: 4),
                          IconButton.outlined(
                            tooltip: 'Hapus setingan ini',
                            onPressed: s.daftar.length > 1 ? _hapus : null,
                            icon: const Icon(Icons.delete_outline),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _nama,
                        decoration: const InputDecoration(labelText: 'Nama setingan'),
                        onChanged: (v) => _ubah({'nama': v}),
                      ),
                      const SizedBox(height: 14),
                      const JudulKecil('Ukuran stiker'),
                      InputAngka(label: 'Lebar', nilai: k.lebar, satuan: 'mm', langkah: 1, onUbah: (v) => _ubah({'lebar': v})),
                      InputAngka(label: 'Tinggi', nilai: k.tinggi, satuan: 'mm', langkah: 1, onUbah: (v) => _ubah({'tinggi': v})),
                      InputAngka(
                          label: 'Jumlah line (stiker berjajar)',
                          nilai: k.kolom.toDouble(),
                          satuan: 'line',
                          langkah: 1,
                          onUbah: (v) => _ubah({'kolom': v})),
                      if (k.kolom > 1)
                        InputAngka(
                            label: 'Jarak antar stiker',
                            nilai: k.jarakKolom,
                            satuan: 'mm',
                            langkah: 0.5,
                            onUbah: (v) => _ubah({'jarak_kolom': v})),
                      const SizedBox(height: 10),
                      const JudulKecil('Posisi cetakan'),
                      InputAngka(label: 'Geser kanan (−kiri)', nilai: k.geserX, satuan: 'mm', langkah: 0.5, onUbah: (v) => _ubah({'geser_x': v})),
                      InputAngka(label: 'Geser bawah (−atas)', nilai: k.geserY, satuan: 'mm', langkah: 0.5, onUbah: (v) => _ubah({'geser_y': v})),
                      InputAngka(label: 'Jarak tepi', nilai: k.tepi, satuan: 'mm', langkah: 0.5, onUbah: (v) => _ubah({'tepi': v})),
                      const SizedBox(height: 10),
                      const JudulKecil('Ukuran tulisan'),
                      InputAngka(label: 'Nama produk', nilai: k.ukuranNama, satuan: 'pt', langkah: 0.5, onUbah: (v) => _ubah({'ukuran_nama': v})),
                      InputAngka(label: 'Kode barcode', nilai: k.ukuranKode, satuan: 'pt', langkah: 0.5, onUbah: (v) => _ubah({'ukuran_kode': v})),
                      InputAngka(label: 'Nama mobil', nilai: k.ukuranMobil, satuan: 'pt', langkah: 0.5, onUbah: (v) => _ubah({'ukuran_mobil': v})),
                      const SizedBox(height: 10),
                      const JudulKecil('Ukuran barcode'),
                      InputAngka(
                          label: k.tinggiBarcode <= 0 ? 'Tinggi (0 = otomatis)' : 'Tinggi',
                          nilai: k.tinggiBarcode,
                          satuan: 'mm',
                          langkah: 1,
                          onUbah: (v) => _ubah({'tinggi_barcode': v})),
                      InputAngka(label: 'Lebar', nilai: k.lebarBarcode, satuan: '%', langkah: 5, onUbah: (v) => _ubah({'lebar_barcode': v})),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        title: const Text('Putar 180° (stiker keluar terbalik)'),
                        value: k.putar,
                        onChanged: (v) => _ubah({'putar': v}),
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
                            onPressed: () {
                              _ubah({...KalibrasiLabel.bawaan.toJson(), 'nama': k.nama});
                            },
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
                _Pratinjau(k: k, gambar: _pratinjau),
              ],
            ),
    );
  }
}

String _saranNama(KalibrasiLabel k) {
  String cm(double mm) => _fmt(mm / 10);
  return '${cm(k.lebar)}x${cm(k.tinggi)}';
}

String _fmt(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(1);

class _Pratinjau extends StatelessWidget {
  final KalibrasiLabel k;
  final Uint8List? gambar;

  const _Pratinjau({required this.k, required this.gambar});

  @override
  Widget build(BuildContext context) {
    // 5 px per mm supaya perubahan ukuran terlihat, diperkecil kalau barisnya terlalu lebar.
    final skala = (520 / k.lebarBaris).clamp(1.5, 5.0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const JudulKecil('Pratinjau (bingkai = pinggir stiker)'),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: const Color(0xFFF1F1F1), borderRadius: BorderRadius.circular(8)),
          child: SizedBox(
            width: k.lebarBaris * skala,
            height: k.tinggi * skala,
            child: gambar == null
                ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
                : DecoratedBox(
                    decoration: const BoxDecoration(color: Colors.white),
                    child: Image.memory(gambar!, fit: BoxFit.fill, gaplessPlayback: true),
                  ),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          '${_fmt(k.lebar)} x ${_fmt(k.tinggi)} mm'
          '${k.kolom > 1 ? ', ${k.kolom} line (lebar gulungan ${_fmt(k.lebarBaris)} mm)' : ''}',
          style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
        ),
      ],
    );
  }
}

class JudulKecil extends StatelessWidget {
  final String teks;

  const JudulKecil(this.teks, {super.key});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Text(teks, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
      );
}

/// Baris angka dengan tombol −/+ dan kolom ketik.
class InputAngka extends StatefulWidget {
  final String label;
  final double nilai;
  final String satuan;
  final double langkah;
  final ValueChanged<double> onUbah;

  const InputAngka({
    super.key,
    required this.label,
    required this.nilai,
    required this.satuan,
    required this.langkah,
    required this.onUbah,
  });

  @override
  State<InputAngka> createState() => _InputAngkaState();
}

class _InputAngkaState extends State<InputAngka> {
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
  void didUpdateWidget(InputAngka old) {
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
          SizedBox(width: 34, child: Text(widget.satuan, style: const TextStyle(color: AppColors.textSecondary))),
        ],
      ),
    );
  }
}
