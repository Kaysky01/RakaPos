import 'dart:async';

import 'package:flutter/material.dart';

import '../laporan/ui.dart';
import '../penjualan/penjualan_dialogs.dart' show PilihKategoriCustomer;
import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../util/format.dart';
import '../widgets/app_table.dart';
import '../widgets/dialogs.dart';

/// Popup Daftar Customer (PDF Laporan & Pembukuan): tabel customer toko, Tambah, dan Edit/Hapus per baris.
Future<void> dialogDaftarCustomer(BuildContext context, ApiService api) =>
    showDialog<void>(context: context, builder: (_) => _DaftarCustomer(api: api));

class _DaftarCustomer extends StatefulWidget {
  final ApiService api;

  const _DaftarCustomer({required this.api});

  @override
  State<_DaftarCustomer> createState() => _DaftarCustomerState();
}

class _DaftarCustomerState extends State<_DaftarCustomer> {
  final _q = TextEditingController();
  Timer? _debounce;
  List<Map<String, dynamic>> _data = const [];
  bool _loading = true;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _muat();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _q.dispose();
    super.dispose();
  }

  Future<void> _muat() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final d = await widget.api.get('/customer/daftar', query: {'q': _q.text.trim()});
      if (mounted) setState(() => _data = daftar(d));
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _form([Map<String, dynamic>? c]) async {
    final ok = await showDialog<bool>(context: context, builder: (_) => _FormCustomer(api: widget.api, customer: c));
    if (ok != true || !mounted) return;
    tampilkanInfo(context, c == null ? 'Customer ditambahkan' : 'Customer diperbarui');
    _muat();
  }

  Future<void> _hapus(Map<String, dynamic> c) async {
    if (!await konfirmasiHapus(context,
        judul: 'Apakah Yakin ingin dihapus ?', pesan: '${c['nama']} (${c['no_member']})')) {
      return;
    }
    try {
      await widget.api.delete('/customer/${c['id']}');
      if (!mounted) return;
      tampilkanInfo(context, 'Customer dihapus');
      _muat();
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    }
  }

  Future<void> _aksi(Map<String, dynamic> c, Offset posisi) async {
    final pilih = await menuAksi<String>(context, posisi, const [('edit', 'Edit'), ('hapus', 'Hapus')]);
    if (!mounted) return;
    switch (pilih) {
      case 'edit':
        await _form(c);
      case 'hapus':
        await _hapus(c);
    }
  }

  String _isi(Object? v) => (v as String?)?.isNotEmpty == true ? v! : '-';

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
                  const Text('Daftar Customer', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                  const SizedBox(width: 12),
                  Text('${_data.length} customer',
                      style: const TextStyle(fontSize: 13, color: AppColors.textSecondary)),
                  const Spacer(),
                  FilledButton.icon(
                    onPressed: () => _form(),
                    icon: const Icon(Icons.person_add_alt_1_outlined, size: 17),
                    label: const Text('Tambah Customer'),
                  ),
                  const SizedBox(width: 8),
                  IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close)),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _q,
                autofocus: true,
                onChanged: (_) {
                  _debounce?.cancel();
                  _debounce = Timer(const Duration(milliseconds: 300), _muat);
                },
                decoration: InputDecoration(
                  hintText: 'Cari nama, no member, no telp, alamat',
                  prefixIcon: const Icon(Icons.search, size: 20),
                  suffixIcon: _loading
                      ? const Padding(
                          padding: EdgeInsets.all(12),
                          child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)))
                      : null,
                ),
              ),
              const SizedBox(height: 12),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Center(child: TextButton(onPressed: _muat, child: Text('$_error  ·  Coba lagi'))),
                )
              else
                Flexible(
                  child: Panel(
                    child: AppTable<Map<String, dynamic>>(
                      shrinkWrap: true,
                      kolom: const [
                        Kolom('Nama', flex: 3),
                        Kolom('No member', flex: 2),
                        Kolom('Alamat', flex: 3),
                        Kolom('Nomor Telpon', flex: 2),
                        Kolom('Catatan', flex: 3),
                        Kolom('Sisa hutang', flex: 2, align: TextAlign.right),
                        Kolom('Lokasi Toko Terdaftar', flex: 2),
                        Kolom('Tanggal Terdaftar', flex: 2),
                      ],
                      rows: _data,
                      kosong: _q.text.isEmpty ? 'Belum ada customer' : 'Tidak ada customer yang cocok',
                      onTapRow: _aksi,
                      sel: (c, _) => [
                        Sel('${c['nama']}', tebal: true),
                        Sel('${c['no_member']}'),
                        Sel(_isi(c['alamat'])),
                        Sel(_isi(c['telp'])),
                        Sel(_isi(c['catatan'])),
                        nInt(c['sisa_hutang']) > 0
                            ? selAngka(rupiah(nInt(c['sisa_hutang'])), warna: AppColors.error)
                            : selAngka('-', warna: AppColors.textMuted),
                        Sel('${c['toko']}'),
                        Sel(tanggal(c['terdaftar'])),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Tambah Customer / Edit Customer: Nama, Alamat, No Telp, Catatan.
class _FormCustomer extends StatefulWidget {
  final ApiService api;
  final Map<String, dynamic>? customer;

  const _FormCustomer({required this.api, this.customer});

  @override
  State<_FormCustomer> createState() => _FormCustomerState();
}

class _FormCustomerState extends State<_FormCustomer> {
  late final _nama = TextEditingController(text: widget.customer?['nama'] as String?);
  late final _alamat = TextEditingController(text: widget.customer?['alamat'] as String?);
  late final _telp = TextEditingController(text: widget.customer?['telp'] as String?);
  late final _catatan = TextEditingController(text: widget.customer?['catatan'] as String?);
  late String _kategori = widget.customer?['kategori'] as String? ?? 'umum';
  bool _loading = false;

  bool get _edit => widget.customer != null;

  @override
  void dispose() {
    for (final c in [_nama, _alamat, _telp, _catatan]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _simpan() async {
    if (_nama.text.trim().isEmpty) {
      tampilkanError(context, 'Nama customer wajib diisi');
      return;
    }
    setState(() => _loading = true);
    final body = {
      'nama': _nama.text.trim(),
      'alamat': _alamat.text,
      'telp': _telp.text,
      'catatan': _catatan.text,
      'kategori': _kategori,
    };
    try {
      if (_edit) {
        await widget.api.put('/customer/${widget.customer!['id']}', body);
      } else {
        await widget.api.post('/customer', body);
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        tampilkanError(context, e);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return FormDialog(
      judul: _edit ? 'Edit Customer' : 'Tambah Customer',
      labelAksi: _edit ? 'Edit' : 'Tambah',
      loading: _loading,
      onAksi: _simpan,
      child: Column(
        children: [
          FieldBaris(
              label: 'Nama',
              child: TextField(controller: _nama, autofocus: true, textCapitalization: TextCapitalization.words)),
          FieldBaris(label: 'Alamat', child: TextField(controller: _alamat)),
          FieldBaris(label: 'No Telp', child: TextField(controller: _telp, keyboardType: TextInputType.phone)),
          FieldBaris(
            label: 'Kategori',
            child:
                PilihKategoriCustomer(api: widget.api, nilai: _kategori, onUbah: (k) => setState(() => _kategori = k)),
          ),
          FieldBaris(label: 'Catatan', child: TextField(controller: _catatan, maxLines: 2, minLines: 1)),
        ],
      ),
    );
  }
}
