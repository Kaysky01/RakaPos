import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/api_service.dart';
import '../theme/app_theme.dart';
import 'modal_tertutup.dart';
import '../util/format.dart';
import '../widgets/dialogs.dart';
import 'models.dart';

Future<List<ItemJual>> cariItemDialog(BuildContext context, ApiService api,
        {String query = '', bool blurModal = true}) async =>
    await showDialog<List<ItemJual>>(
        context: context, builder: (_) => _CariItemDialog(api: api, awal: query, blurModal: blurModal)) ??
    const [];

class _CariItemDialog extends StatefulWidget {
  final ApiService api;
  final String awal;
  final bool blurModal;

  const _CariItemDialog({required this.api, required this.awal, required this.blurModal});

  @override
  State<_CariItemDialog> createState() => _CariItemDialogState();
}

class _CariItemDialogState extends State<_CariItemDialog> {
  late final _q = TextEditingController(text: widget.awal);
  Timer? _debounce;
  List<ItemJual> _hasil = [];
  final Map<String, ItemJual> _dipilih = {};
  int _sorot = 0;
  bool _loading = false;
  String? _error;
  bool _modeBarcode = false;
  bool get _blur => widget.blurModal;

  @override
  void initState() {
    super.initState();
    _cari();
  }

  /// Mode barcode: kode persis (hasil scan / ketik lengkap) lalu Enter; barang langsung diceklis.
  Future<void> _cariBarcode() async {
    final kode = _q.text.trim();
    if (kode.isEmpty) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final it = ItemJual.fromJson(
          await widget.api.get('/penjualan/barcode/${Uri.encodeComponent(kode)}') as Map<String, dynamic>);
      if (!mounted) return;
      setState(() {
        _hasil = [it, ..._hasil.where((h) => h.produkMerkId != it.produkMerkId)];
        _sorot = 0;
        if (it.stok > 0) _dipilih[it.produkMerkId] = it;
      });
      _q.clear();
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _q.dispose();
    super.dispose();
  }

  void _onUbah(String _) {
    _debounce?.cancel();
    if (_modeBarcode) return;
    _debounce = Timer(const Duration(milliseconds: 300), _cari);
  }

  Future<void> _cari() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await widget.api.get('/penjualan/cari', query: {'q': _q.text.trim()});
      if (!mounted) return;
      setState(() {
        _hasil = [for (final j in (data as List? ?? const [])) ItemJual.fromJson(j as Map<String, dynamic>)];
        _sorot = 0;
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    if (e.logicalKey == LogicalKeyboardKey.enter && HardwareKeyboard.instance.isControlPressed) {
      _masukkan();
      return KeyEventResult.handled;
    }
    if (_hasil.isEmpty) return KeyEventResult.ignored;
    if (e.logicalKey == LogicalKeyboardKey.arrowDown) {
      setState(() => _sorot = (_sorot + 1).clamp(0, _hasil.length - 1));
      return KeyEventResult.handled;
    }
    if (e.logicalKey == LogicalKeyboardKey.arrowUp) {
      setState(() => _sorot = (_sorot - 1).clamp(0, _hasil.length - 1));
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _toggle(ItemJual item) {
    if (item.stok <= 0) return;
    setState(() {
      if (_dipilih.remove(item.produkMerkId) == null) _dipilih[item.produkMerkId] = item;
    });
  }

  bool get _semuaTerpilih {
    final bisa = _hasil.where((i) => i.stok > 0);
    return bisa.isNotEmpty && bisa.every((i) => _dipilih.containsKey(i.produkMerkId));
  }

  void _toggleSemua() {
    final pilih = !_semuaTerpilih;
    setState(() {
      for (final i in _hasil.where((i) => i.stok > 0)) {
        if (pilih) {
          _dipilih[i.produkMerkId] = i;
        } else {
          _dipilih.remove(i.produkMerkId);
        }
      }
    });
  }

  void _masukkan() {
    if (_dipilih.isEmpty) return;
    Navigator.pop(context, _dipilih.values.toList());
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: SizedBox(
        width: 960,
        height: 560,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Text('Cari Item', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                  const Spacer(),
                  SegmentedButton<bool>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: false, icon: Icon(Icons.search, size: 16), label: Text('Nama / kata kunci')),
                      ButtonSegment(value: true, icon: Icon(Icons.qr_code_scanner, size: 16), label: Text('Barcode')),
                    ],
                    selected: {_modeBarcode},
                    onSelectionChanged: (v) => setState(() {
                      _modeBarcode = v.first;
                      _q.clear();
                      _error = null;
                    }),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Focus(
                onKeyEvent: _onKey,
                child: TextField(
                  controller: _q,
                  autofocus: true,
                  onChanged: _onUbah,
                  onSubmitted: (_) {
                    if (_modeBarcode) {
                      _cariBarcode();
                    } else if (_hasil.isNotEmpty) {
                      _toggle(_hasil[_sorot]);
                    }
                  },
                  decoration: InputDecoration(
                    hintText: _modeBarcode
                        ? 'Scan atau ketik barcode lengkap, lalu Enter'
                        : 'Nama barang, mobil, merk, barcode, atau kata kunci',
                    prefixIcon: Icon(_modeBarcode ? Icons.qr_code_scanner : Icons.search, size: 20),
                  ),
                ),
              ),
              const SizedBox(height: 4),
              const Text('↑ ↓ sorot · Enter ceklis · Ctrl+Enter masukkan ke keranjang · Esc tutup',
                  style: TextStyle(fontSize: 11.5, color: AppColors.textMuted)),
              const SizedBox(height: 12),
              _HeaderCari(
                semua: _semuaTerpilih,
                onSemua: _hasil.isEmpty ? null : _toggleSemua,
              ),
              Expanded(child: _isi()),
              const SizedBox(height: 12),
              Row(
                children: [
                  Text(
                    _dipilih.isEmpty ? 'Belum ada barang diceklis' : '${_dipilih.length} barang diceklis',
                    style: const TextStyle(fontSize: 13, color: AppColors.textSecondary),
                  ),
                  if (_dipilih.isNotEmpty)
                    TextButton(onPressed: () => setState(_dipilih.clear), child: const Text('Kosongkan')),
                  const Spacer(),
                  TextButton(onPressed: () => Navigator.pop(context), child: const Text('Batal')),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    onPressed: _dipilih.isEmpty ? null : _masukkan,
                    icon: const Icon(Icons.add_shopping_cart, size: 18),
                    label: Text(_dipilih.isEmpty ? 'Masukkan ke keranjang' : 'Masukkan ${_dipilih.length} barang'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _isi() {
    if (_loading && _hasil.isEmpty) return const Center(child: CircularProgressIndicator());
    if (_error != null) return Center(child: Text(_error!, style: const TextStyle(color: Color(0xFFDC2626))));
    if (_hasil.isEmpty) {
      return const Center(child: Text('Barang tidak ditemukan', style: TextStyle(color: AppColors.textMuted)));
    }
    return ListView.builder(
      itemCount: _hasil.length,
      itemBuilder: (_, i) {
        final it = _hasil[i];
        final habis = it.stok <= 0;
        final dicek = _dipilih.containsKey(it.produkMerkId);
        return InkWell(
          onTap: habis ? null : () => _toggle(it),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            decoration: BoxDecoration(
              color: i == _sorot
                  ? AppColors.accentSurface
                  : dicek
                      ? const Color(0xFFF0F6FF)
                      : (i.isOdd ? AppColors.surfaceAlt : AppColors.surface),
              border: Border(
                left: BorderSide(color: i == _sorot ? AppColors.accent : Colors.transparent, width: 3),
                bottom: const BorderSide(color: AppColors.border, width: 0.6),
              ),
            ),
            child: Row(
              children: [
                SizedBox(
                  width: _lebarCek,
                  child: Checkbox(
                    value: dicek,
                    visualDensity: VisualDensity.compact,
                    onChanged: habis ? null : (_) => _toggle(it),
                  ),
                ),
                Expanded(
                  flex: 4,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Nama + 7 kode barcode (produk+mobil+merk); 4 kode sales / acak dipilih lewat popup.
                      Text(it.nama, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                      if (it.barcodeNota.isNotEmpty)
                        Text(it.barcodeNota,
                            style:
                                const TextStyle(fontSize: 12, fontFamily: 'Consolas', color: AppColors.textSecondary)),
                    ],
                  ),
                ),
                Expanded(flex: 2, child: Text(it.merk, style: const TextStyle(fontSize: 13))),
                Expanded(
                    flex: 3,
                    child: Text(it.mobil, style: const TextStyle(fontSize: 13), overflow: TextOverflow.ellipsis)),
                Expanded(
                  child: Text(
                    habis ? 'Habis' : angka(it.stok),
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      fontSize: 13,
                      color: habis ? const Color(0xFFDC2626) : AppColors.textPrimary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                Expanded(
                  flex: 2,
                  child: Builder(builder: (_) {
                    final m = Text(
                      '${it.modalKode ?? '-'}\n${tanggal(it.modalTanggal)}',
                      textAlign: TextAlign.right,
                      style: const TextStyle(fontSize: 12.5, height: 1.25),
                    );
                    return ModalTertutup(tutup: _blur, child: m);
                  }),
                ),
                Expanded(
                  flex: 2,
                  child: Text(
                    it.teksPasaran(it.hargaPasaran),
                    textAlign: TextAlign.right,
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
                Expanded(
                  flex: 2,
                  child: Text(
                    (it.rak ?? '').isEmpty ? '-' : it.rak!,
                    textAlign: TextAlign.right,
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

const _lebarCek = 40.0;

class _HeaderCari extends StatelessWidget {
  final bool semua;
  final VoidCallback? onSemua;

  const _HeaderCari({required this.semua, required this.onSemua});

  @override
  Widget build(BuildContext context) {
    const s = TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.white);
    return Container(
      color: const Color(0xFF1E293B),
      padding: const EdgeInsets.fromLTRB(13, 4, 10, 4),
      child: Row(
        children: [
          SizedBox(
            width: _lebarCek,
            child: Checkbox(
              value: semua,
              visualDensity: VisualDensity.compact,
              side: const BorderSide(color: Colors.white70, width: 1.5),
              onChanged: onSemua == null ? null : (_) => onSemua!(),
            ),
          ),
          const Expanded(flex: 4, child: Text('Nama Produk', style: s)),
          const Expanded(flex: 2, child: Text('Merk', style: s)),
          const Expanded(flex: 3, child: Text('Mobil', style: s)),
          const Expanded(child: Text('Stok', style: s, textAlign: TextAlign.right)),
          const Expanded(
            flex: 2,
            child: Text('Modal', style: s, textAlign: TextAlign.right),
          ),
          const Expanded(flex: 2, child: Text('Pasaran', style: s, textAlign: TextAlign.right)),
          const Expanded(flex: 2, child: Text('No Rak', style: s, textAlign: TextAlign.right)),
        ],
      ),
    );
  }
}

/// `null` = dibatalkan; `(customer: null)` = kembali ke Reguler.
Future<({Customer? customer})?> pilihCustomerDialog(BuildContext context, ApiService api) =>
    showDialog<({Customer? customer})>(context: context, builder: (_) => _PilihCustomerDialog(api: api));

class _PilihCustomerDialog extends StatefulWidget {
  final ApiService api;

  const _PilihCustomerDialog({required this.api});

  @override
  State<_PilihCustomerDialog> createState() => _PilihCustomerDialogState();
}

class _PilihCustomerDialogState extends State<_PilihCustomerDialog> {
  final _q = TextEditingController();
  Timer? _debounce;
  List<Customer> _hasil = [];
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _cari();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _q.dispose();
    super.dispose();
  }

  Future<void> _cari() async {
    setState(() => _loading = true);
    try {
      final data = await widget.api.get('/customer', query: {'q': _q.text.trim()});
      if (!mounted) return;
      setState(
          () => _hasil = [for (final j in (data as List? ?? const [])) Customer.fromJson(j as Map<String, dynamic>)]);
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _tambah() async {
    final c = await showDialog<Customer>(context: context, builder: (_) => _TambahCustomerDialog(api: widget.api));
    if (c != null && mounted) Navigator.pop(context, (customer: c));
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: SizedBox(
        width: 640,
        height: 500,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Text('Pilih Customer', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                  const Spacer(),
                  TextButton(onPressed: () => Navigator.pop(context, (customer: null)), child: const Text('Umum')),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    onPressed: _tambah,
                    icon: const Icon(Icons.person_add_alt, size: 18),
                    label: const Text('Tambah Customer'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _q,
                autofocus: true,
                onChanged: (_) {
                  _debounce?.cancel();
                  _debounce = Timer(const Duration(milliseconds: 300), _cari);
                },
                onSubmitted: (_) {
                  if (_hasil.isNotEmpty) Navigator.pop(context, (customer: _hasil.first));
                },
                decoration: const InputDecoration(
                  hintText: 'Cari nama, no member, atau telp',
                  prefixIcon: Icon(Icons.search, size: 20),
                ),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: _loading && _hasil.isEmpty
                    ? const Center(child: CircularProgressIndicator())
                    : _hasil.isEmpty
                        ? const Center(
                            child: Text('Customer tidak ditemukan', style: TextStyle(color: AppColors.textMuted)))
                        : ListView.separated(
                            itemCount: _hasil.length,
                            separatorBuilder: (_, __) => const Divider(height: 1),
                            itemBuilder: (_, i) {
                              final c = _hasil[i];
                              return ListTile(
                                dense: true,
                                title: Text(c.nama, style: const TextStyle(fontWeight: FontWeight.w600)),
                                subtitle: Text([
                                  c.noMember,
                                  if ((c.telp ?? '').isNotEmpty) c.telp!,
                                  if ((c.alamat ?? '').isNotEmpty) c.alamat!
                                ].join(' · ')),
                                onTap: () => Navigator.pop(context, (customer: c)),
                              );
                            },
                          ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TambahCustomerDialog extends StatefulWidget {
  final ApiService api;

  const _TambahCustomerDialog({required this.api});

  @override
  State<_TambahCustomerDialog> createState() => _TambahCustomerDialogState();
}

class _TambahCustomerDialogState extends State<_TambahCustomerDialog> {
  final _nama = TextEditingController();
  final _alamat = TextEditingController();
  final _telp = TextEditingController();
  final _catatan = TextEditingController();
  String _kategori = 'umum';
  bool _loading = false;

  @override
  void dispose() {
    for (final c in [_nama, _alamat, _telp, _catatan]) {
      c.dispose();
    }
    super.dispose();
  }

  String? _isi(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();

  Future<void> _simpan() async {
    if (_nama.text.trim().isEmpty) {
      tampilkanError(context, 'Nama customer wajib diisi');
      return;
    }
    setState(() => _loading = true);
    try {
      final data = await widget.api.post('/customer', {
        'nama': _nama.text.trim(),
        'alamat': _isi(_alamat),
        'telp': _isi(_telp),
        'catatan': _isi(_catatan),
        'kategori': _kategori,
      });
      if (mounted) Navigator.pop(context, Customer.fromJson(data as Map<String, dynamic>));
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
      judul: 'Tambah Customer',
      labelAksi: 'Tambah',
      loading: _loading,
      onAksi: _simpan,
      child: Column(
        children: [
          FieldBaris(label: 'Nama', child: TextField(controller: _nama, autofocus: true)),
          FieldBaris(label: 'Alamat', child: TextField(controller: _alamat)),
          FieldBaris(label: 'No Telp', child: TextField(controller: _telp, keyboardType: TextInputType.phone)),
          FieldBaris(
            label: 'Kategori',
            child:
                PilihKategoriCustomer(api: widget.api, nilai: _kategori, onUbah: (k) => setState(() => _kategori = k)),
          ),
          FieldBaris(label: 'Catatan', child: TextField(controller: _catatan, maxLines: 2)),
        ],
      ),
    );
  }
}

Future<Jasa?> tambahJasaDialog(BuildContext context) =>
    showDialog<Jasa>(context: context, builder: (_) => const _TambahJasaDialog());

class _TambahJasaDialog extends StatefulWidget {
  const _TambahJasaDialog();

  @override
  State<_TambahJasaDialog> createState() => _TambahJasaDialogState();
}

class _TambahJasaDialogState extends State<_TambahJasaDialog> {
  final _ket = TextEditingController();
  final _nominal = TextEditingController();

  @override
  void dispose() {
    _ket.dispose();
    _nominal.dispose();
    super.dispose();
  }

  void _simpan() {
    final n = parseRupiah(_nominal.text);
    if (_ket.text.trim().isEmpty || n <= 0) {
      tampilkanError(context, 'Isi keterangan dan nominal jasa');
      return;
    }
    Navigator.pop(context, Jasa(_ket.text.trim(), n));
  }

  @override
  Widget build(BuildContext context) {
    return FormDialog(
      judul: 'Tambah Jasa',
      labelAksi: 'Tambah',
      lebar: 420,
      onAksi: _simpan,
      child: Column(
        children: [
          FieldBaris(
            label: 'Keterangan',
            child: TextField(
                controller: _ket,
                autofocus: true,
                decoration: const InputDecoration(hintText: 'mis. Pasang kampas rem')),
          ),
          FieldBaris(
            label: 'Nominal',
            child: TextField(
              controller: _nominal,
              inputFormatters: [RibuanFormatter()],
              textAlign: TextAlign.right,
              decoration: const InputDecoration(prefixText: 'Rp '),
              onSubmitted: (_) => _simpan(),
            ),
          ),
        ],
      ),
    );
  }
}

/// Detail barang di keranjang: nama lengkap, modal terbaru, pasaran, bengkel, stok, rak.
Future<void> detailItemDialog(BuildContext context, ItemJual it, {required bool blurModal}) {
  Widget baris(String label, Widget nilai) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(width: 130, child: Text(label, style: const TextStyle(color: AppColors.textSecondary))),
            Expanded(child: nilai),
          ],
        ),
      );
  Text teks(String s, {bool tebal = false}) =>
      Text(s, style: TextStyle(fontWeight: tebal ? FontWeight.w700 : FontWeight.w500));
  final modal = teks('${it.modalKode ?? '-'}  ·  ${tanggal(it.modalTanggal)}', tebal: true);

  return showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(it.nama, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            baris('Merk', teks(it.merk)),
            baris('Mobil', teks(it.mobil.isEmpty ? '-' : it.mobil)),
            baris('Barcode', teks(it.barcodeGabung)),
            baris('Rak', teks((it.rak ?? '').isEmpty ? '-' : it.rak!)),
            baris('Stok', teks('${it.stok}')),
            const Divider(height: 20),
            baris('Modal terbaru', ModalTertutup(tutup: blurModal, child: modal)),
            baris('Harga pasaran',
                teks('${it.teksPasaran(it.hargaPasaran)}  ·  ${tanggal(it.hargaPasaranTanggal)}', tebal: true)),
            for (final h in it.hargaTambahan) baris('Harga ${h.$1}', teks(it.teksPasaran(h.$2), tebal: true)),
            for (final h in it.hargaMobil) baris('Harga ${h.$1}', teks(it.teksPasaran(h.$2), tebal: true)),
            if ((it.note ?? '').trim().isNotEmpty) ...[
              const Divider(height: 20),
              baris('Catatan', teks(it.note!.trim())),
            ],
          ],
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Tutup'))],
    ),
  );
}

/// Pilihan kategori customer (dropdown): Umum (bawaan) + daftar Setting Nama > Pasaran.
class PilihKategoriCustomer extends StatefulWidget {
  final ApiService api;
  final String nilai;
  final ValueChanged<String> onUbah;

  const PilihKategoriCustomer({super.key, required this.api, required this.nilai, required this.onUbah});

  @override
  State<PilihKategoriCustomer> createState() => _PilihKategoriCustomerState();
}

class _PilihKategoriCustomerState extends State<PilihKategoriCustomer> {
  List<String> _lain = const [];

  @override
  void initState() {
    super.initState();
    _muat();
  }

  Future<void> _muat() async {
    try {
      final data = await widget.api.get('/customer/kategori');
      if (mounted) setState(() => _lain = [for (final n in data as List) n as String]);
    } catch (_) {
      // Gagal memuat: tetap bisa pilih Umum / kategori yang sudah ada.
    }
  }

  @override
  Widget build(BuildContext context) {
    final pilihan = <String>['umum'];
    for (final n in [..._lain, widget.nilai]) {
      if (!pilihan.any((p) => p.toLowerCase() == n.toLowerCase())) pilihan.add(n);
    }
    // Nilai lama huruf kecil (mis. "bengkel") dicocokkan ke nama harga lainnya ("Bengkel").
    final nilai = pilihan.firstWhere((p) => p.toLowerCase() == widget.nilai.toLowerCase(), orElse: () => 'umum');
    return DropdownButtonFormField<String>(
      initialValue: nilai,
      isExpanded: true,
      items: [
        for (final p in pilihan) DropdownMenuItem(value: p, child: Text(labelKategoriCustomer(p))),
      ],
      onChanged: (v) {
        if (v != null) widget.onUbah(v);
      },
    );
  }
}

/// Popup pilih barcode untuk barang yang punya beberapa barcode (beda kode sales & acak di belakang).
/// Mengembalikan barcode yang dipilih, null = batal.
/// Tiap barcode: kode, kode modal, tanggal masuk, sisa (modal ikut tertutup kalau disembunyikan).
Future<String?> pilihBarcodeDialog(BuildContext context, ItemJual it, {required bool blurModal}) => showDialog<String>(
      context: context,
      builder: (c) => SimpleDialog(
        title: Text('Pilih barcode · ${it.nama} ${it.merk}',
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        children: [
          for (final (i, b) in it.batch.indexed)
            ListTile(
              autofocus: i == 0,
              onTap: () => Navigator.pop(c, b.$1),
              title: Row(
                children: [
                  // Lebar tetap + huruf monospace supaya kolom modal / tanggal / sisa lurus.
                  SizedBox(
                    width: 150,
                    child: Text.rich(TextSpan(children: [
                      TextSpan(
                          text: b.$1.length > 4 ? b.$1.substring(0, b.$1.length - 4) : '',
                          style: const TextStyle(fontSize: 15, fontFamily: 'Consolas', color: AppColors.textMuted)),
                      TextSpan(
                          text: b.$1.length > 4 ? b.$1.substring(b.$1.length - 4) : b.$1,
                          style: const TextStyle(fontSize: 15, fontFamily: 'Consolas', fontWeight: FontWeight.w800)),
                    ])),
                  ),
                  const SizedBox(width: 24),
                  SizedBox(
                    width: 110,
                    child: ModalTertutup(
                      tutup: blurModal,
                      child: Text(
                        it.modalBarcode[b.$1]?.$1 ?? '-',
                        textAlign: TextAlign.right,
                        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 100,
                    child: Text(tanggal(it.modalBarcode[b.$1]?.$2),
                        textAlign: TextAlign.right,
                        style: const TextStyle(fontSize: 13, color: AppColors.textSecondary)),
                  ),
                  SizedBox(
                    width: 70,
                    child: Text('stok ${b.$2}',
                        textAlign: TextAlign.right,
                        style: const TextStyle(fontSize: 13, color: AppColors.textSecondary)),
                  ),
                ],
              ),
            ),
        ],
      ),
    );

/// Barcode + jumlah untuk barang yang akan masuk keranjang; null = batal.
/// Beberapa barcode (beda kode sales / acak): pilih barcode dulu, lalu jumlahnya. Satu macam barcode: jumlahnya
/// ditanya kalau [tanyaJumlah] (barang dari Cari Item); hasil scan langsung masuk 1.
Future<(ItemJual, int)?> pilihJumlahBarang(BuildContext context, ItemJual item,
    {required bool blurModal, bool tanyaJumlah = false}) async {
  if (item.barcodeDipilih.isEmpty && item.batch.length > 1) {
    final bc = await pilihBarcodeDialog(context, item, blurModal: blurModal);
    if (bc == null || !context.mounted) return null;
    item = item.denganBarcode([bc]);
    tanyaJumlah = true;
  } else if (item.barcodeDipilih.isNotEmpty) {
    item = item.denganBarcode(item.barcodeDipilih);
  }
  if (!tanyaJumlah || item.stok <= 0) return (item, 1);
  final barcode = item.barcodeDipilih.isEmpty && item.batch.isNotEmpty ? item.batch.first.$1 : item.barcode;
  final n = await jumlahBarcodeDialog(context, item, barcode, item.stok);
  return n == null ? null : (item, n);
}

/// Popup jumlah Pcs untuk barcode yang baru dipilih (1 sampai sisa barcode itu). null = batal.
Future<int?> jumlahBarcodeDialog(BuildContext context, ItemJual it, String barcode, int sisa) {
  // Tidak di-dispose saat popup ditutup: isian masih dipakai selama animasi tutupnya.
  final ctrl = TextEditingController(text: '1');
  ctrl.selection = const TextSelection(baseOffset: 0, extentOffset: 1);
  String? salah;
  return showDialog<int>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, setState) {
        void simpan() {
          final n = int.tryParse(ctrl.text) ?? 0;
          if (n < 1 || n > sisa) {
            setState(() => salah = 'Isi 1 sampai $sisa');
            return;
          }
          Navigator.pop(c, n);
        }

        return AlertDialog(
          title:
              Text('Jumlah · ${it.nama} ${it.merk}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          content: SizedBox(
            width: 320,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Barcode $barcode · stok $sisa',
                    style: const TextStyle(fontSize: 13, fontFamily: 'Consolas', color: AppColors.textSecondary)),
                const SizedBox(height: 12),
                TextField(
                  controller: ctrl,
                  autofocus: true,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(5)],
                  decoration: InputDecoration(suffixText: 'Pcs', errorText: salah),
                  onSubmitted: (_) => simpan(),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('Batal')),
            FilledButton(onPressed: simpan, child: const Text('Masukkan')),
          ],
        );
      },
    ),
  );
}
