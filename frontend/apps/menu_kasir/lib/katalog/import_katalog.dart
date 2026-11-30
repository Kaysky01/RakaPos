import 'package:excel/excel.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../util/cetak.dart';
import '../util/export_excel.dart';
import '../util/format.dart';
import '../widgets/app_table.dart';
import '../widgets/dialogs.dart';
import 'ui.dart';

/// Kolom template import (urutan dipakai kalau file tidak punya baris judul yang dikenali).
const _kolom = ['Nama Produk', 'Mobil', 'Merk', 'Sales', 'Harga Modal', 'Jumlah', 'Rak', 'Harga Pasaran'];

/// Download template Excel import katalog ke folder Downloads.
Future<String> unduhTemplateImport() => exportExcel(
      nama: 'Template Import Katalog',
      header: _kolom,
      rows: const [
        ['Kampas Rem', 'Sigra 10-15, Avanza', 'RCA', 'Andika', 45000, 7, 'A1', 80000],
        ['Lampu', 'Inova', 'YB', 'KTB', 30000, 5, 'EW', ''],
      ],
    );

class _Baris {
  final String namaProduk, mobil, merk, sales, rak;
  final int hargaModal, jumlah, hargaPasaran;
  final TextEditingController cetak;

  _Baris({
    required this.namaProduk,
    required this.mobil,
    required this.merk,
    required this.sales,
    required this.rak,
    required this.hargaModal,
    required this.jumlah,
    required this.hargaPasaran,
  }) : cetak = TextEditingController(text: '$jumlah');

  Map<String, dynamic> get json => {
        'nama_produk': namaProduk,
        'mobil': mobil,
        'merk': merk,
        'sales': sales,
        'harga_modal': hargaModal,
        'jumlah': jumlah,
        'rak': rak,
        'harga_pasaran': hargaPasaran,
      };
}

String _teks(Data? d) {
  final v = d?.value;
  if (v == null) return '';
  if (v is double && v == v.roundToDouble()) return v.toInt().toString();
  return v.toString().trim();
}

/// Angka dari sel: angka asli Excel, atau teks seperti "Rp 45.000" / "45,000".
int _angka(Data? d) {
  final v = d?.value;
  if (v is num) return v.round();
  return int.tryParse(_teks(d).replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
}

/// Baca file .xlsx: sheet pertama, baris judul dicocokkan dengan nama kolom template (tidak peka huruf besar/kecil).
List<_Baris> _baca(List<int> bytes) {
  final excel = Excel.decodeBytes(bytes);
  if (excel.tables.isEmpty) return [];
  final rows = excel.tables.values.first.rows;
  if (rows.isEmpty) return [];

  // Posisi kolom: dari baris judul kalau ada, kalau tidak pakai urutan template.
  final judul = rows.first.map((c) => _teks(c).toLowerCase()).toList();
  final adaJudul = judul.contains('nama produk');
  int posisi(String nama) {
    final i = judul.indexOf(nama.toLowerCase());
    return adaJudul ? i : _kolom.indexOf(nama);
  }

  final idx = {for (final k in _kolom) k: posisi(k)};
  Data? sel(List<Data?> r, String k) {
    final i = idx[k]!;
    return i < 0 || i >= r.length ? null : r[i];
  }

  final out = <_Baris>[];
  for (final r in rows.skip(adaJudul ? 1 : 0)) {
    final nama = _teks(sel(r, 'Nama Produk'));
    final merk = _teks(sel(r, 'Merk'));
    if (nama.isEmpty && merk.isEmpty) continue; // baris kosong
    out.add(_Baris(
      namaProduk: nama,
      mobil: _teks(sel(r, 'Mobil')),
      merk: merk,
      sales: _teks(sel(r, 'Sales')),
      rak: _teks(sel(r, 'Rak')).toUpperCase(),
      hargaModal: _angka(sel(r, 'Harga Modal')),
      jumlah: _angka(sel(r, 'Jumlah')),
      hargaPasaran: _angka(sel(r, 'Harga Pasaran')),
    ));
  }
  return out;
}

/// Pilih file Excel → "Input barang & Cetak Barcode" → konfirmasi → stok masuk & cetak → "Lokasi Barang" → Selesai.
/// Mengembalikan true kalau ada stok yang masuk.
Future<bool> importKatalog(BuildContext context, ApiService api) async {
  final file = await openFile(acceptedTypeGroups: [const XTypeGroup(label: 'Excel', extensions: ['xlsx'])]);
  if (file == null || !context.mounted) return false;
  List<_Baris> baris;
  try {
    baris = _baca(await file.readAsBytes());
  } catch (e) {
    if (context.mounted) tampilkanError(context, 'File tidak bisa dibaca. Pastikan formatnya .xlsx sesuai template. ($e)');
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
    if (!await konfirmasi(context, judul: 'Apakah Sudah Benar?', ya: 'Ya, input stok & Print Barcode',
        pesan: '${baris.length} baris barang masuk ke stok toko. Nama yang belum ada di Setting Nama dibuat otomatis.')) {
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
      final cetak = [
        for (var i = 0; i < label.length; i++)
          _Masuk(
            stokId: label[i]['stok_id'] as String,
            label: LabelBarcode(
              nama: label[i]['nama'] as String,
              mobil: label[i]['mobil'] as String? ?? '',
              merk: label[i]['merk'] as String,
              barcode: label[i]['barcode'] as String,
              rak: label[i]['rak'] as String? ?? '',
              jumlah: int.tryParse(baris[i].cetak.text) ?? 0,
            ),
          ),
      ];
      if (!mounted) return;
      String? gagal;
      try {
        await cetakLabel([for (final m in cetak) m.label]);
      } catch (e) {
        gagal = '$e';
      }
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _DialogLokasi(api: widget.api, masuk: cetak, gagalCetak: gagal),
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
    return Dialog(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 1180, maxHeight: MediaQuery.of(context).size.height * 0.92),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Text('Input barang & Cetak Barcode', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                  const SizedBox(width: 12),
                  Expanded(child: TeksKecil('${widget.namaFile} · ${baris.length} baris · modal ${rupiah(totalModal)}')),
                ],
              ),
              const SizedBox(height: 4),
              const TeksKecil('Jumlah barcode yang dicetak bisa diedit. Stok baru masuk setelah klik "Input stok & Print Barcode".'),
              if (_error != null)
                Container(
                  margin: const EdgeInsets.only(top: 12),
                  padding: const EdgeInsets.all(10),
                  color: const Color(0xFFFEE2E2),
                  child: Text(_error!, style: const TextStyle(color: Color(0xFFB91C1C))),
                ),
              const SizedBox(height: 12),
              Flexible(
                child: AppTable<_Baris>(
                  shrinkWrap: true,
                  kolom: const [
                    Kolom('Nama', flex: 3),
                    Kolom('Mobil', flex: 3),
                    Kolom('Merk', flex: 2),
                    Kolom('Sales', flex: 2),
                    Kolom('Harga Modal', flex: 2, align: TextAlign.right),
                    Kolom('Jumlah', flex: 1, align: TextAlign.center),
                    Kolom('Barcode Dicetak', flex: 2, align: TextAlign.center),
                    Kolom('Rak', flex: 1, align: TextAlign.center),
                  ],
                  rows: baris,
                  sel: (b, _) => [
                    Sel(b.namaProduk.isEmpty ? '(kosong)' : b.namaProduk, tebal: true),
                    Sel(b.mobil.isEmpty ? '-' : b.mobil),
                    Sel(b.merk.isEmpty ? '(kosong)' : b.merk),
                    Sel(b.sales.isEmpty ? '-' : b.sales),
                    Sel(rupiah(b.hargaModal)),
                    Sel('${b.jumlah}', warna: b.jumlah < 1 ? const Color(0xFFDC2626) : null),
                    SizedBox(
                      height: 34,
                      child: TextField(
                        controller: b.cetak,
                        textAlign: TextAlign.center,
                        keyboardType: TextInputType.number,
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                        decoration: const InputDecoration(isDense: true, contentPadding: EdgeInsets.symmetric(vertical: 8)),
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
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : const Icon(Icons.print_outlined, size: 18),
                    label: const Text('Input stok & Print Barcode'),
                  ),
                  const SizedBox(width: 12),
                  OutlinedButton(onPressed: _loading ? null : () => Navigator.pop(context, false), child: const Text('Batal')),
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
                shrinkWrap: true,
                kolom: const [
                  Kolom('Nama', flex: 3),
                  Kolom('Mobil', flex: 3),
                  Kolom('Merk', flex: 2),
                  Kolom('Jumlah', flex: 1, align: TextAlign.center),
                  Kolom('Kode Barcode', flex: 3),
                  Kolom('No Rak', flex: 2, align: TextAlign.center),
                ],
                rows: widget.masuk,
                sel: (m, _) => [
                  Sel(m.label.nama, tebal: true),
                  Sel(m.label.mobil.isEmpty ? '-' : m.label.mobil),
                  Sel(m.label.merk),
                  Sel('${m.label.jumlah}'),
                  Sel(m.label.barcode, warna: AppColors.accent),
                  _edit
                      ? SizedBox(
                          height: 34,
                          child: TextField(
                            controller: m.rak,
                            textAlign: TextAlign.center,
                            textCapitalization: TextCapitalization.characters,
                            decoration: const InputDecoration(isDense: true, contentPadding: EdgeInsets.symmetric(vertical: 8)),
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
          onPressed: () => cetakLabel([for (final m in widget.masuk) m.label]).catchError((Object e) {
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
