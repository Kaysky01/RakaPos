import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../katalog/models.dart';
import '../katalog/ui.dart';
import '../providers/auth_provider.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../util/perangkat.dart';
import '../util/format.dart';
import '../widgets/app_table.dart';
import '../widgets/dialogs.dart';
import '../widgets/widgets.dart';
import 'keranjang_order.dart';

int perluOrder(KatalogRow r) => r.stokIdeal > r.totalStok ? r.stokIdeal - r.totalStok : 0;

/// Order Produk (PDF hal. 32-35): pilih sales -> klik barang -> masukkan ke keranjang -> Order.
class OrderProdukScreen extends ConsumerStatefulWidget {
  /// Pencarian awal, mis. dari tombol Perlu Order di Setting Stok Ideal.
  final String cari;

  const OrderProdukScreen({super.key, this.cari = ''});

  @override
  ConsumerState<OrderProdukScreen> createState() => _OrderProdukScreenState();
}

class _OrderProdukScreenState extends ConsumerState<OrderProdukScreen> {
  List<MasterItem> _sales = const [];
  MasterItem? _salesDipilih;
  List<KatalogRow> _rows = const [];
  bool _loading = true;
  Object? _error;
  late String _q = widget.cari;
  bool _perluSaja = false;

  /// Filter "Pernah order di sales ini": id merk yang pernah diorder / masuk stok dari sales terpilih.
  bool _pernahSaja = false;
  Set<String>? _pernah;

  ApiService get _api => ref.read(apiServiceProvider);

  @override
  void initState() {
    super.initState();
    _muatSales();
    _muat();
  }

  Future<void> _muatSales() async {
    try {
      final s = await ambilMaster(_api, JenisMaster.sales);
      if (mounted) setState(() => _sales = s);
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    }
  }

  Future<void> _muatPernah() async {
    final sales = _salesDipilih;
    if (sales == null) return;
    try {
      final d = await _api.get('/order/pernah/${sales.id}') as List;
      if (mounted && _salesDipilih?.id == sales.id) setState(() => _pernah = {for (final x in d) x as String});
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    }
  }

  Future<void> _muat() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await _api.get('/katalog', query: {'tampilan': 'perjelas', 'stok': 'kelompok', 'q': _q})
          as Map<String, dynamic>;
      if (!mounted) return;
      setState(() {
        _rows = (data['rows'] as List? ?? const []).map((e) => KatalogRow.fromJson(e as Map<String, dynamic>)).toList();
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
          _loading = false;
        });
      }
    }
  }

  Future<void> _order(KatalogRow r) async {
    final sales = _salesDipilih;
    if (sales == null) {
      tampilkanError(context, 'Pilih dulu sales yang akan diorder');
      return;
    }
    final ids = _idMerk(r);
    final ada = ref.read(keranjangOrderProvider)[sales.id]?.where((x) => ids.contains(x.produkMerkId)).firstOrNull;
    var diubah = false;
    final item = await showDialog<ItemOrder>(
      context: context,
      builder: (_) => _DialogOrder(
        api: _api,
        row: r,
        semua: _rows.where((x) => x.produkId == r.produkId).toList(),
        sales: sales,
        sudahAda: ada,
        ideal: ref.read(tokoProvider).valueOrNull?.tampilStokIdealOrder ?? true,
        onDiubah: () => diubah = true,
      ),
    );
    if (diubah && mounted) _muat();
    if (item == null || !mounted) return;
    ref.read(keranjangOrderProvider.notifier).simpan(sales.id, item);
    tampilkanInfo(context, '${item.nama} ${item.merk} masuk keranjang orderan ${sales.nama}');
  }

  /// Baris kelompok mewakili beberapa merk; baris biasa satu merk.
  Set<String> _idMerk(KatalogRow r) =>
      r.isKelompok ? {for (final a in r.anggota) a.produkMerkId} : {if (r.produkMerkId != null) r.produkMerkId!};

  Future<void> _bukaKeranjang() async {
    final sales = _salesDipilih;
    if (sales == null) {
      tampilkanError(context, 'Pilih dulu sales yang akan diorder');
      return;
    }
    final ok = await showDialog<bool>(context: context, builder: (_) => _DialogKeranjang(sales: sales));
    if (ok == true && mounted) {
      tampilkanInfo(context, 'Orderan ke ${sales.nama} dikirim. Lihat di menu Sudah Diorder.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final keranjang = ref.watch(keranjangOrderProvider);
    final isi = _salesDipilih == null ? const <ItemOrder>[] : keranjang[_salesDipilih!.id] ?? const <ItemOrder>[];
    final diKeranjang = <String, int>{for (final x in isi) x.produkMerkId: x.qty};
    int jumlahDiKeranjang(KatalogRow r) => _idMerk(r).fold(0, (s, id) => s + (diKeranjang[id] ?? 0));
    final pernah = _pernah;
    // Pengaturan Umum "nonaktifkan kolom stok ideal di order produk": kolom stok ideal / kosong / perlu order
    // disembunyikan.
    final ideal = ref.watch(tokoProvider).valueOrNull?.tampilStokIdealOrder ?? true;
    final rows = _rows
        .where((r) => !_perluSaja || !ideal || perluOrder(r) > 0)
        .where((r) => !_pernahSaja || pernah == null || _idMerk(r).any(pernah.contains))
        .toList();

    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PageHeader(
            title: 'Order Produk',
            action: Row(
              children: [
                OutlinedButton.icon(
                  onPressed: () => context.go('/sudah-diorder'),
                  icon: const Icon(Icons.fact_check_outlined, size: 18),
                  label: const Text('Sudah Diorder'),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  onPressed: _bukaKeranjang,
                  icon: const Icon(Icons.shopping_cart_outlined, size: 18),
                  label: Text('Keranjang Orderan${isi.isEmpty ? '' : ' (${isi.length})'}'),
                ),
              ],
            ),
          ),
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
                        const Text('Pilih sales yang akan diorder:',
                            style: TextStyle(fontSize: 13.5, color: AppColors.textSecondary)),
                        const SizedBox(width: 10),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          decoration: BoxDecoration(
                            color: _salesDipilih == null ? const Color(0xFFFEF3C7) : AppColors.accentLight,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: DropdownButton<String>(
                            value: _salesDipilih?.id,
                            hint: const Text('Pilih sales'),
                            underline: const SizedBox(),
                            focusColor: Colors.transparent,
                            style: const TextStyle(
                                fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
                            items: [for (final s in _sales) DropdownMenuItem(value: s.id, child: Text(s.nama))],
                            onChanged: (id) {
                              setState(() {
                                _salesDipilih = _sales.firstWhere((s) => s.id == id);
                                _pernah = null;
                              });
                              if (_pernahSaja) _muatPernah();
                            },
                          ),
                        ),
                        const SizedBox(width: 16),
                        KotakCari(
                          hint: 'Cari produk, mobil, merk...',
                          lebar: 320,
                          awal: widget.cari,
                          onCari: (q) {
                            _q = q;
                            _muat();
                          },
                        ),
                        const SizedBox(width: 12),
                        if (ideal) ...[
                          FilterChip(
                            label: const Text('Hanya yang perlu order'),
                            selected: _perluSaja,
                            onSelected: (v) => setState(() => _perluSaja = v),
                          ),
                          const SizedBox(width: 8),
                        ],
                        FilterChip(
                          label: Text(_salesDipilih == null
                              ? 'Pernah order di sales ini'
                              : 'Pernah order di ${_salesDipilih!.nama}'),
                          selected: _pernahSaja,
                          onSelected: (v) {
                            if (v && _salesDipilih == null) {
                              tampilkanError(context, 'Pilih dulu sales yang akan diorder');
                              return;
                            }
                            setState(() => _pernahSaja = v);
                            if (v && _pernah == null) _muatPernah();
                          },
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: _error != null
                        ? MuatGagal(error: _error!, onUlang: _muat)
                        : _loading && _rows.isEmpty
                            ? const Memuat()
                            : AppTable<KatalogRow>(
                                kolom: [
                                  const Kolom('Nama', flex: 4),
                                  const Kolom('Mobil', flex: 4),
                                  const Kolom('Merk', flex: 2),
                                  const Kolom('Total Stok', flex: 2, align: TextAlign.right),
                                  if (ideal) const Kolom('Stok Ideal', flex: 2, align: TextAlign.right),
                                  if (ideal) const Kolom('Kosong', flex: 2, align: TextAlign.center),
                                  const Kolom('Rak', flex: 2),
                                  if (ideal) const Kolom('Perlu Order', flex: 2, align: TextAlign.right),
                                  const Kolom('Aksi', flex: 3, align: TextAlign.center),
                                ],
                                rows: rows,
                                kosong: _perluSaja && ideal
                                    ? 'Tidak ada barang yang perlu diorder'
                                    : 'Belum ada barang di katalog',
                                onTapRow: (r, _) => _order(r),
                                sel: (r, _) => [
                                  Sel(r.nama, tebal: true),
                                  Sel(r.mobil.isEmpty ? '-' : r.mobil),
                                  Sel(r.merk),
                                  Sel(angka(r.totalStok)),
                                  if (ideal) Sel(angka(r.stokIdeal)),
                                  if (ideal) BadgePersen(r.persenKosong),
                                  Sel(r.rak.isEmpty ? '-' : r.rak),
                                  if (ideal)
                                    Sel(perluOrder(r) == 0 ? '-' : '${perluOrder(r)}',
                                        tebal: perluOrder(r) > 0,
                                        warna: perluOrder(r) > 0 ? const Color(0xFFDC2626) : null),
                                  jumlahDiKeranjang(r) > 0
                                      ? OutlinedButton.icon(
                                          onPressed: () => _order(r),
                                          icon: const Icon(Icons.check, size: 16),
                                          label: Text('${jumlahDiKeranjang(r)} di keranjang'),
                                        )
                                      : FilledButton.tonalIcon(
                                          onPressed: () => _order(r),
                                          icon: const Icon(Icons.add_shopping_cart, size: 16),
                                          label: const Text('Order'),
                                        ),
                                ],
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

class _DialogOrder extends StatefulWidget {
  final ApiService api;
  final KatalogRow row;

  /// Semua baris (merk / kelompok) produk yang sama, untuk "Jumlah stok semua merk".
  final List<KatalogRow> semua;
  final MasterItem sales;
  final ItemOrder? sudahAda;

  /// false = kolom stok ideal dinonaktifkan di Pengaturan Umum.
  final bool ideal;

  /// Dipanggil kalau harga pasaran / stok ideal diubah dari popup ini (daftar perlu dimuat ulang).
  final VoidCallback onDiubah;

  const _DialogOrder({
    required this.api,
    required this.row,
    required this.semua,
    required this.sales,
    this.sudahAda,
    this.ideal = true,
    required this.onDiubah,
  });

  @override
  State<_DialogOrder> createState() => _DialogOrderState();
}

class _DialogOrderState extends State<_DialogOrder> {
  late final _qty = TextEditingController(
      text: '${widget.sudahAda?.qty ?? (widget.ideal && perluOrder(widget.row) > 0 ? perluOrder(widget.row) : 1)}');
  final _harga = TextEditingController();
  List<Map<String, dynamic>> _riwayat = const [];
  bool _blur = true;
  bool _siap = false;
  late String _pm = widget.sudahAda?.produkMerkId ?? widget.row.produkMerkId ?? widget.row.anggota.first.produkMerkId;

  String get _merk => widget.row.isKelompok
      ? widget.row.anggota.firstWhere((a) => a.produkMerkId == _pm, orElse: () => widget.row.anggota.first).merk
      : widget.row.merk;

  /// Detail produk untuk harga pasaran per merk dan stok ideal kelompok (null = masih dimuat).
  ProdukDetail? _detail;

  /// Stok ideal setelah diedit di popup ini (null = pakai angka dari daftar).
  int? _stokIdeal;

  @override
  void initState() {
    super.initState();
    if (widget.sudahAda != null) _harga.text = angka(widget.sudahAda!.harga);
    _muatRiwayat();
    _muatDetail();
  }

  Future<void> _muatDetail() async {
    try {
      final d = ProdukDetail.fromJson(await widget.api.get('/produk/${widget.row.produkId}') as Map<String, dynamic>);
      if (mounted) setState(() => _detail = d);
    } catch (_) {}
  }

  MerkDetail? get _merkDipilih => _detail?.semuaMerk.where((m) => m.id == _pm).firstOrNull;

  int get _idealRow => _stokIdeal ?? widget.row.stokIdeal;

  /// Isian satu angka (harga / stok ideal). Mengembalikan null kalau batal.
  Future<int?> _mintaAngka(String judul, int awal, {bool rupiah = false}) async {
    final c = TextEditingController(text: awal == 0 ? '' : (rupiah ? angka(awal) : '$awal'));
    final hasil = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(judul, style: const TextStyle(fontSize: 17)),
        content: SizedBox(
          width: 260,
          child: TextField(
            controller: c,
            autofocus: true,
            textAlign: TextAlign.right,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly, if (rupiah) RibuanFormatter()],
            decoration: InputDecoration(prefixText: rupiah ? 'Rp ' : null),
            onSubmitted: (_) => Navigator.pop(ctx, parseRupiah(c.text)),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Batal')),
          FilledButton(onPressed: () => Navigator.pop(ctx, parseRupiah(c.text)), child: const Text('Simpan')),
        ],
      ),
    );
    c.dispose();
    return hasil;
  }

  Future<void> _editPasaran() async {
    final m = _merkDipilih;
    if (m == null) return;
    final baru = await _mintaAngka('Harga pasaran ${m.nama}', m.hargaPasaran, rupiah: true);
    if (baru == null || baru == m.hargaPasaran || !mounted) return;
    try {
      await widget.api.put('/produk-merk/${m.id}', {'harga_pasaran': baru});
      widget.onDiubah();
      await _muatDetail();
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    }
  }

  /// Baris kelompok: stok ideal milik kelompok; baris biasa: milik merk.
  Future<void> _editStokIdeal() async {
    final r = widget.row;
    final baru = await _mintaAngka('Stok ideal ${r.isKelompok ? 'kelompok ${r.kelompok}' : r.merk}', _idealRow);
    if (baru == null || baru == _idealRow || !mounted) return;
    try {
      if (r.isKelompok) {
        await widget.api.put('/kelompok/${r.kelompokId}', {'stok_ideal': baru});
      } else {
        await widget.api.put('/produk-merk/${r.produkMerkId}', {'stok_ideal': baru});
      }
      widget.onDiubah();
      if (mounted) setState(() => _stokIdeal = baru);
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    }
  }

  Widget _info(String label, String nilai, {String? sub, VoidCallback? onEdit}) => Padding(
        padding: const EdgeInsets.only(right: 28),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('$label: ', style: const TextStyle(color: AppColors.textSecondary)),
            Text(nilai, style: const TextStyle(fontWeight: FontWeight.w700)),
            if (sub != null) Text('  ($sub)', style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
            if (onEdit != null)
              IconButton(
                tooltip: 'Edit',
                onPressed: onEdit,
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.edit_outlined, size: 16, color: AppColors.accent),
              ),
          ],
        ),
      );

  /// "History perbandingan harga" milik merk yang dipilih; harga satuan diisi modal terakhir.
  void _muatRiwayat({bool gantiHarga = false}) {
    setState(() => _siap = false);
    final pm = _pm;
    widget.api.get('/order/riwayat-modal/$pm').then((d) {
      if (!mounted || pm != _pm) return;
      setState(() {
        _riwayat = (d as List).cast<Map<String, dynamic>>();
        if ((gantiHarga || _harga.text.isEmpty) && _riwayat.isNotEmpty) {
          _harga.text = angka((_riwayat.first['harga_modal'] as num).toInt());
        }
        _siap = true;
      });
    }).catchError((Object e) {
      if (mounted) setState(() => _siap = true);
    });
  }

  @override
  void dispose() {
    _qty.dispose();
    _harga.dispose();
    super.dispose();
  }

  void _masukkan() {
    final qty = int.tryParse(_qty.text) ?? 0;
    if (qty < 1) {
      tampilkanError(context, 'Jumlah order minimal 1');
      return;
    }
    final r = widget.row;
    Navigator.pop(
      context,
      ItemOrder(
          produkMerkId: _pm, nama: r.nama, mobil: r.mobil, merk: _merk, qty: qty, harga: parseRupiah(_harga.text)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.row;
    return FormDialog(
      judul: 'Order Produk',
      labelAksi: widget.sudahAda == null ? 'Masukkan ke keranjang orderan' : 'Simpan di keranjang',
      onAksi: _masukkan,
      lebar: 760,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppTable<KatalogRow>(
            shrinkWrap: true,
            kolom: [
              const Kolom('Nama', flex: 3),
              const Kolom('Mobil', flex: 4),
              const Kolom('Merk', flex: 2),
              const Kolom('Total Stok', flex: 2, align: TextAlign.right),
              if (widget.ideal) const Kolom('Stok Ideal', flex: 2, align: TextAlign.right),
              if (widget.ideal) const Kolom('Perlu Order', flex: 2, align: TextAlign.right),
              const Kolom('Rak', flex: 2),
            ],
            rows: [r],
            sel: (r, _) => [
              Sel(r.nama, tebal: true),
              Sel(r.mobil.isEmpty ? '-' : r.mobil),
              Sel(r.merk),
              Sel('${r.totalStok}'),
              if (widget.ideal) Sel('$_idealRow'),
              if (widget.ideal) Sel('${_idealRow > r.totalStok ? _idealRow - r.totalStok : 0}', tebal: true),
              Sel(r.rak.isEmpty ? '-' : r.rak),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _info(
                'Jumlah stok semua merk',
                '${widget.semua.fold<int>(0, (s, x) => s + x.totalStok)}'
                    '${!widget.ideal ? '' : ' / ${widget.semua.fold<int>(0, (s, x) => s + (identical(x, r) ? _idealRow : x.stokIdeal))}'}',
              ),
              if (widget.ideal) _info('Stok ideal', '$_idealRow', onEdit: _editStokIdeal),
              if (_merkDipilih case final m?)
                _info(
                  'Harga pasaran $_merk',
                  m.hargaPasaran == 0 ? '-' : rupiah(m.hargaPasaran),
                  sub: m.hargaPasaranTanggal == null ? null : tanggal(m.hargaPasaranTanggal),
                  onEdit: _editPasaran,
                )
              else if (_detail == null)
                const Text('Memuat harga pasaran…', style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
            ],
          ),
          if (r.isKelompok) ...[
            const SizedBox(height: 14),
            Row(
              children: [
                Text('Kelompok ${r.kelompok}  ·  Pilih Merk:', style: const TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(width: 10),
                for (final a in r.anggota)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text('${a.merk} (stok ${a.totalStok})'),
                      selected: _pm == a.produkMerkId,
                      onSelected: (_) {
                        setState(() => _pm = a.produkMerkId);
                        _muatRiwayat(gantiHarga: true);
                      },
                    ),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 16),
          Row(
            children: [
              const Text('History perbandingan harga', style: TextStyle(fontWeight: FontWeight.w600)),
              const Spacer(),
              TextButton.icon(
                onPressed: () => setState(() => _blur = !_blur),
                icon: Icon(_blur ? Icons.visibility_outlined : Icons.visibility_off_outlined, size: 18),
                label: Text(_blur ? 'Tampilkan harga' : 'Sembunyikan harga'),
              ),
            ],
          ),
          const SizedBox(height: 6),
          SizedBox(
            height: 86,
            child: !_siap
                ? const Memuat()
                : _riwayat.isEmpty
                    ? const Center(
                        child: Text('Belum pernah ada stok masuk untuk merk ini',
                            style: TextStyle(color: AppColors.textMuted)))
                    : ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: _riwayat.length,
                        separatorBuilder: (_, __) => const SizedBox(width: 8),
                        itemBuilder: (_, i) {
                          final h = _riwayat[i];
                          final harga = Text(
                            _blur ? '${h['modal_kode']}' : rupiah((h['harga_modal'] as num).toInt()),
                            style: const TextStyle(fontWeight: FontWeight.w700, letterSpacing: 0.5),
                          );
                          return Container(
                            width: 150,
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: i == 0 ? AppColors.accentLight : AppColors.surfaceAlt,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: AppColors.border),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                harga,
                                const SizedBox(height: 4),
                                Text('${h['sales']}',
                                    overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5)),
                                Text(tanggal(h['tanggal_masuk']),
                                    style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
                              ],
                            ),
                          );
                        },
                      ),
          ),
          const SizedBox(height: 16),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  children: [
                    FieldBaris(
                      label: 'Jumlah Order',
                      child: TextField(
                        controller: _qty,
                        autofocus: true,
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                        onSubmitted: (_) => _masukkan(),
                      ),
                    ),
                    FieldBaris(
                      label: 'Harga satuan',
                      child: TextField(
                        controller: _harga,
                        inputFormatters: [RibuanFormatter()],
                        textAlign: TextAlign.right,
                        decoration: const InputDecoration(prefixText: 'Rp '),
                        onSubmitted: (_) => _masukkan(),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 20),
              Container(
                width: 200,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(color: AppColors.accentLight, borderRadius: BorderRadius.circular(10)),
                child: Column(
                  children: [
                    const Text('Sales', style: TextStyle(color: AppColors.textSecondary)),
                    const SizedBox(height: 4),
                    Text(widget.sales.nama,
                        textAlign: TextAlign.center, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Keranjang orderan per sales (PDF hal. 34-35): edit/hapus baris, pembayaran Tempo/Cash, lalu Order.
class _DialogKeranjang extends ConsumerStatefulWidget {
  final MasterItem sales;

  const _DialogKeranjang({required this.sales});

  @override
  ConsumerState<_DialogKeranjang> createState() => _DialogKeranjangState();
}

class _DialogKeranjangState extends ConsumerState<_DialogKeranjang> {
  String _pembayaran = 'tempo';
  final _tempo = TextEditingController(text: '30');
  bool _loading = false;

  /// Cabang satu regional (hanya terisi di toko pusat): pusat bisa mengorder untuk cabang.
  /// Barang masuk ke stok cabang, hutang ke sales tetap di toko ini.
  List<({String id, String nama})> _cabang = const [];
  String? _untuk;

  @override
  void initState() {
    super.initState();
    ref.read(apiServiceProvider).get('/antar-toko/tujuan').then((d) {
      if (!mounted) return;
      setState(() => _cabang = [
            for (final t in (d as List).cast<Map<String, dynamic>>())
              (id: t['id'] as String, nama: t['nama'] as String),
          ]);
    }).catchError((_) {});
  }

  @override
  void dispose() {
    _tempo.dispose();
    super.dispose();
  }

  Future<void> _order(List<ItemOrder> isi) async {
    if (isi.isEmpty) return;
    final tempo = int.tryParse(_tempo.text) ?? 0;
    if (_pembayaran == 'tempo' && tempo < 1) {
      tampilkanError(context, 'Isi lama tempo (hari)');
      return;
    }
    if (!await konfirmasi(context, judul: 'Apakah Sudah Benar?', ya: 'Ya, Order')) return;
    setState(() => _loading = true);
    try {
      await ref.read(apiServiceProvider).post('/order', {
        'sales_id': widget.sales.id,
        'pembayaran': _pembayaran,
        'tempo_hari': _pembayaran == 'tempo' ? tempo : null,
        if (_untuk != null) 'untuk_store_id': _untuk,
        'items': [
          for (final x in isi) {'produk_merk_id': x.produkMerkId, 'qty': x.qty, 'harga_satuan': x.harga}
        ],
      });
      ref.read(keranjangOrderProvider.notifier).kosongkan(widget.sales.id);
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
    final isi = ref.watch(keranjangOrderProvider)[widget.sales.id] ?? const <ItemOrder>[];
    final notifier = ref.read(keranjangOrderProvider.notifier);
    final total = isi.fold<int>(0, (s, x) => s + x.total);
    final barang = isi.fold<int>(0, (s, x) => s + x.qty);

    return FormDialog(
      judul: 'Keranjang Orderan — Sales ${widget.sales.nama}',
      labelAksi: 'Order',
      loading: _loading,
      onAksi: isi.isEmpty ? null : () => _order(isi),
      lebar: 900,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppTable<ItemOrder>(
            shrinkWrap: true,
            kolom: const [
              Kolom('Barang', flex: 3),
              Kolom('Mobil', flex: 3),
              Kolom('Merk', flex: 2),
              Kolom('Jumlah Order', flex: 2, align: TextAlign.center),
              Kolom('Harga Satuan', flex: 3, align: TextAlign.right),
              Kolom('Total', flex: 2, align: TextAlign.right),
              Kolom('Aksi', flex: 1, align: TextAlign.center),
            ],
            rows: isi,
            kosong: 'Keranjang masih kosong. Klik barang di tabel Order Produk untuk menambah.',
            sel: (x, _) => [
              Sel(x.nama, tebal: true),
              Sel(x.mobil.isEmpty ? '-' : x.mobil),
              Sel(x.merk),
              _IsianAngkaKecil(
                key: ValueKey('q-${x.produkMerkId}'),
                nilai: x.qty,
                onUbah: (v) => notifier.simpan(widget.sales.id, x.copyWith(qty: v < 1 ? 1 : v)),
              ),
              _IsianAngkaKecil(
                key: ValueKey('h-${x.produkMerkId}'),
                nilai: x.harga,
                rupiah: true,
                onUbah: (v) => notifier.simpan(widget.sales.id, x.copyWith(harga: v)),
              ),
              Sel(angka(x.total), tebal: true),
              TombolAksi(kecil: true, onHapus: () => notifier.hapus(widget.sales.id, x.produkMerkId)),
            ],
          ),
          const SizedBox(height: 12),
          Text('Perkiraan total berdasarkan harga modal: ${rupiah(total)}',
              style: const TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          Text('Jumlah jenis barang: ${isi.length}   ·   Jumlah total barang: $barang',
              style: const TextStyle(color: AppColors.textSecondary)),
          if (_cabang.isNotEmpty) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                const Text('Barang masuk ke:', style: TextStyle(color: AppColors.textSecondary)),
                const SizedBox(width: 10),
                SizedBox(
                  width: 280,
                  child: DropdownButtonFormField<String?>(
                    initialValue: _untuk,
                    isDense: true,
                    items: [
                      const DropdownMenuItem<String?>(value: null, child: Text('Toko ini (pusat)')),
                      for (final c in _cabang) DropdownMenuItem<String?>(value: c.id, child: Text('Cabang ${c.nama}')),
                    ],
                    onChanged: (v) => setState(() => _untuk = v),
                  ),
                ),
                const SizedBox(width: 12),
                if (_untuk != null)
                  const Expanded(
                    child: Text('Stok masuk ke cabang saat barang sampai; nota & hutang sales tetap di toko ini.',
                        style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary)),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              const Text('Pembayaran:', style: TextStyle(color: AppColors.textSecondary)),
              const SizedBox(width: 10),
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
                const SizedBox(width: 12),
                SizedBox(
                  width: 110,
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
        ],
      ),
    );
  }
}

class _IsianAngkaKecil extends StatefulWidget {
  final int nilai;
  final bool rupiah;
  final ValueChanged<int> onUbah;

  const _IsianAngkaKecil({super.key, required this.nilai, required this.onUbah, this.rupiah = false});

  @override
  State<_IsianAngkaKecil> createState() => _IsianAngkaKecilState();
}

class _IsianAngkaKecilState extends State<_IsianAngkaKecil> {
  late final _c = TextEditingController(text: widget.rupiah ? angka(widget.nilai) : '${widget.nilai}');

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: widget.rupiah ? 130 : 70,
      child: TextField(
        controller: _c,
        textAlign: widget.rupiah ? TextAlign.right : TextAlign.center,
        inputFormatters: [widget.rupiah ? RibuanFormatter() : FilteringTextInputFormatter.digitsOnly],
        onChanged: (s) => widget.onUbah(widget.rupiah ? parseRupiah(s) : int.tryParse(s) ?? 0),
        decoration: const InputDecoration(contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8)),
      ),
    );
  }
}
