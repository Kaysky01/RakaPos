import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../util/format.dart';
import '../widgets/app_table.dart';
import '../widgets/dialogs.dart';

/// Retur Barang Sales (PDF hal. 27, 31, 46). Mengembalikan true kalau retur tersimpan.
Future<bool> dialogReturSales(BuildContext context, ApiService api, {String cari = ''}) async =>
    await showDialog<bool>(context: context, builder: (_) => _DialogRetur(api: api, awal: cari)) ?? false;

class _Batch {
  final Map<String, dynamic> d;
  bool cek = false;
  final TextEditingController qty = TextEditingController(text: '1');

  _Batch(this.d);

  String get id => d['stok_masuk_id'] as String;
  int get sisa => (d['sisa'] as num).toInt();
  int get harga => (d['harga_satuan'] as num).toInt();
  int get jumlah => int.tryParse(qty.text) ?? 0;
}

class _DialogRetur extends StatefulWidget {
  final ApiService api;
  final String awal;

  const _DialogRetur({required this.api, required this.awal});

  @override
  State<_DialogRetur> createState() => _DialogReturState();
}

class _DialogReturState extends State<_DialogRetur> {
  late final _q = TextEditingController(text: widget.awal);
  Timer? _debounce;
  List<_Batch> _hasil = [];
  final Map<String, _Batch> _dipilih = {};
  String _metode = 'cash';
  bool _loading = false;
  bool _simpan = false;

  @override
  void initState() {
    super.initState();
    _cari(pilihSatu: widget.awal.isNotEmpty);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _q.dispose();
    for (final b in {..._hasil, ..._dipilih.values}) {
      b.qty.dispose();
    }
    super.dispose();
  }

  Future<void> _cari({bool pilihSatu = false}) async {
    setState(() => _loading = true);
    try {
      final d =
          (await widget.api.get('/retur-sales', query: {'q': _q.text.trim()}) as List).cast<Map<String, dynamic>>();
      if (!mounted) return;
      setState(() {
        // Batch yang sudah diceklis tetap dipakai objeknya supaya jumlah retur yang diketik tidak hilang.
        _hasil = [for (final x in d) _dipilih[x['stok_masuk_id']] ?? _Batch(x)];
        if (pilihSatu && _hasil.length == 1) {
          _hasil.first.cek = true;
          _dipilih[_hasil.first.id] = _hasil.first;
        }
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        tampilkanError(context, e);
      }
    }
  }

  int get _total => _dipilih.values.fold(0, (s, b) => s + b.jumlah * b.harga);

  Future<void> _retur() async {
    final pilih = _dipilih.values.toList();
    if (pilih.isEmpty) {
      tampilkanError(context, 'Ceklis barang yang diretur');
      return;
    }
    for (final b in pilih) {
      if (b.jumlah < 1 || b.jumlah > b.sisa) {
        tampilkanError(context, 'Jumlah retur ${b.d['nama']} ${b.d['merk']} harus 1–${b.sisa}');
        return;
      }
    }
    final ket = switch (_metode) {
      'bon' => 'Mengurangi hutang di nota sales',
      'transfer' => 'Uang kembali lewat transfer',
      _ => 'Uang kembali cash ke kas toko',
    };
    if (!await konfirmasi(context,
        judul: 'Apakah Sudah Benar?',
        ya: 'Ya, Retur',
        pesan: '${pilih.length} barang · ${rupiah(_total)}\n$ket. Stok barang berkurang.')) {
      return;
    }
    setState(() => _simpan = true);
    try {
      await widget.api.post('/retur-sales', {
        'metode': _metode,
        'items': [
          for (final b in pilih) {'stok_masuk_id': b.id, 'qty': b.jumlah}
        ],
      });
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() => _simpan = false);
        tampilkanError(context, e);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 1150, maxHeight: MediaQuery.of(context).size.height * 0.9),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Text('Retur Barang Sales', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                  const Spacer(),
                  IconButton(onPressed: _simpan ? null : () => Navigator.pop(context), icon: const Icon(Icons.close)),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _q,
                autofocus: widget.awal.isEmpty,
                onChanged: (_) {
                  _debounce?.cancel();
                  _debounce = Timer(const Duration(milliseconds: 300), _cari);
                },
                decoration: InputDecoration(
                  hintText: 'Pencarian: barcode, sales, nama barang, mobil, merk, no nota',
                  prefixIcon: const Icon(Icons.search, size: 20),
                  suffixIcon: _loading
                      ? const Padding(
                          padding: EdgeInsets.all(12),
                          child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)))
                      : null,
                ),
              ),
              const SizedBox(height: 12),
              Flexible(
                child: AppTable<_Batch>(
                  shrinkWrap: true,
                  kolom: const [
                    Kolom('Ceklis', flex: 1, align: TextAlign.center),
                    Kolom('Barang', flex: 3),
                    Kolom('Mobil', flex: 3),
                    Kolom('Merk', flex: 2),
                    Kolom('Harga Satuan', flex: 2, align: TextAlign.right),
                    Kolom('Kode Barcode', flex: 2),
                    Kolom('Sales', flex: 2),
                    Kolom('Tanggal Masuk', flex: 2),
                    Kolom('Jumlah', flex: 1, align: TextAlign.center),
                    Kolom('Jumlah Retur', flex: 2, align: TextAlign.center),
                  ],
                  rows: _hasil,
                  kosong: 'Tidak ada stok yang cocok',
                  warnaBaris: (b) => b.cek ? const Color(0xFFF0F6FF) : null,
                  sel: (b, _) => [
                    Checkbox(
                      value: b.cek,
                      onChanged: (v) => setState(() {
                        b.cek = v ?? false;
                        if (b.cek) {
                          _dipilih[b.id] = b;
                        } else {
                          _dipilih.remove(b.id);
                        }
                      }),
                    ),
                    Sel('${b.d['nama']}', tebal: true),
                    Sel('${b.d['mobil']}'),
                    Sel('${b.d['merk']}'),
                    Sel(angka(b.harga)),
                    Sel('${b.d['barcode']}', warna: AppColors.accent),
                    Sel('${b.d['sales']}'),
                    Sel(tanggal(b.d['tanggal_masuk'])),
                    Sel('${b.sisa}'),
                    SizedBox(
                      width: 80,
                      child: TextField(
                        controller: b.qty,
                        enabled: b.cek,
                        textAlign: TextAlign.center,
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                        onChanged: (_) => setState(() {}),
                        decoration:
                            const InputDecoration(contentPadding: EdgeInsets.symmetric(horizontal: 6, vertical: 8)),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Text('Total Harga Retur : ${rupiah(_total)}',
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
              const SizedBox(height: 10),
              Row(
                children: [
                  const Text('Metode pembayaran :  '),
                  SegmentedButton<String>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: 'cash', label: Text('Cash')),
                      ButtonSegment(value: 'transfer', label: Text('Transfer')),
                      ButtonSegment(value: 'bon', label: Text('Barang masih hutang (bon)')),
                    ],
                    selected: {_metode},
                    onSelectionChanged: (s) => setState(() => _metode = s.first),
                  ),
                  const Spacer(),
                  TextButton(onPressed: _simpan ? null : () => Navigator.pop(context), child: const Text('Batal')),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: _simpan ? null : _retur,
                    child: _simpan
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : const Text('Retur'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
