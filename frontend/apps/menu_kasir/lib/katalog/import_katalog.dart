import 'package:excel/excel.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../util/angka_excel.dart';
import '../util/cetak.dart';
import '../util/format.dart';
import '../widgets/app_table.dart';
import '../widgets/dialogs.dart';
import 'template_import.dart';
import 'ui.dart';

/// Kolom template import (urutan dipakai kalau file tidak punya baris judul yang dikenali).
/// Semua boleh kosong kecuali Nama Produk.
const _kolom = [
  'Nama Produk', 'Kata Kunci', 'Mobil', 'Tahun', 'Type', 'Merk', 'Jumlah Stok', 'Stok Ideal', 'Stok Ideal Minimal', //
  'Sales', 'Modal', 'Harga Pasaran Umum', 'Harga Pasaran Lainnya', 'Harga Pasaran Per Mobil',
  'Kode Barcode', 'SKU', 'No Rak', 'Note',
];

/// Judul kolom lain yang juga dikenali (template versi lama / ketikan bebas).
const _alias = {
  'nama': 'Nama Produk',
  'nama barang': 'Nama Produk',
  'produk': 'Nama Produk',
  'kata kunci produk': 'Kata Kunci',
  'tahun mobil': 'Tahun',
  'tipe': 'Type',
  'tipe mobil': 'Type',
  'jumlah': 'Jumlah Stok',
  'stok': 'Jumlah Stok',
  'harga modal': 'Modal',
  'harga pasaran': 'Harga Pasaran Umum',
  'pasaran': 'Harga Pasaran Umum',
  'pasaran umum': 'Harga Pasaran Umum',
  'pasaran lainnya': 'Harga Pasaran Lainnya',
  'pasaran per mobil': 'Harga Pasaran Per Mobil',
  'stok minimal': 'Stok Ideal Minimal',
  'rak': 'No Rak',
  'barcode': 'Kode Barcode',
  'catatan': 'Note',
  'keterangan': 'Note',
};

/// Download template Excel import katalog (berwarna, bertabel, dengan sheet Panduan) ke folder Downloads.
Future<String> unduhTemplateImport() => unduhTemplateImportRapi();

class _Baris {
  final String namaProduk, kataKunci, mobil, tahunMobil, tipeMobil, merk, sales, rak, kodeBarcode, sku, note;
  final int hargaModal, jumlah, hargaPasaran, barisExcel;
  final int? stokIdeal, stokIdealMinimal;
  final List<({String nama, int harga})> hargaLain, hargaMobil;
  final TextEditingController cetak;

  _Baris({
    required this.namaProduk,
    required this.mobil,
    required this.tahunMobil,
    required this.tipeMobil,
    required this.kataKunci,
    required this.merk,
    required this.sales,
    required this.rak,
    required this.kodeBarcode,
    required this.sku,
    required this.note,
    required this.hargaModal,
    required this.jumlah,
    required this.hargaPasaran,
    required this.stokIdeal,
    required this.stokIdealMinimal,
    required this.hargaLain,
    required this.hargaMobil,
    required this.barisExcel,
  }) : cetak = TextEditingController(text: jumlah > 0 ? '$jumlah' : '');

  /// Ada harga 1-999 rupiah: hampir pasti kurang tiga nol.
  bool get hargaJanggal =>
      [hargaModal, hargaPasaran, for (final h in hargaLain) h.harga, for (final h in hargaMobil) h.harga].any(_janggal);

  static bool _janggal(int h) => h > 0 && h < 1000;

  Map<String, dynamic> get json => {
        'nama_produk': namaProduk,
        'mobil': mobil,
        'tahun_mobil': tahunMobil,
        'tipe_mobil': tipeMobil,
        'kata_kunci': kataKunci,
        'merk': merk,
        'sales': sales,
        'harga_modal': hargaModal,
        'jumlah': jumlah,
        'rak': rak,
        'harga_pasaran': hargaPasaran,
        'harga_lain': [
          for (final h in hargaLain) {'nama': h.nama, 'harga': h.harga}
        ],
        'harga_mobil': [
          for (final h in hargaMobil) {'nama': h.nama, 'harga': h.harga}
        ],
        'stok_ideal': stokIdeal,
        'stok_ideal_minimal': stokIdealMinimal,
        'baris_excel': barisExcel,
        'kode_barcode': kodeBarcode,
        'sku': sku,
        'note': note,
      };
}

String _teks(Data? d) {
  final v = d?.value;
  if (v == null) return '';
  if (v is double && v == v.roundToDouble()) return v.toInt().toString();
  return v.toString().trim();
}

/// Isi file yang salah (pesannya langsung ditampilkan ke user).
class _SalahIsi implements Exception {
  final String pesan;
  const _SalahIsi(this.pesan);
}

/// Baca file .xlsx: sheet pertama, baris judul dicocokkan dengan nama kolom template (tidak peka huruf besar/kecil).
List<_Baris> _baca(List<int> bytes) {
  final excel = Excel.decodeBytes(bytes);
  if (excel.tables.isEmpty) return [];
  final rows = excel.tables.values.first.rows;
  if (rows.isEmpty) return [];
  final angka = bacaAngkaExcel(bytes);

  String normal(String s) => s.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();
  List<String> judulBaris(List<Data?> r) => r.map((c) {
        final n = normal(_teks(c));
        return normal(_alias[n] ?? n);
      }).toList();
  // Baris judul kolom dicari di 10 baris pertama: template baru punya judul & pita grup di atasnya.
  // Dipilih baris yang paling banyak cocok dengan nama kolom (pita grup "PRODUK" juga cocok ke Nama Produk).
  final dikenal = {for (final k in _kolom) normal(k)};
  var barisJudul = -1, skorTerbaik = 0;
  for (var i = 0; i < rows.length && i < 10; i++) {
    final j = judulBaris(rows[i]);
    if (!j.contains('nama produk')) continue;
    final skor = j.where(dikenal.contains).length;
    if (skor > skorTerbaik) {
      barisJudul = i;
      skorTerbaik = skor;
    }
  }
  final adaJudul = barisJudul >= 0;
  final judul = adaJudul ? judulBaris(rows[barisJudul]) : const <String>[];
  int posisi(String nama) => adaJudul ? judul.indexOf(normal(nama)) : _kolom.indexOf(nama);

  final idx = {for (final k in _kolom) k: posisi(k)};

  final out = <_Baris>[];
  var namaAtas = '';
  for (var i = adaJudul ? barisJudul + 1 : 0; i < rows.length; i++) {
    final r = rows[i];
    AngkaExcel? asli(String k) =>
        idx[k]! < 0 ? null : angka[CellIndex.indexByColumnRow(columnIndex: idx[k]!, rowIndex: i).cellId];
    String teks(String k) {
      final a = asli(k)?.nilai;
      if (a != null) return a == a.roundToDouble() ? '${a.round()}' : '$a';
      final c = idx[k]!;
      return c < 0 || c >= r.length ? '' : _teks(r[c]);
    }

    /// Kolom Tahun / Type: ditolak kalau Excel sudah mengubah ketikannya jadi tanggal (isi aslinya hilang).
    String bukanTanggal(String k) {
      if (asli(k)?.tanggal ?? false) {
        throw _SalahIsi('Baris ${i + 1}, kolom $k: Excel mengubah isinya menjadi tanggal. Ubah format selnya ke Teks '
            'lalu ketik ulang, atau pakai template terbaru.');
      }
      return teks(k);
    }

    int? jumlah(String k) => asli(k)?.nilai.round() ?? angkaDariTeks(teks(k));
    int harga(String k) {
      final a = asli(k);
      if (a == null) return angkaDariTeks(teks(k)) ?? 0;
      return (a.ribuan ? a.nilai * 1000 : a.nilai).round();
    }

    /// Kolom "nama harga, nama harga". [tanpaNama]: nama yang dipakai kalau selnya hanya berisi satu angka.
    List<({String nama, int harga})> daftar(String k, String contoh, [String tanpaNama = '']) {
      final t = teks(k);
      if (t.isEmpty) return const [];
      if (tanpaNama.isNotEmpty && RegExp(r'^(rp\.?\s*)?\d[\d.,]*$', caseSensitive: false).hasMatch(t)) {
        return [(nama: tanpaNama, harga: harga(k))];
      }
      return bacaNamaHarga(t) ??
          (throw _SalahIsi('Baris ${i + 1}, kolom $k: "$t" tidak bisa dibaca. Tulis nama lalu harganya, mis. $contoh'));
    }

    var nama = teks('Nama Produk');
    if (nama.isEmpty && r.every((c) => _teks(c).isEmpty)) continue; // baris kosong
    // Nama dikosongkan = sama dengan barang di atasnya. Hanya kalau ada mobil / merk, supaya baris lain yang
    // kebetulan terisi (mis. jumlah total) tidak ikut jadi barang.
    if (nama.isEmpty && (teks('Mobil').isNotEmpty || teks('Merk').isNotEmpty)) nama = namaAtas;
    if (nama.isNotEmpty) namaAtas = nama;
    out.add(_Baris(
      namaProduk: nama,
      mobil: teks('Mobil'),
      tahunMobil: bukanTanggal('Tahun'),
      tipeMobil: bukanTanggal('Type'),
      kataKunci: teks('Kata Kunci'),
      merk: teks('Merk'),
      sales: teks('Sales'),
      rak: teks('No Rak').toUpperCase(),
      kodeBarcode: teks('Kode Barcode').toUpperCase(),
      sku: teks('SKU'),
      note: teks('Note'),
      hargaModal: harga('Modal'),
      jumlah: jumlah('Jumlah Stok') ?? 0,
      hargaPasaran: harga('Harga Pasaran Umum'),
      stokIdeal: jumlah('Stok Ideal'),
      stokIdealMinimal: jumlah('Stok Ideal Minimal'),
      hargaLain: daftar('Harga Pasaran Lainnya', '"Bengkel 75000, Grosir 70000"'),
      hargaMobil: daftar('Harga Pasaran Per Mobil', '"Sigra 80000, Avanza 85000"', teks('Mobil')),
      barisExcel: i + 1,
    ));
  }
  return out;
}

/// Untuk tes: nama produk yang terbaca dari file import.
@visibleForTesting
List<String> namaTerbacaImport(List<int> bytes) => [for (final b in _baca(bytes)) b.namaProduk];

/// Untuk tes: isi tiap baris seperti yang dikirim ke server.
@visibleForTesting
List<Map<String, dynamic>> barisTerbacaImport(List<int> bytes) => [for (final b in _baca(bytes)) b.json];

/// Pilih file Excel → "Input barang & Cetak Barcode" → konfirmasi → masuk katalog/stok & cetak → "Lokasi Barang" → Selesai.
/// Mengembalikan true kalau ada data yang masuk.
Future<bool> importKatalog(BuildContext context, ApiService api) async {
  final file = await openFile(acceptedTypeGroups: [
    const XTypeGroup(label: 'Excel', extensions: ['xlsx'])
  ]);
  if (file == null || !context.mounted) return false;
  List<_Baris> baris;
  try {
    baris = _baca(await file.readAsBytes());
  } on _SalahIsi catch (e) {
    if (context.mounted) tampilkanError(context, e.pesan);
    return false;
  } catch (e) {
    if (context.mounted) {
      tampilkanError(context, 'File tidak bisa dibaca. Pastikan formatnya .xlsx sesuai template. ($e)');
    }
    return false;
  }
  if (!context.mounted) return false;
  if (baris.isEmpty) {
    tampilkanError(context, 'Tidak ada barang di file ini');
    return false;
  }
  return await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _DialogImport(api: api, baris: baris, namaFile: file.name),
      ) ??
      false;
}

/// Lebih dari ini: tabel memenuhi popup dan baris dibuat saat digulir saja, supaya import ribuan baris tetap ringan.
const _barisRingkas = 50;

class _DialogImport extends StatefulWidget {
  final ApiService api;
  final List<_Baris> baris;
  final String namaFile;

  const _DialogImport({required this.api, required this.baris, required this.namaFile});

  @override
  State<_DialogImport> createState() => _DialogImportState();
}

class _DialogImportState extends State<_DialogImport> {
  bool _loading = false;
  String? _error;

  @override
  void dispose() {
    for (final b in widget.baris) {
      b.cetak.dispose();
    }
    super.dispose();
  }

  Future<void> _input() async {
    final baris = widget.baris;
    final berStok = baris.where((b) => b.jumlah > 0).length;
    if (!await konfirmasi(context,
        judul: 'Apakah Sudah Benar?',
        ya: 'Ya, input stok & Print Barcode',
        pesan: '${baris.length} baris masuk ke katalog${berStok > 0 ? ', $berStok di antaranya dengan stok' : ''}. '
            'Nama yang belum ada di Daftar Nama dibuat otomatis.')) {
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final hasil = await widget.api.post('/katalog/import', {
        'rows': [for (final b in baris) b.json],
      }) as Map<String, dynamic>;
      final label = (hasil['label'] as List).cast<Map<String, dynamic>>();
      final masuk = [
        for (final l in label)
          _Masuk(
            stokId: l['stok_id'] as String,
            label: LabelBarcode(
              nama: l['nama'] as String,
              mobil: l['mobil'] as String? ?? '',
              merk: l['merk'] as String,
              barcode: l['barcode'] as String,
              rak: l['rak'] as String? ?? '',
              jumlah: int.tryParse(baris[(l['baris'] as num).toInt()].cetak.text) ?? 0,
            ),
          ),
      ];
      if (!mounted) return;
      if (masuk.isEmpty) {
        // Hanya data katalog (tanpa stok): tidak ada label untuk dicetak.
        tampilkanInfo(context, '${hasil['masuk']} baris masuk katalog (tanpa stok)');
        Navigator.pop(context, true);
        return;
      }
      String? gagal;
      final dicetak = [
        for (final m in masuk)
          if (m.label.jumlah > 0) m.label
      ];
      if (dicetak.isNotEmpty) {
        try {
          await cetakLabel(dicetak);
        } catch (e) {
          gagal = '$e';
        }
      }
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _DialogLokasi(api: widget.api, masuk: masuk, gagalCetak: gagal),
      );
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e.message;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final baris = widget.baris;
    final totalModal = baris.fold<int>(0, (s, b) => s + b.hargaModal * b.jumlah);
    final janggal = baris.where((b) => b.hargaJanggal).map((b) => b.barisExcel).toList();
    Color? warnaHarga(int h) => _Baris._janggal(h) ? const Color(0xFFDC2626) : null;
    String tambahan(_Baris b) =>
        [...b.hargaLain, ...b.hargaMobil].map((h) => '${h.nama} ${rupiah(h.harga)}').join(', ');
    String ideal(_Baris b) => [
          b.stokIdeal == null ? 'otomatis' : '${b.stokIdeal}',
          if (b.stokIdealMinimal != null) '(min ${b.stokIdealMinimal})',
        ].join(' ');
    // "Panther New, Avanza" + "0, 2015" + "2.5, 0" → "Panther New 2.5, Avanza 2015" (0 = tidak ada).
    String mobil(_Baris b) {
      final nama = b.mobil.split(RegExp(r',(?!\d)')).map((x) => x.trim()).where((x) => x.isNotEmpty).toList();
      String isi(String kolom, int i) {
        final v = kolom.split(',').map((x) => x.trim()).toList();
        final x = v.length == nama.length ? v[i] : kolom.trim();
        return x == '0' || x == '-' ? '' : x;
      }

      return [
        for (var i = 0; i < nama.length; i++)
          [nama[i], isi(b.tahunMobil, i), isi(b.tipeMobil, i)].where((x) => x.isNotEmpty).join(' '),
      ].join(', ');
    }

    return Dialog(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 1280, maxHeight: MediaQuery.of(context).size.height * 0.92),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Text('Input barang & Cetak Barcode',
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                  const SizedBox(width: 12),
                  Expanded(
                      child: TeksKecil('${widget.namaFile} · ${baris.length} baris · modal ${rupiah(totalModal)}')),
                ],
              ),
              const SizedBox(height: 4),
              const TeksKecil('Jumlah barcode yang dicetak bisa diedit. Baris tanpa jumlah stok hanya masuk katalog. '
                  'Data baru masuk setelah klik "Input stok & Print Barcode".'),
              if (_error != null)
                Container(
                  margin: const EdgeInsets.only(top: 12),
                  padding: const EdgeInsets.all(10),
                  color: const Color(0xFFFEE2E2),
                  child: Text(_error!, style: const TextStyle(color: Color(0xFFB91C1C))),
                ),
              if (janggal.isNotEmpty)
                Container(
                  margin: const EdgeInsets.only(top: 12),
                  padding: const EdgeInsets.all(10),
                  color: const Color(0xFFFEF3C7),
                  child: Text(
                      'Ada harga di bawah Rp 1.000 (baris Excel ${janggal.take(10).join(', ')}${janggal.length > 10 ? ', ...' : ''}). '
                      'Cek lagi, mungkin kurang tiga nol.',
                      style: const TextStyle(color: Color(0xFF92400E))),
                ),
              const SizedBox(height: 12),
              Flexible(
                child: AppTable<_Baris>(
                  shrinkWrap: baris.length <= _barisRingkas,
                  kolom: const [
                    Kolom('Nama', flex: 3),
                    Kolom('Mobil', flex: 3),
                    Kolom('Merk', flex: 2),
                    Kolom('Sales', flex: 2),
                    Kolom('Modal', flex: 2, align: TextAlign.right),
                    Kolom('Pasaran Umum', flex: 2, align: TextAlign.right),
                    Kolom('Lainnya / Per Mobil', flex: 3),
                    Kolom('Stok', flex: 2, align: TextAlign.center),
                    Kolom('Ideal', flex: 2, align: TextAlign.center),
                    Kolom('Kode Barcode', flex: 2),
                    Kolom('Dicetak', flex: 2, align: TextAlign.center),
                    Kolom('Rak', flex: 1, align: TextAlign.center),
                  ],
                  rows: baris,
                  sel: (b, _) => [
                    Sel(b.namaProduk.isEmpty ? '(kosong)' : b.namaProduk,
                        tebal: true, warna: b.namaProduk.isEmpty ? const Color(0xFFDC2626) : null),
                    Sel(mobil(b).isEmpty ? '-' : mobil(b)),
                    Sel(b.merk.isEmpty ? '-' : b.merk),
                    Sel(b.sales.isEmpty ? '-' : b.sales),
                    Sel(b.hargaModal == 0 ? '-' : rupiah(b.hargaModal), warna: warnaHarga(b.hargaModal)),
                    Sel(b.hargaPasaran == 0 ? '-' : rupiah(b.hargaPasaran), warna: warnaHarga(b.hargaPasaran)),
                    Sel(tambahan(b).isEmpty ? '-' : tambahan(b)),
                    Sel(b.jumlah == 0 ? '-' : '${b.jumlah}'),
                    Sel(ideal(b), warna: b.stokIdeal == null ? AppColors.textMuted : null),
                    Sel(b.jumlah == 0 ? '-' : (b.kodeBarcode.isEmpty ? 'otomatis' : b.kodeBarcode),
                        warna: b.kodeBarcode.isEmpty ? AppColors.textMuted : AppColors.accent),
                    b.jumlah == 0
                        ? const Sel('-')
                        : SizedBox(
                            height: 34,
                            child: TextField(
                              controller: b.cetak,
                              textAlign: TextAlign.center,
                              keyboardType: TextInputType.number,
                              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                              decoration: const InputDecoration(
                                  isDense: true, contentPadding: EdgeInsets.symmetric(vertical: 8)),
                            ),
                          ),
                    Sel(b.rak.isEmpty ? '-' : b.rak, tebal: true),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  FilledButton.icon(
                    onPressed: _loading ? null : _input,
                    icon: _loading
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : const Icon(Icons.print_outlined, size: 18),
                    label: const Text('Input stok & Print Barcode'),
                  ),
                  const SizedBox(width: 12),
                  OutlinedButton(
                      onPressed: _loading ? null : () => Navigator.pop(context, false), child: const Text('Batal')),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Masuk {
  final String stokId;
  final LabelBarcode label;
  final TextEditingController rak;

  _Masuk({required this.stokId, required this.label}) : rak = TextEditingController(text: label.rak);
}

/// "Lokasi Barang": barang yang baru masuk beserta raknya; rak bisa diedit sebelum Selesai.
class _DialogLokasi extends StatefulWidget {
  final ApiService api;
  final List<_Masuk> masuk;
  final String? gagalCetak;

  const _DialogLokasi({required this.api, required this.masuk, this.gagalCetak});

  @override
  State<_DialogLokasi> createState() => _DialogLokasiState();
}

class _DialogLokasiState extends State<_DialogLokasi> {
  bool _edit = false;
  bool _loading = false;

  @override
  void dispose() {
    for (final m in widget.masuk) {
      m.rak.dispose();
    }
    super.dispose();
  }

  Future<void> _selesai() async {
    if (!await konfirmasi(context, judul: 'Apakah Sudah Selesai?', ya: 'Ya, Selesai')) return;
    final ubah = widget.masuk.where((m) => m.rak.text.trim().toUpperCase() != m.label.rak).toList();
    if (ubah.isNotEmpty) {
      setState(() => _loading = true);
      try {
        for (final m in ubah) {
          await widget.api.put('/stok/${m.stokId}', {'rak': m.rak.text.trim().toUpperCase()});
        }
      } catch (e) {
        if (mounted) {
          setState(() => _loading = false);
          tampilkanError(context, e);
        }
        return;
      }
    }
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Row(
        children: [
          const Text('Lokasi Barang'),
          const Spacer(),
          OutlinedButton.icon(
            onPressed: () => setState(() => _edit = !_edit),
            icon: Icon(_edit ? Icons.check : Icons.edit_outlined, size: 16),
            label: Text(_edit ? 'Selesai edit' : 'Edit Rak'),
          ),
        ],
      ),
      content: SizedBox(
        width: 820,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.gagalCetak != null)
              Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(10),
                color: const Color(0xFFFEE2E2),
                child: Text('Stok sudah masuk, tapi barcode gagal dicetak: ${widget.gagalCetak}',
                    style: const TextStyle(color: Color(0xFFB91C1C))),
              ),
            Flexible(
              child: AppTable<_Masuk>(
                shrinkWrap: widget.masuk.length <= _barisRingkas,
                kolom: const [
                  Kolom('Nama', flex: 3),
                  Kolom('Mobil', flex: 3),
                  Kolom('Merk', flex: 2),
                  Kolom('Jumlah', flex: 2, align: TextAlign.center),
                  Kolom('Kode Barcode', flex: 3),
                  Kolom('No Rak', flex: 2, align: TextAlign.center),
                ],
                rows: widget.masuk,
                sel: (m, _) => [
                  Sel(m.label.nama, tebal: true),
                  Sel(m.label.mobil.isEmpty ? '-' : m.label.mobil),
                  Sel(m.label.merk),
                  Sel('${m.label.jumlah}'),
                  Sel(barcodeTerbaca(m.label.barcode), warna: AppColors.accent),
                  _edit
                      ? SizedBox(
                          height: 34,
                          child: TextField(
                            controller: m.rak,
                            textAlign: TextAlign.center,
                            textCapitalization: TextCapitalization.characters,
                            decoration:
                                const InputDecoration(isDense: true, contentPadding: EdgeInsets.symmetric(vertical: 8)),
                          ),
                        )
                      : Sel(m.rak.text.trim().isEmpty ? '-' : m.rak.text.trim().toUpperCase(), tebal: true),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton.icon(
          onPressed: () => cetakLabel([
            for (final m in widget.masuk)
              if (m.label.jumlah > 0) m.label
          ]).catchError((Object e) {
            if (context.mounted) tampilkanError(context, 'Gagal cetak: $e');
          }),
          icon: const Icon(Icons.print_outlined),
          label: const Text('Cetak ulang barcode'),
        ),
        FilledButton(onPressed: _loading ? null : _selesai, child: const Text('Selesai')),
      ],
    );
  }
}
