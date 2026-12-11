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
        width: 860,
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
                      Text(it.nama, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                      Text(it.barcode, style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted)),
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
                    rupiah(it.hargaPasaran),
                    textAlign: TextAlign.right,
                    style: const TextStyle(fontSize: 13, fontFeatures: [FontFeature.tabularFigures()]),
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
                  TextButton(onPressed: () => Navigator.pop(context, (customer: null)), child: const Text('Reguler')),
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
            child: PilihKategoriCustomer(nilai: _kategori, onUbah: (k) => setState(() => _kategori = k)),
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
            baris('Barcode', teks(it.barcode)),
            baris('Rak', teks((it.rak ?? '').isEmpty ? '-' : it.rak!)),
            baris('Stok', teks('${it.stok}')),
            const Divider(height: 20),
            baris('Modal terbaru', ModalTertutup(tutup: blurModal, child: modal)),
            baris('Harga pasaran',
                teks('${rupiah(it.hargaPasaran)}  ·  ${tanggal(it.hargaPasaranTanggal)}', tebal: true)),
            for (final h in it.hargaTambahan) baris('Harga ${h.$1}', teks(rupiah(h.$2), tebal: true)),
            for (final h in it.hargaMobil) baris('Harga ${h.$1}', teks(rupiah(h.$2), tebal: true)),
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

/// Pilihan kategori customer: Umum / Bengkel / Toko.
class PilihKategoriCustomer extends StatelessWidget {
  final String nilai;
  final ValueChanged<String> onUbah;

  const PilihKategoriCustomer({super.key, required this.nilai, required this.onUbah});

  @override
  Widget build(BuildContext context) {
    return SegmentedButton<String>(
      showSelectedIcon: false,
      segments: const [
        ButtonSegment(value: 'umum', label: Text('Umum'), icon: Icon(Icons.person_outline, size: 16)),
        ButtonSegment(value: 'bengkel', label: Text('Bengkel'), icon: Icon(Icons.build_outlined, size: 16)),
        ButtonSegment(value: 'toko', label: Text('Toko'), icon: Icon(Icons.storefront_outlined, size: 16)),
      ],
      selected: {nilai},
      onSelectionChanged: (s) => onUbah(s.first),
    );
  }
}
