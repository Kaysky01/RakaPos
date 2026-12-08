import 'dart:async';
import 'dart:io';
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

  bool get _berubah =>
      _k != null && _k!.toJson().toString() != _tersimpan.toJson().toString();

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
    await _tulis(SetinganLabel(daftar, _indeks),
        pesan: 'Setingan "${_k!.nama}" disimpan dan dipakai untuk cetak');
  }

  /// Pilih setingan lain: langsung jadi setingan yang dipakai untuk cetak.
  Future<void> _pilih(int i) async {
    if (i == _indeks) return;
    if (_berubah &&
        !await konfirmasi(context,
            judul: 'Perubahan belum disimpan',
            pesan: 'Perubahan pada "${_tersimpan.nama}" akan dibuang.',
            ya: 'Buang')) {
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
                decoration: const InputDecoration(
                    labelText: 'Nama setingan', hintText: 'mis. 5x4'),
                onSubmitted: (v) => Navigator.pop(ctx, v),
              ),
              const SizedBox(height: 8),
              const Text(
                  'Nilai awal disalin dari setingan yang sedang dibuka, lalu bisa diubah.',
                  style: TextStyle(
                      fontSize: 12.5, color: AppColors.textSecondary)),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Batal')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, c.text),
              child: const Text('Tambah')),
        ],
      ),
    );
    c.dispose();
    if (nama == null || nama.trim().isEmpty || !mounted) return;
    final baru = _k!.salin({'nama': nama.trim()});
    final daftar = [..._setingan!.daftar, baru];
    await _tulis(SetinganLabel(daftar, daftar.length - 1),
        pesan: 'Setingan "${baru.nama}" ditambahkan');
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
    if (!await konfirmasiHapus(context,
        pesan: 'Setingan "${_tersimpan.nama}" dihapus dari komputer ini.')) {
      return;
    }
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

  void _geser(double dx, double dy) => _ubah({
        'geser_x': ((_k!.geserX + dx) * 10).round() / 10,
        'geser_y': ((_k!.geserY + dy) * 10).round() / 10,
      });

  @override
  Widget build(BuildContext context) {
    final k = _k;
    final s = _setingan;
    return KartuPengaturan(
      ikon: Icons.qr_code_2,
      judul: 'Setingan Stiker Barcode',
      keterangan:
          'Ikuti langkah 1 sampai 5 dari atas. Satu setingan untuk satu ukuran stiker (mis. "5x4", "4x3"); '
          'saat ganti gulungan stiker cukup pilih setingannya. Disimpan di komputer ini saja.',
      child: k == null || s == null
          ? const Padding(
              padding: EdgeInsets.all(12), child: LinearProgressIndicator())
          : Wrap(
              spacing: 32,
              runSpacing: 16,
              crossAxisAlignment: WrapCrossAlignment.start,
              children: [
                SizedBox(
                  width: 500,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Langkah(
                        nomor: 1,
                        judul: 'Pilih printer stiker',
                        keterangan:
                            'Printer yang dipakai untuk semua cetak barcode di komputer ini.',
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            DropdownButtonFormField<String>(
                              initialValue: _daftarPrinter.contains(_printer)
                                  ? _printer
                                  : '',
                              isExpanded: true,
                              decoration: const InputDecoration(
                                  labelText: 'Printer barcode'),
                              items: [
                                const DropdownMenuItem(
                                    value: '',
                                    child: Text('Tanya setiap cetak')),
                                for (final p in _daftarPrinter)
                                  DropdownMenuItem(value: p, child: Text(p)),
                              ],
                              onChanged: _pilihPrinter,
                            ),
                            if (_printer == null)
                              const Padding(
                                padding: EdgeInsets.only(top: 6),
                                child: Text(
                                    'Belum dipilih: setiap cetak akan muncul dialog Windows. Pilih printer stiker '
                                    '(mis. ZDesigner ZD230) supaya langsung tercetak.',
                                    style: TextStyle(
                                        fontSize: 12,
                                        color: AppColors.warning)),
                              ),
                          ],
                        ),
                      ),
                      Langkah(
                        nomor: 2,
                        judul: 'Ukuran stiker',
                        keterangan:
                            'Klik ukuran yang sama dengan gulungan stiker, atau isi sendiri. Ukur SATU stiker '
                            'pakai penggaris (tanpa kertas putih di pinggir gulungan).',
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: DropdownButtonFormField<int>(
                                    key: ValueKey(
                                        'setingan-${s.daftar.length}-$_indeks'),
                                    initialValue: _indeks,
                                    isExpanded: true,
                                    decoration: const InputDecoration(
                                        labelText: 'Setingan dipakai'),
                                    items: [
                                      for (final (i, x) in s.daftar.indexed)
                                        DropdownMenuItem(
                                          value: i,
                                          child: Text(
                                              '${x.nama}   (${_fmt(x.lebar)}x${_fmt(x.tinggi)} mm, ${x.kolom} line)'),
                                        ),
                                    ],
                                    onChanged: (i) =>
                                        i == null ? null : _pilih(i),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                IconButton.outlined(
                                  tooltip:
                                      'Tambah setingan (untuk ukuran stiker lain)',
                                  onPressed: _tambah,
                                  icon: const Icon(Icons.add),
                                ),
                                const SizedBox(width: 4),
                                IconButton.outlined(
                                  tooltip: 'Hapus setingan ini',
                                  onPressed:
                                      s.daftar.length > 1 ? _hapus : null,
                                  icon: const Icon(Icons.delete_outline),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            TextField(
                              controller: _nama,
                              decoration: const InputDecoration(
                                  labelText: 'Nama setingan',
                                  hintText: 'mis. 5x4'),
                              onChanged: (v) => _ubah({'nama': v}),
                            ),
                            const SizedBox(height: 12),
                            const Text('Ukuran umum (klik untuk memakai):',
                                style: TextStyle(
                                    fontSize: 12.5,
                                    color: AppColors.textSecondary)),
                            const SizedBox(height: 6),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                for (final u in _ukuranUmum)
                                  ChoiceChip(
                                    label: Text(
                                        '${_fmt(u.lebar)}x${_fmt(u.tinggi)} mm · ${u.kolom} line'),
                                    selected: k.lebar == u.lebar &&
                                        k.tinggi == u.tinggi &&
                                        k.kolom == u.kolom,
                                    onSelected: (_) => _ubah(u.isi),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            _DiagramUkuran(k: k),
                            const SizedBox(height: 8),
                            InputAngka(
                                label: 'Lebar satu stiker',
                                nilai: k.lebar,
                                satuan: 'mm',
                                langkah: 1,
                                onUbah: (v) => _ubah({'lebar': v})),
                            InputAngka(
                                label: 'Tinggi satu stiker',
                                nilai: k.tinggi,
                                satuan: 'mm',
                                langkah: 1,
                                onUbah: (v) => _ubah({'tinggi': v})),
                            InputAngka(
                                label: 'Stiker berjajar per baris',
                                nilai: k.kolom.toDouble(),
                                satuan: 'line',
                                langkah: 1,
                                onUbah: (v) => _ubah({'kolom': v})),
                            if (k.kolom > 1)
                              InputAngka(
                                  label: 'Celah antar stiker',
                                  nilai: k.jarakKolom,
                                  satuan: 'mm',
                                  langkah: 0.5,
                                  onUbah: (v) => _ubah({'jarak_kolom': v})),
                            const _Catatan(
                                'Line = jumlah stiker berdampingan dalam satu baris gulungan. Lihat '
                                'gulungannya: 1 stiker per baris = 1 line, 2 stiker kiri-kanan = 2 line.'),
                          ],
                        ),
                      ),
                      Langkah(
                        nomor: 3,
                        judul: 'Samakan ukuran kertas di driver printer',
                        keterangan:
                            'Ukuran kertas diambil dari driver printer Windows, jadi harus sama dengan '
                            'langkah 2. Cukup sekali per ukuran gulungan.',
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                  color: AppColors.accentLight,
                                  borderRadius: BorderRadius.circular(8)),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                      'Isi di Printing Preferences > Page Setup (atau Paper / Stock):',
                                      style: TextStyle(fontSize: 12.5)),
                                  const SizedBox(height: 6),
                                  _NilaiDriver('Lebar (Width)',
                                      '${_fmt(k.lebarBaris)} mm'),
                                  _NilaiDriver('Tinggi (Height / Length)',
                                      '${_fmt(k.tinggi)} mm'),
                                  const _NilaiDriver('Orientasi', 'Portrait'),
                                  if (k.kolom > 1)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 6),
                                      child: Text(
                                          'Lebar = ${k.kolom} stiker x ${_fmt(k.lebar)} mm + '
                                          '${k.kolom - 1} celah x ${_fmt(k.jarakKolom)} mm.',
                                          style: const TextStyle(
                                              fontSize: 12,
                                              color: AppColors.textSecondary)),
                                    ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 8),
                            OutlinedButton.icon(
                              onPressed: () =>
                                  bukaSetelanPrinter(context, _printer),
                              icon: const Icon(Icons.open_in_new, size: 18),
                              label: Text(_printer == null
                                  ? 'Buka daftar printer Windows'
                                  : 'Buka Printing Preferences printer ini'),
                            ),
                            const _Catatan(
                                'Printer Zebra: setelah ganti gulungan, kalibrasi dulu: tahan tombol '
                                'feed sampai lampu berkedip 2 kali lalu lepas (atau Tools > Calibrate di '
                                'Printing Preferences).'),
                          ],
                        ),
                      ),
                      Langkah(
                        nomor: 4,
                        judul: 'Cetak tes, lalu betulkan posisi',
                        keterangan:
                            'Cetak tes mencetak bingkai hitam. Bingkai harus jatuh tepat di pinggir tiap '
                            'stiker. Kalau bergeser, klik panah ke arah isi harus dipindah (0,5 mm per klik), '
                            'lalu cetak tes lagi.',
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            FilledButton.tonalIcon(
                              onPressed: _sibuk ? null : _cetakTes,
                              icon: const Icon(Icons.print_outlined, size: 18),
                              label: const Text('Cetak Tes'),
                            ),
                            const SizedBox(height: 12),
                            _PadGeser(
                              geserX: k.geserX,
                              geserY: k.geserY,
                              onGeser: _geser,
                              onNol: () => _ubah({'geser_x': 0, 'geser_y': 0}),
                            ),
                            const SizedBox(height: 8),
                            InputAngka(
                                label: 'Jarak isi dari pinggir stiker',
                                nilai: k.tepi,
                                satuan: 'mm',
                                langkah: 0.5,
                                onUbah: (v) => _ubah({'tepi': v})),
                            const SizedBox(height: 4),
                            const MasalahUmum(daftar: _masalahStiker),
                          ],
                        ),
                      ),
                      Langkah(
                        nomor: 5,
                        judul: 'Tampilan isi stiker',
                        keterangan:
                            'Atur arah, besar tulisan, dan barcode. Pratinjau di kanan langsung berubah.',
                        terakhir: true,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const JudulKecil('Arah isi stiker'),
                            SegmentedButton<int>(
                              segments: const [
                                ButtonSegment(value: 0, label: Text('Normal')),
                                ButtonSegment(value: 90, label: Text('90° ↻')),
                                ButtonSegment(
                                    value: 180, label: Text('Terbalik')),
                                ButtonSegment(value: 270, label: Text('90° ↺')),
                              ],
                              selected: {k.putaran},
                              onSelectionChanged: (v) =>
                                  _ubah({'putaran': v.first}),
                            ),
                            const _Catatan(
                                '90°: tulisan berdiri mengikuti sisi tinggi stiker (cocok untuk stiker '
                                'yang lebih tinggi daripada lebarnya). Terbalik: kalau hasil cetak keluar terbalik.'),
                            const SizedBox(height: 10),
                            const JudulKecil('Besar tulisan'),
                            InputAngka(
                                label: 'Nama produk + merk',
                                nilai: k.ukuranNama,
                                satuan: 'pt',
                                langkah: 0.5,
                                onUbah: (v) => _ubah({'ukuran_nama': v})),
                            InputAngka(
                                label: 'Kode barcode (tulisan)',
                                nilai: k.ukuranKode,
                                satuan: 'pt',
                                langkah: 0.5,
                                onUbah: (v) => _ubah({'ukuran_kode': v})),
                            InputAngka(
                                label: 'Nama mobil',
                                nilai: k.ukuranMobil,
                                satuan: 'pt',
                                langkah: 0.5,
                                onUbah: (v) => _ubah({'ukuran_mobil': v})),
                            const _Catatan(
                                'Tulisan terpotong di pratinjau? Kecilkan angkanya.'),
                            const SizedBox(height: 10),
                            const JudulKecil('Garis barcode'),
                            InputAngka(
                                label: k.tinggiBarcode <= 0
                                    ? 'Tinggi (0 = isi sisa tempat)'
                                    : 'Tinggi',
                                nilai: k.tinggiBarcode,
                                satuan: 'mm',
                                langkah: 1,
                                onUbah: (v) => _ubah({'tinggi_barcode': v})),
                            InputAngka(
                                label: 'Lebar (dari lebar stiker)',
                                nilai: k.lebarBarcode,
                                satuan: '%',
                                langkah: 5,
                                onUbah: (v) => _ubah({'lebar_barcode': v})),
                            const _Catatan(
                                'Barcode susah discan? Perbesar lebarnya; garis yang terlalu rapat '
                                'sulit dibaca scanner.'),
                          ],
                        ),
                      ),
                      const SizedBox(height: 4),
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
                              _ubah({
                                ...KalibrasiLabel.bawaan.toJson(),
                                'nama': k.nama
                              });
                            },
                            child: const Text('Kembalikan bawaan'),
                          ),
                        ],
                      ),
                      if (_berubah)
                        const Padding(
                          padding: EdgeInsets.only(top: 6),
                          child: Text(
                              'Belum disimpan. Cetak Tes memakai nilai di atas walau belum disimpan.',
                              style: TextStyle(
                                  fontSize: 12, color: AppColors.warning)),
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

/// Ukuran gulungan stiker yang umum dipakai; klik untuk mengisi ukuran sekaligus.
class _Ukuran {
  final double lebar;
  final double tinggi;
  final int kolom;
  final Map<String, dynamic> lain;

  const _Ukuran(this.lebar, this.tinggi, this.kolom, [this.lain = const {}]);

  Map<String, dynamic> get isi => {
        'lebar': lebar,
        'tinggi': tinggi,
        'kolom': kolom,
        'jarak_kolom': 2,
        'geser_x': 0,
        'geser_y': 0,
        ...lain
      };
}

const _ukuranUmum = [
  _Ukuran(50, 40, 1),
  _Ukuran(50, 40, 2),
  _Ukuran(50, 30, 2),
  _Ukuran(40, 30, 2),
  _Ukuran(60, 30, 1),
  _Ukuran(33, 15, 3,
      {'tepi': 1, 'ukuran_nama': 5, 'ukuran_kode': 4.5, 'ukuran_mobil': 4.5}),
  _Ukuran(100, 50, 1, {'ukuran_nama': 10, 'ukuran_kode': 9, 'ukuran_mobil': 8}),
];

const _masalahStiker = [
  (
    'Isi stiker miring / terputar 90°',
    'Di driver printer orientasinya harus Portrait, dan lebar-tingginya sama dengan langkah 3 (jangan tertukar).'
  ),
  (
    'Isi jatuh di tengah dua stiker',
    'Jumlah line atau celah antar stiker belum sesuai gulungan. Cek langkah 2, lalu samakan lebar di driver '
        '(langkah 3).'
  ),
  (
    'Satu stiker dilewati / cetak loncat-loncat',
    'Printer belum dikalibrasi untuk gulungan ini. Tahan tombol feed sampai lampu berkedip 2 kali, atau Calibrate '
        'di Printing Preferences.'
  ),
  (
    'Bagian kanan atau bawah terpotong',
    'Lebar/tinggi di driver lebih kecil dari seharusnya, atau isi digeser terlalu jauh. Cek langkah 3, lalu klik '
        'tombol tengah di pad geser.'
  ),
  (
    'Cetakan pudar / garis barcode putus-putus',
    'Naikkan Darkness di Printing Preferences, atau bersihkan kepala printer.'
  ),
  ('Stiker keluar terbalik', 'Pilih arah "Terbalik" di langkah 5.'),
];

/// Kotak langkah bernomor dengan garis penghubung ke langkah berikutnya.
class Langkah extends StatelessWidget {
  final int nomor;
  final String judul;
  final String keterangan;
  final Widget child;
  final bool terakhir;

  const Langkah({
    super.key,
    required this.nomor,
    required this.judul,
    required this.keterangan,
    required this.child,
    this.terakhir = false,
  });

  @override
  Widget build(BuildContext context) {
    // Garis penghubung = garis kiri kotak isi; bulatan nomor ditumpuk di atasnya.
    return Stack(
      children: [
        Container(
          margin: const EdgeInsets.only(left: 12),
          padding: EdgeInsets.only(left: 26, bottom: terakhir ? 8 : 22),
          decoration: terakhir
              ? null
              : const BoxDecoration(
                  border: Border(
                      left: BorderSide(color: AppColors.border, width: 2))),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Text(judul,
                    style: const TextStyle(
                        fontSize: 14.5, fontWeight: FontWeight.w700)),
              ),
              const SizedBox(height: 2),
              Text(keterangan,
                  style: const TextStyle(
                      fontSize: 12.5, color: AppColors.textSecondary)),
              const SizedBox(height: 10),
              child,
            ],
          ),
        ),
        Positioned(
          left: 0,
          top: 0,
          child: Container(
            width: 26,
            height: 26,
            alignment: Alignment.center,
            decoration: const BoxDecoration(
                color: AppColors.accent, shape: BoxShape.circle),
            child: Text('$nomor',
                style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                    fontSize: 13)),
          ),
        ),
      ],
    );
  }
}

class _Catatan extends StatelessWidget {
  final String teks;

  const _Catatan(this.teks);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.only(top: 1, right: 6),
              child: Icon(Icons.info_outline,
                  size: 14, color: AppColors.textMuted),
            ),
            Expanded(
                child: Text(teks,
                    style: const TextStyle(
                        fontSize: 12, color: AppColors.textSecondary))),
          ],
        ),
      );
}

class _NilaiDriver extends StatelessWidget {
  final String label;
  final String nilai;

  const _NilaiDriver(this.label, this.nilai);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 1),
        child: Row(
          children: [
            SizedBox(
                width: 190,
                child: Text(label, style: const TextStyle(fontSize: 13))),
            Text(nilai,
                style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: AppColors.accent)),
          ],
        ),
      );
}

/// Daftar "masalah yang sering terjadi" yang bisa dibuka-tutup.
class MasalahUmum extends StatelessWidget {
  final List<(String, String)> daftar;

  const MasalahUmum({super.key, required this.daftar});

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
      child: Material(
        type: MaterialType.transparency,
        child: ExpansionTile(
          tilePadding: EdgeInsets.zero,
          childrenPadding: const EdgeInsets.only(bottom: 8),
          leading:
              const Icon(Icons.help_outline, size: 20, color: AppColors.accent),
          title: const Text(
              'Hasil cetak belum pas? Lihat masalah yang sering terjadi',
              style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppColors.accent)),
          children: [
            for (final (masalah, solusi) in daftar)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(top: 2, right: 8),
                      child: Icon(Icons.chevron_right,
                          size: 16, color: AppColors.textMuted),
                    ),
                    Expanded(
                      child: Text.rich(
                        TextSpan(children: [
                          TextSpan(
                              text: '$masalah\n',
                              style:
                                  const TextStyle(fontWeight: FontWeight.w600)),
                          TextSpan(
                              text: solusi,
                              style: const TextStyle(
                                  color: AppColors.textSecondary)),
                        ]),
                        style: const TextStyle(fontSize: 12.5, height: 1.35),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Buka Printing Preferences printer [printer] (ukuran kertas, orientasi, darkness, kalibrasi),
/// atau daftar printer Windows kalau belum dipilih.
Future<void> bukaSetelanPrinter(BuildContext context, String? printer) async {
  try {
    if (printer == null) {
      await Process.start('explorer.exe', ['ms-settings:printers']);
    } else {
      await Process.start(
          'rundll32.exe', ['printui.dll,PrintUIEntry', '/e', '/n', printer]);
    }
  } catch (e) {
    if (context.mounted) tampilkanError(context, e);
  }
}

/// Gambar arti lebar, tinggi, line, dan celah sesuai ukuran yang diisi.
class _DiagramUkuran extends StatelessWidget {
  final KalibrasiLabel k;

  const _DiagramUkuran({required this.k});

  @override
  Widget build(BuildContext context) {
    final skala = (300 / k.lebarBaris).clamp(0.8, 2.4);
    final celah = (k.jarakKolom * skala).clamp(6.0, 30.0);
    const gaya = TextStyle(
        fontSize: 11, color: AppColors.accent, fontWeight: FontWeight.w600);
    Widget stiker(bool pertama) => Container(
          width: k.lebar * skala,
          height: k.tinggi * skala,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: Colors.white,
            border: Border.all(
                color: pertama ? AppColors.accent : AppColors.textMuted,
                width: pertama ? 1.5 : 1),
            borderRadius: BorderRadius.circular(3),
          ),
          child: Icon(Icons.qr_code_2,
              size: (k.tinggi * skala * 0.45).clamp(10, 40),
              color: AppColors.textMuted),
        );
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
          color: AppColors.surfaceAlt, borderRadius: BorderRadius.circular(8)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: k.lebar * skala,
            child: Text('← lebar ${_fmt(k.lebar)} mm →',
                textAlign: TextAlign.center, style: gaya),
          ),
          const SizedBox(height: 2),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var c = 0; c < k.kolom; c++) ...[
                if (c > 0) SizedBox(width: celah),
                stiker(c == 0),
              ],
              const SizedBox(width: 6),
              RotatedBox(
                  quarterTurns: 1,
                  child: Text('← tinggi ${_fmt(k.tinggi)} mm →', style: gaya)),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            k.kolom > 1
                ? '${k.kolom} line: ${k.kolom} stiker berjajar, celah ${_fmt(k.jarakKolom)} mm di antaranya'
                : '1 line: satu stiker per baris',
            style:
                const TextStyle(fontSize: 11.5, color: AppColors.textSecondary),
          ),
        ],
      ),
    );
  }
}

/// Pad panah untuk menggeser isi stiker setelah cetak tes.
class _PadGeser extends StatelessWidget {
  final double geserX;
  final double geserY;
  final void Function(double dx, double dy) onGeser;
  final VoidCallback onNol;

  const _PadGeser(
      {required this.geserX,
      required this.geserY,
      required this.onGeser,
      required this.onNol});

  @override
  Widget build(BuildContext context) {
    Widget panah(IconData ikon, String tip, double dx, double dy) =>
        IconButton.outlined(
          tooltip: tip,
          onPressed: () => onGeser(dx, dy),
          icon: Icon(ikon, size: 20),
        );
    String arah(double v, String plus, String minus) =>
        v == 0 ? 'tengah' : '${_fmt(v.abs())} mm ke ${v > 0 ? plus : minus}';
    return Row(
      children: [
        Column(
          children: [
            panah(Icons.keyboard_arrow_up, 'Geser isi ke atas', 0, -0.5),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                panah(Icons.keyboard_arrow_left, 'Geser isi ke kiri', -0.5, 0),
                IconButton(
                    tooltip: 'Kembalikan ke tengah',
                    onPressed: onNol,
                    icon: const Icon(Icons.restart_alt)),
                panah(Icons.keyboard_arrow_right, 'Geser isi ke kanan', 0.5, 0),
              ],
            ),
            panah(Icons.keyboard_arrow_down, 'Geser isi ke bawah', 0, 0.5),
          ],
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Posisi isi sekarang',
                  style:
                      TextStyle(fontSize: 12, color: AppColors.textSecondary)),
              const SizedBox(height: 4),
              Text('Mendatar: ${arah(geserX, 'kanan', 'kiri')}',
                  style: const TextStyle(fontSize: 13)),
              Text('Tegak: ${arah(geserY, 'bawah', 'atas')}',
                  style: const TextStyle(fontSize: 13)),
              const SizedBox(height: 6),
              const Text(
                  'Contoh: bingkai tercetak terlalu ke kiri dari pinggir stiker → klik panah kanan.',
                  style:
                      TextStyle(fontSize: 12, color: AppColors.textSecondary)),
            ],
          ),
        ),
      ],
    );
  }
}

String _saranNama(KalibrasiLabel k) {
  String cm(double mm) => _fmt(mm / 10);
  return '${cm(k.lebar)}x${cm(k.tinggi)}';
}

String _fmt(double v) =>
    v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(1);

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
          decoration: BoxDecoration(
              color: const Color(0xFFF1F1F1),
              borderRadius: BorderRadius.circular(8)),
          child: SizedBox(
            width: k.lebarBaris * skala,
            height: k.tinggi * skala,
            child: gambar == null
                ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
                : DecoratedBox(
                    decoration: const BoxDecoration(color: Colors.white),
                    child: Image.memory(gambar!,
                        fit: BoxFit.fill, gaplessPlayback: true),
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
        child: Text(teks,
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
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
    if (!_fokus.hasFocus && _c.text != _fmt(widget.nilai)) {
      _c.text = _fmt(widget.nilai);
    }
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
          Expanded(
              child:
                  Text(widget.label, style: const TextStyle(fontSize: 13.5))),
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
          SizedBox(
              width: 34,
              child: Text(widget.satuan,
                  style: const TextStyle(color: AppColors.textSecondary))),
        ],
      ),
    );
  }
}
