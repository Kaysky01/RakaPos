import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../providers/auth_provider.dart';
import '../util/perangkat.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../util/cetak.dart' show LabelBarcode, cetakLabel;
import '../util/format.dart';
import '../widgets/app_table.dart';
import '../widgets/dialogs.dart';
import 'dialog_katalog.dart';
import 'dialog_retur.dart';
import 'models.dart';
import 'ui.dart';

const _hijauMuda = Color(0xFFECFDF5);
const _hijauGaris = Color(0xFFA7F3D0);
const _kuningMuda = Color(0xFFFFFBEB);
const _kuningGaris = Color(0xFFFCD34D);

class ProdukDetailScreen extends ConsumerStatefulWidget {
  final String produkId;

  /// Dibuka dari tampilan Perjelas: hanya merk / kelompok ini yang ditampilkan (PDF hal. 29).
  final String? fokusMerk;
  final String? fokusKelompok;

  const ProdukDetailScreen({super.key, required this.produkId, this.fokusMerk, this.fokusKelompok});

  bool get fokus => fokusMerk != null || fokusKelompok != null;

  @override
  ConsumerState<ProdukDetailScreen> createState() => _ProdukDetailScreenState();
}

class _ProdukDetailScreenState extends ConsumerState<ProdukDetailScreen> {
  ProdukDetail? _p;
  Object? _error;
  bool _loading = true;
  String _q = '';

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
      final p = ProdukDetail.fromJson(await _api.get('/produk/${widget.produkId}') as Map<String, dynamic>);
      if (mounted) {
        setState(() {
          _p = p;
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

  Future<void> _jalankan(Future<bool> Function() aksi) async {
    try {
      if (await aksi() && mounted) _muat();
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    }
  }

  Future<bool> _hapus(String judul, String path, {String? pesan}) async {
    if (!await konfirmasiHapus(context, judul: judul, pesan: pesan)) return false;
    await _api.delete(path);
    return true;
  }

  Future<void> _aksiStok(MerkDetail m, StokBatch s, Offset posisi) async {
    final aksi = await menuAksi<String>(
        context, posisi, [('cetak', 'Cetak Barcode'), ('edit', 'Edit'), ('retur', 'Retur'), ('hapus', 'Hapus')]);
    if (!mounted || aksi == null) return;
    if (aksi == 'cetak') {
      _cetakBarcode(m, s);
    } else if (aksi == 'edit') {
      _jalankan(() => dialogStok(context, _api, merk: m, stok: s));
    } else if (aksi == 'retur') {
      if (s.sisa <= 0) {
        tampilkanError(context, 'Stok batch ini sudah habis, tidak ada yang bisa diretur');
        return;
      }
      _jalankan(() => dialogReturSales(context, _api, cari: s.barcode));
    } else {
      _jalankan(() => _hapus('Apakah yakin ingin dihapus?', '/stok/${s.id}',
          pesan: 'Stok ${s.sisa} pcs dari ${s.sales.isEmpty ? 'batch ini' : s.sales} akan dihapus.'));
    }
  }

  /// Cetak label barcode satu batch stok: jumlah label bisa diubah (awalnya = sisa stok batch).
  Future<void> _cetakBarcode(MerkDetail m, StokBatch s) async {
    final p = _p;
    if (p == null) return;
    final c = TextEditingController(text: '${s.sisa > 0 ? s.sisa : 1}');
    final jumlah = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cetak Barcode', style: TextStyle(fontSize: 17)),
        content: SizedBox(
          width: 340,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${p.nama} ${m.nama}', style: const TextStyle(fontWeight: FontWeight.w600)),
              Text(s.barcode, style: const TextStyle(color: AppColors.accent, letterSpacing: 1)),
              if (p.mobilLabel.isNotEmpty) Text(p.mobilLabel, style: const TextStyle(color: AppColors.textSecondary)),
              const SizedBox(height: 12),
              TextField(
                controller: c,
                autofocus: true,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Jumlah label', suffixText: 'lembar'),
                onSubmitted: (_) => Navigator.pop(ctx, int.tryParse(c.text) ?? 0),
              ),
              const SizedBox(height: 4),
              TeksKecil('Sisa stok batch ini ${s.sisa} pcs'),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Batal')),
          FilledButton.icon(
            onPressed: () => Navigator.pop(ctx, int.tryParse(c.text) ?? 0),
            icon: const Icon(Icons.print_outlined, size: 18),
            label: const Text('Cetak'),
          ),
        ],
      ),
    );
    c.dispose();
    if (jumlah == null || !mounted) return;
    if (jumlah < 1 || jumlah > 500) {
      tampilkanError(context, 'Jumlah label 1 sampai 500');
      return;
    }
    try {
      await cetakLabel([
        LabelBarcode(
            nama: p.nama, mobil: p.mobilLabel, merk: m.nama, barcode: s.barcode, rak: s.rak ?? '', jumlah: jumlah),
      ]);
      if (mounted) tampilkanInfo(context, '$jumlah label ${p.nama} ${m.nama} dikirim ke printer');
    } catch (e) {
      if (mounted) tampilkanError(context, 'Gagal cetak: $e');
    }
  }

  bool _cocok(MerkDetail m) {
    if (_q.isEmpty) return true;
    final q = _q.toLowerCase();
    if (m.nama.toLowerCase().contains(q) || (m.sku ?? '').toLowerCase().contains(q)) return true;
    return m.stok.any((s) => s.sales.toLowerCase().contains(q) || s.barcode.toLowerCase().contains(q));
  }

  List<StokBatch> _batch(MerkDetail m) {
    if (_q.isEmpty || m.nama.toLowerCase().contains(_q.toLowerCase())) return m.stok;
    final q = _q.toLowerCase();
    return m.stok.where((s) => s.sales.toLowerCase().contains(q) || s.barcode.toLowerCase().contains(q)).toList();
  }

  @override
  Widget build(BuildContext context) {
    final p = _p;
    if (p == null) {
      return Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            tombolSekunder('Kembali', () => kembaliKeKatalog(context), icon: Icons.arrow_back),
            Expanded(child: _error != null ? MuatGagal(error: _error!, onUlang: _muat) : const Memuat()),
          ],
        ),
      );
    }

    final w = widget;
    final merkBebas = p.merk.where((m) => (!w.fokus || m.id == w.fokusMerk) && _cocok(m)).toList();
    final kelompok = p.kelompok
        .where((k) => !w.fokus || k.id == w.fokusKelompok || k.merk.any((m) => m.id == w.fokusMerk))
        .where((k) => k.merk.any(_cocok) || k.nama.toLowerCase().contains(_q.toLowerCase()))
        .toList();
    final merkFokus = [...merkBebas, for (final k in kelompok) ...k.merk].map((m) => m.nama).join(', ');

    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              tombolSekunder('Kembali', () => kembaliKeKatalog(context), icon: Icons.arrow_back),
              const SizedBox(width: 12),
              if (_loading) const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
              const Spacer(),
              if (_nilai) _Chip('Total Nilai Produk', rupiah(p.totalNilai)),
            ],
          ),
          const SizedBox(height: 12),
          _Header(
            produk: p,
            merk: w.fokus ? merkFokus : null,
            onEdit: () => _jalankan(() => dialogProduk(context, _api, produk: p)),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              if (w.fokus)
                tombolSekunder('Lihat semua merk produk ini', () => context.go('/katalog/produk/${p.id}'),
                    icon: Icons.unfold_more)
              else ...[
                tombolUtama(
                  'Tambah Merk',
                  () => _jalankan(() => dialogMerk(context, _api,
                      produkId: p.id, mobil: p.mobil, merkSudahAda: p.semuaMerk.map((m) => m.merkId).toSet())),
                  icon: Icons.add,
                ),
                const SizedBox(width: 8),
                tombolSekunder(
                  'Kelompokan Merk',
                  p.merk.length < 2 ? null : () => _jalankan(() => dialogKelompok(context, _api, produk: p)),
                  icon: Icons.workspaces_outline,
                ),
              ],
              const Spacer(),
              KotakCari(hint: 'Cari merk, sales, barcode...', lebar: 280, onCari: (q) => setState(() => _q = q)),
            ],
          ),
          const SizedBox(height: 12),
          Expanded(
            child: merkBebas.isEmpty && kelompok.isEmpty
                ? Panel(
                    child: Center(
                      child: Text(
                        _q.isEmpty ? 'Belum ada merk. Klik Tambah Merk.' : 'Tidak ada merk yang cocok',
                        style: const TextStyle(color: AppColors.textMuted),
                      ),
                    ),
                  )
                : ListView(
                    children: [
                      for (final m in merkBebas) _kartuMerk(m, false),
                      for (final k in kelompok) _panelKelompok(p, k),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _panelKelompok(ProdukDetail p, KelompokMerk k) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _kuningMuda,
        border: Border.all(color: _kuningGaris),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text('Kelompok Merk: ${k.nama}', style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600)),
              const SizedBox(width: 20),
              _Info('Total stok', angka(k.totalStok)),
              _Info('Stok ideal', angka(k.stokIdeal), sub: k.stokIdealOtomatis ? 'otomatis' : null),
              _Info('Kosong', '${k.persenKosong}%'),
              const Spacer(),
              tombolSekunder(
                  'Edit Kelompok', () => _jalankan(() => dialogKelompok(context, _api, produk: p, kelompok: k))),
              const SizedBox(width: 8),
              tombolSekunder(
                'Hapus Kelompok',
                () => _jalankan(() => dialogHapusKelompok(context, _api, k)),
                warna: const Color(0xFFDC2626),
              ),
            ],
          ),
          const SizedBox(height: 10),
          for (final m in k.merk.where(_cocok)) _kartuMerk(m, true),
        ],
      ),
    );
  }

  /// Harga Pasaran Umum; kursor diarahkan ke sini → muncul harga per mobil & harga pasaran lainnya (kalau ada).
  Widget _hargaPasaranUmum(MerkDetail m) {
    final info = _Info(
      'Harga Pasaran Umum',
      m.hargaPasaran == 0 ? '-' : rupiah(m.hargaPasaran),
      sub: m.hargaPasaranDiubah != null
          ? waktu(m.hargaPasaranDiubah)
          : m.hargaPasaranTanggal == null
              ? null
              : tanggal(m.hargaPasaranTanggal),
    );
    const kecil = TextStyle(fontSize: 11.5, color: Color(0xFFCBD5E1), height: 1.5);
    String jamUbah(String? w) => w == null ? '' : '  (${waktu(w)})';
    if (m.hargaMobil.isEmpty && m.hargaLain.isEmpty) return info;
    const judul = TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Colors.white);
    const isi = TextStyle(fontSize: 12.5, color: Colors.white, height: 1.5);
    return Tooltip(
      waitDuration: Duration.zero,
      preferBelow: true,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      richMessage: TextSpan(children: [
        if (m.hargaMobil.isNotEmpty) ...[
          const TextSpan(text: 'Harga Pasaran per Mobil\n', style: judul),
          for (final (i, h) in m.hargaMobil.indexed) ...[
            TextSpan(text: '${h.mobil}: ${rupiah(h.harga)}', style: isi),
            TextSpan(text: '${jamUbah(h.diubah)}${i < m.hargaMobil.length - 1 ? '\n' : ''}', style: kecil),
          ],
        ],
        if (m.hargaMobil.isNotEmpty && m.hargaLain.isNotEmpty) const TextSpan(text: '\n\n', style: isi),
        if (m.hargaLain.isNotEmpty) ...[
          const TextSpan(text: 'Harga Pasaran Lainnya\n', style: judul),
          for (final (i, h) in m.hargaLain.indexed) ...[
            TextSpan(text: '${h.nama}: ${rupiah(h.harga)}', style: isi),
            TextSpan(text: '${jamUbah(h.diubah)}${i < m.hargaLain.length - 1 ? '\n' : ''}', style: kecil),
          ],
        ],
      ]),
      child: MouseRegion(cursor: SystemMouseCursors.help, child: info),
    );
  }

  /// Rak merk + rak batch yang masih ada sisa, tanpa duplikat (mis. "A1, JH").
  String _rakMerk(MerkDetail m) {
    final rak = <String>{
      for (final r in [m.rak, ...m.stok.where((s) => s.sisa > 0).map((s) => s.rak)])
        if ((r ?? '').trim().isNotEmpty) r!.trim().toUpperCase(),
    };
    return rak.isEmpty ? '-' : rak.join(', ');
  }

  /// Pengaturan Umum "Hilangkan semua total nilai barang di katalog produk".
  bool get _nilai => ref.watch(tokoProvider).valueOrNull?.tampilNilaiKatalog ?? true;

  Widget _kartuMerk(MerkDetail m, bool dalamKelompok) {
    final batch = _batch(m);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 4,
                      runSpacing: 6,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(right: 12),
                          child: Text(m.nama, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                        ),
                        _Info('Total stok', angka(m.totalStok)),
                        if (!dalamKelompok) ...[
                          _Info('Stok ideal', angka(m.stokIdeal), sub: m.stokIdealOtomatis ? 'otomatis' : null),
                          _Info('Stok kosong', '${m.stokKosong} (${m.persenKosong}%)'),
                        ],
                        _Info('Rak', _rakMerk(m)),
                        _Info('Barcode', m.barcode.isEmpty ? '-' : m.barcode),
                        _Info('SKU', m.sku ?? '-'),
                        _Info(
                          'Tampilan Modal di Penjualan',
                          m.modalTampil == null ? '-' : rupiah(m.modalTampil!),
                          sub: [
                            if (m.modalTampilTanggal != null) tanggal(m.modalTampilTanggal),
                            m.modalOtomatis ? 'otomatis' : 'manual',
                          ].join(' · '),
                        ),
                        _hargaPasaranUmum(m),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  tombolSekunder(
                    'Edit Merk',
                    () => _jalankan(
                        () => dialogMerk(context, _api, produkId: widget.produkId, mobil: _p!.mobil, merk: m)),
                  ),
                  const SizedBox(width: 8),
                  tombolUtama('Tambah Stok', () => _jalankan(() => dialogStok(context, _api, merk: m)),
                      icon: Icons.add),
                  const SizedBox(width: 8),
                  tombolSekunder(
                    'Hapus Merk',
                    () => _jalankan(() => _hapus('Apakah yakin ingin hapus merk?', '/produk-merk/${m.id}',
                        pesan: 'Merk ${m.nama} beserta semua stoknya akan dihapus dari produk ini.')),
                    warna: const Color(0xFFDC2626),
                  ),
                ],
              ),
            ),
            AppTable<StokBatch>(
              shrinkWrap: true,
              kolom: const [
                Kolom('Sales', flex: 3),
                Kolom('Harga Satuan', flex: 2, align: TextAlign.right),
                Kolom('Jumlah', flex: 2, align: TextAlign.center),
                Kolom('Tanggal Masuk', flex: 2),
                Kolom('Barcode', flex: 3),
                Kolom('No Rak', flex: 1),
              ],
              rows: batch,
              kosong: 'Belum ada stok. Klik Tambah Stok.',
              warnaBaris: (s) => s.sisa == 0 ? const Color(0xFFF8FAFC) : null,
              onTapRow: (s, pos) => _aksiStok(m, s, pos),
              sel: (s, _) => [
                Sel(s.sales.isEmpty ? '-' : s.sales),
                Sel(rupiah(s.hargaModal)),
                Sel(s.sisa == s.jumlah ? '${s.sisa}' : '${s.sisa} / ${s.jumlah}',
                    warna: s.sisa == 0 ? AppColors.textMuted : null),
                Sel(tanggal(s.tanggalMasuk)),
                Sel(s.barcode),
                Sel(s.rak ?? '-'),
              ],
            ),
            if (_nilai)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                color: AppColors.surfaceAlt,
                alignment: Alignment.centerRight,
                child: Text.rich(
                  TextSpan(children: [
                    const TextSpan(text: 'Total Nilai Produk: ', style: TextStyle(color: AppColors.textSecondary)),
                    TextSpan(
                      text: rupiah(m.totalNilai),
                      style: const TextStyle(fontWeight: FontWeight.w600, color: AppColors.accent),
                    ),
                  ]),
                  style: const TextStyle(fontSize: 13),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  final ProdukDetail produk;
  final String? merk;
  final VoidCallback onEdit;

  const _Header({required this.produk, this.merk, required this.onEdit});

  @override
  Widget build(BuildContext context) {
    final bagian = [
      produk.nama,
      if (produk.mobilText.isNotEmpty) produk.mobilText,
      if (merk != null && merk!.isNotEmpty) 'Merk $merk',
      if (produk.rak.isNotEmpty) 'Rak ${produk.rak.replaceAll(',', ' ')}',
      if (produk.barcode.isNotEmpty) 'Barcode ${produk.barcode}',
    ];
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: _hijauMuda,
        border: Border.all(color: _hijauGaris),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  bagian.join('   |   '),
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
                ),
                if (produk.note.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(produk.note, style: const TextStyle(fontSize: 13, color: AppColors.textSecondary)),
                ],
              ],
            ),
          ),
          const SizedBox(width: 12),
          _Info('Total stok', angka(produk.totalStok)),
          _Info('Stok ideal', angka(produk.stokIdeal)),
          const SizedBox(width: 8),
          tombolSekunder('Edit Produk', onEdit, icon: Icons.edit_outlined),
        ],
      ),
    );
  }
}

class _Info extends StatelessWidget {
  final String label;
  final String nilai;
  final String? sub;

  const _Info(this.label, this.nilai, {this.sub});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, style: const TextStyle(fontSize: 11, color: AppColors.textMuted)),
          Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(nilai, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
              if (sub != null) ...[const SizedBox(width: 4), TeksKecil('($sub)')],
            ],
          ),
        ],
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  final String label;
  final String nilai;

  const _Chip(this.label, this.nilai);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(color: AppColors.accentSurface, borderRadius: BorderRadius.circular(8)),
      child: Text.rich(
        TextSpan(children: [
          TextSpan(text: '$label: ', style: const TextStyle(color: AppColors.textSecondary)),
          TextSpan(text: nilai, style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.accent)),
        ]),
        style: const TextStyle(fontSize: 13.5),
      ),
    );
  }
}
