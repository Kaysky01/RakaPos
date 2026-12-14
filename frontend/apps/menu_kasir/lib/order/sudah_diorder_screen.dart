import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../katalog/ui.dart';
import '../providers/auth_provider.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../util/cetak.dart';
import '../util/format.dart';
import '../util/perangkat.dart';
import '../widgets/app_table.dart';
import '../widgets/dialogs.dart';
import '../widgets/widgets.dart';

enum _Tampil { sales, barang }

/// Sudah Diorder (PDF hal. 36-43): orderan yang belum datang; barang sampai -> input stok + cetak barcode.
class SudahDiorderScreen extends ConsumerStatefulWidget {
  const SudahDiorderScreen({super.key});

  @override
  ConsumerState<SudahDiorderScreen> createState() => _SudahDiorderScreenState();
}

class _SudahDiorderScreenState extends ConsumerState<SudahDiorderScreen> {
  List<Map<String, dynamic>> _orders = const [];
  bool _loading = true;
  Object? _error;
  String _q = '';
  _Tampil _tampil = _Tampil.sales;

  ApiService get _api => ref.read(apiServiceProvider);

  @override
  void initState() {
    super.initState();
    _muat();
  }

  Future<void> _muat() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final d = (await _api.get('/order', query: {'q': _q}) as List).cast<Map<String, dynamic>>();
      if (mounted) {
        setState(() {
          _orders = d;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
          _loading = false;
        });
      }
    }
  }

  Future<void> _buka(Map<String, dynamic> order) async {
    final hasil = await showDialog<bool>(context: context, builder: (_) => _DialogTerima(api: _api, order: order));
    if (hasil != null) _muat();
  }

  Future<void> _hapusOrder(Map<String, dynamic> o) async {
    if (!await konfirmasiHapus(context,
        pesan: 'Orderan ke ${o['sales']} (${o['jumlah_jenis']} jenis barang) akan dihapus.')) {
      return;
    }
    try {
      await _api.delete('/order/${o['id']}');
      _muat();
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    }
  }

  Future<void> _hapusItem(Map<String, dynamic> it) async {
    if (!await konfirmasiHapus(context, pesan: '${it['nama']} ${it['merk']} dihapus dari orderan.')) return;
    try {
      await _api.delete('/order-item/${it['id']}');
      _muat();
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final barang = [
      for (final o in _orders)
        for (final it in (o['items'] as List).cast<Map<String, dynamic>>()) {...it, '_order': o},
    ];

    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const PageHeader(title: 'Sudah Diorder'),
          const SizedBox(height: 16),
          Expanded(
            child: Container(
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Row(
                      children: [
                        const Text('Tampilkan orderan berdasarkan',
                            style: TextStyle(fontSize: 13, color: AppColors.textSecondary)),
                        const SizedBox(width: 10),
                        SegmentedButton<_Tampil>(
                          showSelectedIcon: false,
                          segments: const [
                            ButtonSegment(value: _Tampil.sales, label: Text('Sales')),
                            ButtonSegment(value: _Tampil.barang, label: Text('Barang')),
                          ],
                          selected: {_tampil},
                          onSelectionChanged: (s) => setState(() => _tampil = s.first),
                        ),
                        const SizedBox(width: 16),
                        KotakCari(
                          hint: 'Cari sales, barang, mobil...',
                          lebar: 340,
                          onCari: (q) {
                            _q = q;
                            _muat();
                          },
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: _error != null
                        ? MuatGagal(error: _error!, onUlang: _muat)
                        : _loading && _orders.isEmpty
                            ? const Memuat()
                            : _tampil == _Tampil.sales
                                ? AppTable<Map<String, dynamic>>(
                                    kolom: const [
                                      Kolom('Nama Sales', flex: 3),
                                      Kolom('Tanggal Order', flex: 2),
                                      Kolom('Jumlah Jenis', flex: 2, align: TextAlign.center),
                                      Kolom('Jumlah Total Barang', flex: 2, align: TextAlign.center),
                                      Kolom('Perkiraan Total', flex: 2, align: TextAlign.right),
                                      Kolom('Pembayaran', flex: 2),
                                      Kolom('Aksi', flex: 2, align: TextAlign.center),
                                    ],
                                    rows: _orders,
                                    kosong: 'Belum ada orderan. Buat dari menu Order Produk.',
                                    onTapRow: (o, _) => _buka(o),
                                    sel: (o, _) => [
                                      o['untuk_toko'] == null
                                          ? Sel('${o['sales']}', tebal: true)
                                          : Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Sel('${o['sales']}', tebal: true),
                                                Text('untuk Cabang ${o['untuk_toko']}',
                                                    style: const TextStyle(
                                                        fontSize: 11.5,
                                                        fontWeight: FontWeight.w600,
                                                        color: Color(0xFFB45309))),
                                              ],
                                            ),
                                      Sel(tanggalPanjang(o['tanggal_order'])),
                                      Sel('${o['jumlah_jenis']}'),
                                      Sel('${o['jumlah_barang']}'),
                                      Sel(rupiah((o['total'] as num).toInt()), tebal: true, warna: AppColors.accent),
                                      Sel(o['pembayaran'] == 'tempo' ? 'Tempo ${o['tempo_hari']} hari' : 'Cash'),
                                      TombolAksi(onBuka: () => _buka(o), onHapus: () => _hapusOrder(o)),
                                    ],
                                  )
                                : AppTable<Map<String, dynamic>>(
                                    kolom: const [
                                      Kolom('Barang', flex: 3),
                                      Kolom('Mobil', flex: 3),
                                      Kolom('Merk', flex: 2),
                                      Kolom('Jumlah Order', flex: 2, align: TextAlign.center),
                                      Kolom('Harga Satuan', flex: 2, align: TextAlign.right),
                                      Kolom('Total Harga', flex: 2, align: TextAlign.right),
                                      Kolom('Sales', flex: 2),
                                      Kolom('Tanggal Order', flex: 2),
                                      Kolom('Aksi', flex: 2, align: TextAlign.center),
                                    ],
                                    rows: barang,
                                    kosong: 'Belum ada barang yang diorder',
                                    onTapRow: (it, _) => _buka(it['_order'] as Map<String, dynamic>),
                                    sel: (it, _) {
                                      final o = it['_order'] as Map<String, dynamic>;
                                      final qty = (it['qty'] as num).toInt(),
                                          harga = (it['harga_satuan'] as num).toInt();
                                      return [
                                        Sel('${it['nama']}', tebal: true),
                                        Sel('${it['mobil']}'),
                                        Sel('${it['merk']}'),
                                        Sel('$qty'),
                                        Sel(angka(harga)),
                                        Sel(angka(qty * harga), tebal: true),
                                        Sel('${o['sales']}'),
                                        Sel(tanggalPanjang(o['tanggal_order'])),
                                        TombolAksi(onBuka: () => _buka(o), onHapus: () => _hapusItem(it)),
                                      ];
                                    },
                                  ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Baris {
  final Map<String, dynamic> item;
  bool tandai = false;
  final TextEditingController qty;
  final TextEditingController harga;
  final TextEditingController cetak;
  final TextEditingController rak;

  _Baris(this.item)
      : qty = TextEditingController(text: '${item['qty']}'),
        harga = TextEditingController(text: angka((item['harga_satuan'] as num).toInt())),
        cetak = TextEditingController(text: '${item['qty']}'),
        rak = TextEditingController(text: '${item['rak'] ?? ''}');

  int get jumlah => int.tryParse(qty.text) ?? 0;
  int get hargaSatuan => parseRupiah(harga.text);

  void dispose() {
    for (final c in [qty, harga, cetak, rak]) {
      c.dispose();
    }
  }
}

/// Buka orderan: tandai barang yang datang, cocokkan jumlah, lalu "Input stok & Print Barcode" (PDF hal. 37-40).
class _DialogTerima extends StatefulWidget {
  final ApiService api;
  final Map<String, dynamic> order;

  const _DialogTerima({required this.api, required this.order});

  @override
  State<_DialogTerima> createState() => _DialogTerimaState();
}

class _DialogTerimaState extends State<_DialogTerima> {
  late final List<_Baris> _baris = [
    for (final it in (widget.order['items'] as List).cast<Map<String, dynamic>>()) _Baris(it),
  ];
  final _noNota = TextEditingController();
  late String _pembayaran = widget.order['pembayaran'] as String;
  late final _tempo = TextEditingController(text: '${widget.order['tempo_hari'] ?? 30}');
  bool _loading = false;
  bool _berubah = false;

  @override
  void dispose() {
    for (final b in _baris) {
      b.dispose();
    }
    _noNota.dispose();
    _tempo.dispose();
    super.dispose();
  }

  List<_Baris> get _datang => _baris.where((b) => b.tandai && b.jumlah > 0).toList();

  Future<void> _hapusBaris(_Baris b) async {
    if (!await konfirmasiHapus(context, pesan: '${b.item['nama']} ${b.item['merk']} dihapus dari orderan.')) return;
    try {
      await widget.api.delete('/order-item/${b.item['id']}');
      setState(() {
        _baris.remove(b);
        b.dispose();
        _berubah = true;
      });
      if (_baris.isEmpty && mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    }
  }

  Future<void> _pilihPrinter() async {
    final daftar = await daftarPrinter();
    final sekarang = await Perangkat.printerLabel();
    if (!mounted) return;
    final pilih = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Printer barcode'),
        children: [
          SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, ''),
              child: Text('Tanya setiap cetak${sekarang == null ? '  ✓' : ''}')),
          for (final p in daftar)
            SimpleDialogOption(onPressed: () => Navigator.pop(ctx, p), child: Text('$p${p == sekarang ? '  ✓' : ''}')),
        ],
      ),
    );
    if (pilih != null) await Perangkat.setPrinterLabel(pilih.isEmpty ? null : pilih);
  }

  Future<void> _sampai() async {
    final datang = _datang;
    if (datang.isEmpty) {
      tampilkanError(context, 'Tandai barang yang sudah datang');
      return;
    }
    if (_noNota.text.trim().isEmpty) {
      tampilkanError(context, 'Masukkan nomor nota dari sales');
      return;
    }
    final tempo = int.tryParse(_tempo.text) ?? 0;
    if (_pembayaran == 'tempo' && tempo < 1) {
      tampilkanError(context, 'Isi lama tempo (hari)');
      return;
    }
    if (!await konfirmasi(context,
        judul: 'Apakah Sudah Benar?',
        ya: 'Ya, input stok & Print Barcode',
        pesan: '${datang.length} jenis barang masuk ke stok toko dan masuk ke Nota Sales.')) {
      return;
    }
    setState(() => _loading = true);
    try {
      final hasil = await widget.api.post('/order/${widget.order['id']}/terima', {
        'no_nota': _noNota.text.trim(),
        'pembayaran': _pembayaran,
        'tempo_hari': _pembayaran == 'tempo' ? tempo : null,
        'items': [
          for (final b in datang)
            {'order_item_id': b.item['id'], 'qty': b.jumlah, 'harga_satuan': b.hargaSatuan, 'rak': b.rak.text.trim()},
        ],
      }) as Map<String, dynamic>;
      final label = (hasil['label'] as List).cast<Map<String, dynamic>>();
      final cetak = [
        for (var i = 0; i < label.length; i++)
          LabelBarcode(
            nama: label[i]['nama'] as String,
            mobil: label[i]['mobil'] as String,
            merk: label[i]['merk'] as String,
            barcode: label[i]['barcode'] as String,
            rak: label[i]['rak'] as String? ?? '',
            jumlah: int.tryParse(datang[i].cetak.text) ?? 0,
          ),
      ];
      if (!mounted) return;
      String? gagal;
      try {
        await cetakLabel(cetak);
      } catch (e) {
        gagal = '$e';
      }
      if (!mounted) return;
      await showDialog<void>(context: context, builder: (_) => _DialogLokasi(label: cetak, gagalCetak: gagal));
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
    final datang = _datang;
    final total = datang.fold<int>(0, (s, b) => s + b.jumlah * b.hargaSatuan);
    final barang = datang.fold<int>(0, (s, b) => s + b.jumlah);
    final o = widget.order;

    return PopScope(
      canPop: !_loading,
      child: Dialog(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: 1120, maxHeight: MediaQuery.of(context).size.height * 0.92),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Text('Orderan ${o['sales']}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                    const SizedBox(width: 12),
                    Text('diorder ${tanggalPanjang(o['tanggal_order'])}',
                        style: const TextStyle(color: AppColors.textSecondary)),
                    if (o['untuk_toko'] != null) ...[
                      const SizedBox(width: 12),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration:
                            BoxDecoration(color: const Color(0xFFFFEDD5), borderRadius: BorderRadius.circular(6)),
                        child: Text('Stok masuk ke Cabang ${o['untuk_toko']}',
                            style:
                                const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Color(0xFF9A3412))),
                      ),
                    ],
                    const Spacer(),
                    TextButton.icon(
                        onPressed: _pilihPrinter,
                        icon: const Icon(Icons.print_outlined, size: 18),
                        label: const Text('Printer barcode')),
                    IconButton(
                        onPressed: _loading ? null : () => Navigator.pop(context, _berubah ? true : null),
                        icon: const Icon(Icons.close)),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    OutlinedButton.icon(
                      onPressed: () => setState(() {
                        final semua = _baris.every((b) => b.tandai);
                        for (final b in _baris) {
                          b.tandai = !semua;
                        }
                      }),
                      icon: const Icon(Icons.done_all, size: 18),
                      label: const Text('Ceklis semua'),
                    ),
                    const SizedBox(width: 12),
                    const Text('Centang barang yang datang, sesuaikan jumlah & harga dengan nota sales',
                        style: TextStyle(fontSize: 12.5, color: AppColors.textMuted)),
                  ],
                ),
                const SizedBox(height: 10),
                Flexible(
                  child: AppTable<_Baris>(
                    shrinkWrap: true,
                    kolom: const [
                      Kolom('Tandai', flex: 1, align: TextAlign.center),
                      Kolom('Barang', flex: 3),
                      Kolom('Mobil', flex: 3),
                      Kolom('Merk', flex: 2),
                      Kolom('Jml Datang', flex: 2, align: TextAlign.center),
                      Kolom('Harga Satuan', flex: 3, align: TextAlign.right),
                      Kolom('Barcode Dicetak', flex: 2, align: TextAlign.center),
                      Kolom('Kode Barcode', flex: 2),
                      Kolom('No Rak', flex: 2, align: TextAlign.center),
                      Kolom('', flex: 1, align: TextAlign.center),
                    ],
                    rows: _baris,
                    warnaBaris: (b) => b.tandai ? const Color(0xFFF0FDF4) : null,
                    sel: (b, _) => [
                      Checkbox(value: b.tandai, onChanged: (v) => setState(() => b.tandai = v ?? false)),
                      Sel('${b.item['nama']}', tebal: true),
                      Sel('${b.item['mobil']}'),
                      Sel('${b.item['merk']}'),
                      _Isian(c: b.qty, lebar: 70, onUbah: () => setState(() => b.cetak.text = b.qty.text)),
                      _Isian(c: b.harga, lebar: 130, rupiah: true, onUbah: () => setState(() {})),
                      _Isian(c: b.cetak, lebar: 70),
                      Sel('${b.item['barcode']}', warna: AppColors.accent),
                      _Isian(c: b.rak, lebar: 80, teks: true),
                      TombolAksi(kecil: true, onHapus: () => _hapusBaris(b)),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 24,
                  runSpacing: 10,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text('Jenis barang datang: ${datang.length}   ·   Total barang datang: $barang'),
                    Text('Total Pembelian: ${rupiah(total)}',
                        style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.accent)),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text('Pembayaran: '),
                        const SizedBox(width: 6),
                        SegmentedButton<String>(
                          showSelectedIcon: false,
                          segments: const [
                            ButtonSegment(value: 'tempo', label: Text('Tempo')),
                            ButtonSegment(value: 'cash', label: Text('Cash'))
                          ],
                          selected: {_pembayaran},
                          onSelectionChanged: (s) => setState(() => _pembayaran = s.first),
                        ),
                        if (_pembayaran == 'tempo') ...[
                          const SizedBox(width: 8),
                          SizedBox(
                            width: 100,
                            child: TextField(
                              controller: _tempo,
                              textAlign: TextAlign.right,
                              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                              decoration: const InputDecoration(suffixText: 'hari'),
                            ),
                          ),
                        ],
                      ],
                    ),
                    SizedBox(
                      width: 240,
                      child: TextField(
                          controller: _noNota, decoration: const InputDecoration(labelText: 'Nomor nota sales')),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF15803D),
                      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
                    ),
                    onPressed: _loading ? null : _sampai,
                    icon: _loading
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : const Icon(Icons.inventory_outlined),
                    label: const Text('Produk Sudah Sampai — Input stok & Print Barcode'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Isian extends StatelessWidget {
  final TextEditingController c;
  final double lebar;
  final bool rupiah;
  final bool teks;
  final VoidCallback? onUbah;

  const _Isian({required this.c, required this.lebar, this.rupiah = false, this.teks = false, this.onUbah});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: lebar,
      child: TextField(
        controller: c,
        textAlign: rupiah ? TextAlign.right : TextAlign.center,
        textCapitalization: TextCapitalization.characters,
        inputFormatters: teks ? const [] : [rupiah ? RibuanFormatter() : FilteringTextInputFormatter.digitsOnly],
        onChanged: (_) => onUbah?.call(),
        decoration: const InputDecoration(contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8)),
      ),
    );
  }
}

/// "Lokasi Barang" (PDF hal. 40): daftar barang yang baru masuk beserta raknya.
class _DialogLokasi extends StatelessWidget {
  final List<LabelBarcode> label;
  final String? gagalCetak;

  const _DialogLokasi({required this.label, this.gagalCetak});

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Lokasi Barang'),
      content: SizedBox(
        width: 760,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (gagalCetak != null)
              Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(10),
                color: const Color(0xFFFEE2E2),
                child: Text('Stok sudah masuk, tapi barcode gagal dicetak: $gagalCetak',
                    style: const TextStyle(color: Color(0xFFB91C1C))),
              ),
            Flexible(
                child: AppTable<LabelBarcode>(
              shrinkWrap: true,
              kolom: const [
                Kolom('Nama', flex: 3),
                Kolom('Mobil', flex: 3),
                Kolom('Merk', flex: 2),
                Kolom('Dicetak', flex: 1, align: TextAlign.center),
                Kolom('Kode Barcode', flex: 2),
                Kolom('No Rak', flex: 1, align: TextAlign.center),
              ],
              rows: label,
              sel: (l, _) => [
                Sel(l.nama, tebal: true),
                Sel(l.mobil),
                Sel(l.merk),
                Sel('${l.jumlah}'),
                Sel(l.barcode, warna: AppColors.accent),
                Sel(l.rak.isEmpty ? '-' : l.rak, tebal: true),
              ],
            )),
          ],
        ),
      ),
      actions: [
        TextButton.icon(
          onPressed: () => cetakLabel(label).catchError((Object e) {
            if (context.mounted) tampilkanError(context, 'Gagal cetak: $e');
          }),
          icon: const Icon(Icons.print_outlined),
          label: const Text('Cetak ulang barcode'),
        ),
        FilledButton(autofocus: true, onPressed: () => Navigator.pop(context), child: const Text('Selesai')),
      ],
    );
  }
}
