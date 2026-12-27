import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../katalog/ui.dart' show minHurufCari;
import '../laporan/ui.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../util/format.dart';
import '../widgets/app_table.dart';
import '../widgets/dialogs.dart';

/// Retur Barang Customer (PDF Pembukuan). Mengembalikan true kalau retur tersimpan.
/// Stok kembali ke toko; cash/transfer mengurangi saldo kas, bon memotong hutang nota asal.
Future<bool> dialogReturCustomer(BuildContext context, ApiService api) async =>
    await showDialog<Object>(context: context, builder: (_) => _DialogReturCustomer(api: api)) != null;

/// Retur dari layar penjualan (PDF hal. 3): tidak langsung dijalankan, dikirim ke kasir untuk di-ACC.
/// Mengembalikan permintaan yang tersimpan ({id, total, status}) atau null kalau dibatalkan.
Future<Map<String, dynamic>?> dialogMintaRetur(BuildContext context, ApiService api, {required String terminal}) async {
  final hasil =
      await showDialog<Object>(context: context, builder: (_) => _DialogReturCustomer(api: api, terminal: terminal));
  return hasil is Map<String, dynamic> ? hasil : null;
}

class _Item {
  final Map<String, dynamic> d;
  bool cek = false;
  final TextEditingController qty = TextEditingController(text: '1');

  _Item(this.d);

  String get id => d['penjualan_item_id'] as String;
  int get bisa => nInt(d['bisa_retur']);
  int get harga => nInt(d['harga_satuan']);
  int get jumlah => int.tryParse(qty.text) ?? 0;
  bool get notaBon => d['metode_nota'] == 'bon' && nInt(d['sisa_hutang']) > 0;
}

class _DialogReturCustomer extends StatefulWidget {
  final ApiService api;

  /// Diisi kalau dibuka dari layar penjualan: retur menunggu ACC kasir komputer ini.
  final String? terminal;

  const _DialogReturCustomer({required this.api, this.terminal});

  @override
  State<_DialogReturCustomer> createState() => _DialogReturCustomerState();
}

class _DialogReturCustomerState extends State<_DialogReturCustomer> {
  final _q = TextEditingController();
  Timer? _debounce;
  List<_Item> _hasil = [];
  final Map<String, _Item> _dipilih = {};
  String _metode = 'cash';
  bool _loading = false;
  bool _simpan = false;

  bool get _sudahCari => _q.text.trim().length >= minHurufCari;

  @override
  void dispose() {
    _debounce?.cancel();
    _q.dispose();
    for (final b in {..._hasil, ..._dipilih.values}) {
      b.qty.dispose();
    }
    super.dispose();
  }

  Future<void> _cari() async {
    final q = _q.text.trim();
    if (!_sudahCari) {
      // Belum dicari: transaksi tidak ditampilkan, hanya barang yang sudah diceklis.
      setState(() {
        _hasil = _dipilih.values.toList();
        _loading = false;
      });
      return;
    }
    setState(() => _loading = true);
    try {
      final d = (await widget.api.get('/retur-customer', query: {'q': q}) as List).cast<Map<String, dynamic>>();
      // Pencarian sudah diganti / dikosongkan selama menunggu jawaban.
      if (!mounted || q != _q.text.trim()) return;
      setState(() {
        // Barang yang sudah diceklis tetap dipakai objeknya supaya jumlah retur yang diketik tidak hilang.
        _hasil = [for (final x in d) _dipilih[x['penjualan_item_id']] ?? _Item(x)];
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
      if (b.jumlah < 1 || b.jumlah > b.bisa) {
        tampilkanError(context, 'Jumlah retur ${b.d['nama']} ${b.d['merk']} harus 1–${b.bisa}');
        return;
      }
      if (_metode == 'bon' && !b.notaBon) {
        tampilkanError(
            context, '${b.d['nama']} ${b.d['merk']} bukan dari nota bon yang belum lunas; pilih Cash atau Transfer');
        return;
      }
    }
    final ket = switch (_metode) {
      'bon' => 'Memotong hutang customer di nota asal',
      'transfer' => 'Uang dikembalikan lewat transfer (saldo rekening berkurang)',
      _ => 'Uang dikembalikan cash (saldo cash berkurang)',
    };
    final minta = widget.terminal != null;
    if (!await konfirmasi(context,
        judul: 'Apakah Sudah Benar ?',
        ya: minta ? 'Ya, Kirim ke Kasir' : 'Ya, Retur',
        pesan: '${pilih.length} barang · ${rupiah(_total)}\n$ket. Stok barang kembali ke toko.'
            '${minta ? '\n\nRetur dijalankan setelah di-ACC kasir.' : ''}')) {
      return;
    }
    setState(() => _simpan = true);
    try {
      final body = {
        'metode': _metode,
        'items': [
          for (final b in pilih) {'penjualan_item_id': b.id, 'qty': b.jumlah}
        ],
        if (minta) 'terminal': widget.terminal,
      };
      final hasil = await widget.api.post(minta ? '/retur-customer/minta' : '/retur-customer', body);
      if (mounted) Navigator.pop(context, minta ? hasil as Map<String, dynamic> : true);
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
        constraints: BoxConstraints(maxWidth: 1200, maxHeight: MediaQuery.of(context).size.height * 0.9),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Text('Retur Barang Customer', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                  const Spacer(),
                  IconButton(onPressed: _simpan ? null : () => Navigator.pop(context), icon: const Icon(Icons.close)),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _q,
                autofocus: true,
                onChanged: (_) {
                  _debounce?.cancel();
                  _debounce = Timer(const Duration(milliseconds: 300), _cari);
                },
                decoration: InputDecoration(
                  hintText: 'Pencarian: barcode, nama barang, mobil, merk, no nota, customer',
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
                child: AppTable<_Item>(
                  shrinkWrap: true,
                  kolom: const [
                    Kolom('Ceklis', lebar: 76, align: TextAlign.center),
                    Kolom('Barang', flex: 3),
                    Kolom('Mobil', flex: 3),
                    Kolom('Merk', flex: 2),
                    Kolom('Harga Satuan', flex: 2, align: TextAlign.right),
                    Kolom('Kode Barcode', flex: 2),
                    Kolom('Customer', flex: 2),
                    Kolom('Waktu transaksi', flex: 2),
                    Kolom('Jumlah', lebar: 76, align: TextAlign.center),
                    Kolom('Jumlah Retur', flex: 2, align: TextAlign.center),
                  ],
                  rows: _hasil,
                  kosong: _sudahCari
                      ? (_loading ? 'Mencari...' : 'Tidak ada barang terjual yang cocok')
                      : 'Cari dulu barang yang mau diretur (minimal $minHurufCari huruf)',
                  warnaBaris: (b) => b.cek ? const Color(0xFFF0F6FF) : null,
                  sel: (b, _) => [
                    Checkbox(
                      value: b.cek,
                      onChanged: (v) => setState(() {
                        b.cek = v ?? false;
                        if (b.cek) {
                          _dipilih[b.id] = b;
                          // Barang dari bon yang belum lunas: otomatis "Customer belum bayar (bon)" (PDF hal. 3).
                          if (_dipilih.length == 1) _metode = b.notaBon ? 'bon' : (_metode == 'bon' ? 'cash' : _metode);
                        } else {
                          _dipilih.remove(b.id);
                        }
                      }),
                    ),
                    Sel('${b.d['nama']}', tebal: true),
                    Sel('${b.d['mobil']}'),
                    Sel('${b.d['merk']}'),
                    selAngka(angka(b.harga)),
                    Sel('${b.d['barcode']}', warna: AppColors.accent),
                    Sel(b.notaBon ? '${b.d['customer']} (bon)' : '${b.d['customer']}'),
                    Sel(waktu(b.d['waktu'])),
                    Tooltip(
                      message: nInt(b.d['sudah_retur']) > 0
                          ? 'Terjual ${b.d['qty']}, sudah diretur ${b.d['sudah_retur']}'
                          : '',
                      child: Text('${b.bisa}', textAlign: TextAlign.center),
                    ),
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
                      ButtonSegment(value: 'bon', label: Text('Customer belum bayar (bon)')),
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
                        : Text(widget.terminal != null ? 'Kirim ke Kasir' : 'Retur'),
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
