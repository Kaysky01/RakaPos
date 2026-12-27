import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../katalog/ui.dart';
import '../laporan/ui.dart';
import '../providers/auth_provider.dart';
import '../services/api_service.dart';
import '../tampilan/logo.dart';
import '../theme/app_theme.dart';
import '../util/cetak.dart';
import '../util/format.dart';
import '../util/perangkat.dart';
import '../widgets/app_table.dart';
import '../widgets/dialogs.dart';
import '../widgets/widgets.dart';

const _merah = Color(0xFFDC2626);

/// Popup "Bayar Bon" di layar penjualan: daftar hutang customer, klik baris → bayar.
/// Mengembalikan true kalau ada pembayaran yang dicatat.
Future<bool> dialogBayarBon(BuildContext context) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => Dialog(
        child: SizedBox(
          width: 1150,
          height: MediaQuery.of(ctx).size.height * 0.85,
          child: const HutangCustomerScreen(bolehBayar: true, dalamDialog: true),
        ),
      ),
    ) ??
    false;

/// Hutang Customer (PDF): nota bon yang belum lunas. Klik baris → popup detail / Bayar Hutang.
/// Bayar bon hanya dari layar penjualan ([bolehBayar]); di menu Admin daftar ini hanya untuk dilihat.
class HutangCustomerScreen extends ConsumerStatefulWidget {
  final bool bolehBayar;
  final bool dalamDialog;

  const HutangCustomerScreen({super.key, this.bolehBayar = false, this.dalamDialog = false});

  @override
  ConsumerState<HutangCustomerScreen> createState() => _HutangCustomerScreenState();
}

class _HutangCustomerScreenState extends ConsumerState<HutangCustomerScreen> {
  String _q = '';
  List<Map<String, dynamic>> _nota = const [];
  int _jumlah = 0;
  bool _loading = true;
  bool _adaBayar = false;
  Object? _error;

  ApiService get _api => ref.read(apiServiceProvider);

  /// Popup Bayar Bon di penjualan: nota & jumlah hutang baru tampil setelah dicari. Menu Admin tetap langsung tampil.
  bool get _belumCari => widget.dalamDialog && _q.length < minHurufCari;

  @override
  void initState() {
    super.initState();
    _muat();
  }

  Future<void> _muat() async {
    if (_belumCari) {
      setState(() {
        _nota = const [];
        _jumlah = 0;
        _loading = false;
        _error = null;
      });
      return;
    }
    final q = _q;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final d = await _api.get('/hutang-customer', query: {'q': q}) as Map<String, dynamic>;
      if (mounted && q == _q) {
        setState(() {
          _nota = daftar(d['nota']);
          _jumlah = nInt(d['jumlah_hutang']);
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted && q == _q) {
        setState(() {
          _error = e;
          _loading = false;
        });
      }
    }
  }

  Future<void> _bayar(Map<String, dynamic> n) async {
    // Hasil dialog: null = batal, false = dibayar sebagian, true = lunas.
    final lunas = await showDialog<bool>(
      context: context,
      builder: (_) => _DialogBayarHutang(
          api: _api, id: n['id'] as String, bolehBayar: widget.bolehBayar, terminal: ref.read(terminalProvider)),
    );
    if (lunas == null || !mounted) return;
    _adaBayar = true;
    tampilkanInfo(context, 'Pembayaran hutang ${n['customer']} dicatat${lunas ? ' · LUNAS' : ''}');
    _muat();
    // Lunas: nota putih (nota biasa, tanpa tanda BON) langsung dicetak di komputer penjualan ini.
    // Kasir hanya menerima pemberitahuan sebagai bukti bayar (tanpa cetak).
    if (lunas) await _cetakNotaLunas(n['id'] as String);
  }

  Future<void> _cetakNotaLunas(String id) async {
    try {
      final nota = await _api.get('/penjualan/$id') as Map<String, dynamic>;
      final toko = await ref.read(tokoProvider.future);
      Uint8List? logo;
      try {
        logo = await ref.read(logoProvider.future);
      } catch (_) {}
      await cetakNota({...nota, 'lunas_bon': true, 'dibayar_at': DateTime.now().toIso8601String()}, toko, logo: logo);
    } catch (e) {
      if (mounted) tampilkanError(context, 'Nota lunas gagal dicetak: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.dalamDialog)
            Row(
              children: [
                const Text('Bayar Bon', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
                const SizedBox(width: 12),
                const Text('Pilih nota bon customer yang dibayar', style: TextStyle(color: AppColors.textSecondary)),
                const Spacer(),
                IconButton(onPressed: () => Navigator.pop(context, _adaBayar), icon: const Icon(Icons.close)),
              ],
            )
          else ...[
            const PageHeader(title: 'Hutang Customer'),
            const SizedBox(height: 6),
            const Text('Pembayaran bon dilakukan dari layar Penjualan (tombol Bayar Bon). Di sini hanya untuk melihat.',
                style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary)),
          ],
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
                        KotakCari(
                          hint: 'Cari customer, no member, no telp, no nota...',
                          lebar: 360,
                          autofocus: widget.dalamDialog,
                          onCari: (q) {
                            _q = q;
                            _muat();
                          },
                        ),
                        const Spacer(),
                        if (!_belumCari)
                          Text('${_nota.length} nota belum lunas',
                              style: const TextStyle(fontSize: 13, color: AppColors.textSecondary)),
                      ],
                    ),
                  ),
                  Expanded(
                    child: _error != null
                        ? MuatGagal(error: _error!, onUlang: _muat)
                        : _loading && _nota.isEmpty
                            ? const Memuat()
                            : AppTable<Map<String, dynamic>>(
                                kolom: const [
                                  Kolom('Jatuh Tempo', flex: 2),
                                  Kolom('Customer', flex: 3),
                                  Kolom('No Nota', flex: 2),
                                  Kolom('Total Hutang', flex: 2, align: TextAlign.right),
                                  Kolom('Sisa Hutang', flex: 2, align: TextAlign.right),
                                  Kolom('Tanggal waktu hutang', flex: 2),
                                  Kolom('Jumlah barang', flex: 1, align: TextAlign.center),
                                  Kolom('Aksi', flex: 1, align: TextAlign.center),
                                ],
                                rows: _nota,
                                kosong: _belumCari
                                    ? 'Cari dulu customer atau no nota yang mau dibayar (minimal $minHurufCari huruf)'
                                    : 'Tidak ada hutang customer',
                                warnaBaris: (n) => n['lewat_tempo'] == true ? const Color(0xFFFEF2F2) : null,
                                onTapRow: (n, _) => _bayar(n),
                                sel: (n, _) {
                                  final lewat = n['lewat_tempo'] == true;
                                  return [
                                    Sel(n['jatuh_tempo'] == null ? '-' : tanggalPanjang(n['jatuh_tempo']),
                                        tebal: lewat, warna: lewat ? _merah : null),
                                    Sel('${n['customer']}', tebal: true),
                                    Sel('${n['no_nota']}'),
                                    selAngka(rupiah(nInt(n['total_hutang']))),
                                    selAngka(rupiah(nInt(n['sisa_hutang'])), tebal: true, warna: _merah),
                                    Sel(waktu(n['waktu'])),
                                    Text('${n['jumlah_barang']}', textAlign: TextAlign.center, style: angkaStyle),
                                    Center(
                                      child: FilledButton.tonal(
                                        onPressed: () => _bayar(n),
                                        style: FilledButton.styleFrom(visualDensity: VisualDensity.compact),
                                        child: Text(widget.bolehBayar ? 'Bayar' : 'Detail'),
                                      ),
                                    ),
                                  ];
                                },
                              ),
                  ),
                  if (!_belumCari)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                      decoration: const BoxDecoration(
                        color: AppColors.accentLight,
                        border: Border(top: BorderSide(color: AppColors.border)),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          const Text('Jumlah Hutang Customer: ', style: TextStyle(color: AppColors.textSecondary)),
                          Text(rupiah(_jumlah),
                              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: _merah)),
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

/// Popup Bayar Hutang: barang di nota, total & sisa hutang, jumlah bayar, metode. Uang masuk ke saldo kas hari ini.
class _DialogBayarHutang extends StatefulWidget {
  final ApiService api;
  final String id;

  /// false = hanya melihat (menu Admin); bayar bon dilakukan dari layar penjualan.
  final bool bolehBayar;

  /// Komputer penjualan ini: pembayaran masuk antrian kasir di kotak komputer ini.
  final String? terminal;

  const _DialogBayarHutang({required this.api, required this.id, this.bolehBayar = true, this.terminal});

  @override
  State<_DialogBayarHutang> createState() => _DialogBayarHutangState();
}

class _DialogBayarHutangState extends State<_DialogBayarHutang> {
  final _jumlah = TextEditingController();
  Map<String, dynamic>? _d;
  Object? _error;
  String _metode = 'cash';
  bool _simpan = false;

  @override
  void initState() {
    super.initState();
    _muat();
  }

  @override
  void dispose() {
    _jumlah.dispose();
    super.dispose();
  }

  Future<void> _muat() async {
    try {
      final d = await widget.api.get('/hutang-customer/${widget.id}') as Map<String, dynamic>;
      if (!mounted) return;
      setState(() {
        _d = d;
        _jumlah.text = angka(nInt(d['sisa_hutang']));
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _bayar() async {
    final d = _d!;
    final sisa = nInt(d['sisa_hutang']);
    final jumlah = parseRupiah(_jumlah.text);
    if (jumlah <= 0 || jumlah > sisa) {
      tampilkanError(context, 'Jumlah bayar harus 1–${rupiah(sisa)}');
      return;
    }
    final lunas = jumlah == sisa;
    if (!await konfirmasi(context,
        judul: 'Apakah Sudah Benar ?',
        pesan: '${d['customer']} membayar ${rupiah(jumlah)} (${labelMetode(_metode)})\n'
            '${lunas ? 'Hutang nota ini lunas.' : 'Sisa hutang menjadi ${rupiah(sisa - jumlah)}.'}')) {
      return;
    }
    setState(() => _simpan = true);
    try {
      await widget.api.post(
          '/hutang-customer/${widget.id}/bayar', {'jumlah': jumlah, 'metode': _metode, 'terminal': widget.terminal});
      if (mounted) Navigator.pop(context, lunas);
    } catch (e) {
      if (mounted) {
        setState(() => _simpan = false);
        tampilkanError(context, e);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _d;
    return Dialog(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 900, maxHeight: MediaQuery.of(context).size.height * 0.9),
        child: _error != null
            ? Padding(padding: const EdgeInsets.all(24), child: Text('$_error'))
            : d == null
                ? const SizedBox(height: 200, child: Memuat())
                : _isi(d),
      ),
    );
  }

  Widget _isi(Map<String, dynamic> d) {
    final items = daftar(d['items']);
    final riwayat = daftar(d['pembayaran']);
    const label = TextStyle(fontSize: 13.5, color: AppColors.textSecondary);
    Widget baris(String l, Widget v) => Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(children: [SizedBox(width: 160, child: Text(l, style: label)), Expanded(child: v)]),
        );

    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(widget.bolehBayar ? 'Bayar Hutang' : 'Detail Hutang',
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              const Spacer(),
              IconButton(onPressed: _simpan ? null : () => Navigator.pop(context), icon: const Icon(Icons.close)),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Customer ${d['customer']}   |   Tanggal Bon ${tanggal(d['tanggal_bon'])}   |   '
            'Jatuh Tempo ${d['jatuh_tempo'] == null ? '-' : tanggal(d['jatuh_tempo'])}   |   Nota ${d['no_nota']}',
            style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 12),
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Panel(
                    child: AppTable<Map<String, dynamic>>(
                      shrinkWrap: true,
                      kolom: const [
                        Kolom('Barang', flex: 3),
                        Kolom('Mobil', flex: 3),
                        Kolom('Merk', flex: 2),
                        Kolom('Harga satuan', flex: 2, align: TextAlign.right),
                        Kolom('Jumlah', flex: 1, align: TextAlign.center),
                        Kolom('Kode Barcode', flex: 2),
                      ],
                      rows: items,
                      sel: (it, _) => [
                        Sel('${it['nama']}', tebal: true),
                        Sel('${it['mobil']}'),
                        Sel('${it['merk']}'),
                        selAngka(angka(nInt(it['harga_satuan']))),
                        Tooltip(
                          message: nInt(it['retur']) > 0 ? '${it['retur']} sudah diretur' : '',
                          child: Text(
                            nInt(it['retur']) > 0 ? '${it['qty']} (retur ${it['retur']})' : '${it['qty']}',
                            textAlign: TextAlign.center,
                            style: angkaStyle,
                          ),
                        ),
                        Sel('${it['barcode']}', warna: AppColors.accent),
                      ],
                    ),
                  ),
                  if (riwayat.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    const Text('Riwayat pembayaran', style: label),
                    const SizedBox(height: 4),
                    for (final r in riwayat)
                      Text(
                          '${waktu(r['waktu'])}  ·  ${rupiah(nInt(r['jumlah']))}  ·  ${labelMetode(r['metode'])}  ·  ${r['kasir']}',
                          style: angkaStyle),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          baris('Total Hutang', Text(rupiah(nInt(d['total_hutang'])), style: angkaStyle)),
          baris(
              'Sisa Hutang',
              Text(rupiah(nInt(d['sisa_hutang'])),
                  style: angkaStyle.copyWith(fontWeight: FontWeight.w700, color: _merah))),
          if (widget.bolehBayar) ...[
            baris(
              'Jumlah Bayar',
              Align(
                alignment: Alignment.centerLeft,
                child: SizedBox(
                  width: 220,
                  child: TextField(
                    controller: _jumlah,
                    autofocus: true,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly, RibuanFormatter()],
                    decoration: const InputDecoration(prefixText: 'Rp ', isDense: true),
                    onSubmitted: (_) => _simpan ? null : _bayar(),
                  ),
                ),
              ),
            ),
            baris('Metode Pembayaran', PilihMetode(nilai: _metode, onChanged: (m) => setState(() => _metode = m))),
          ],
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                  onPressed: _simpan ? null : () => Navigator.pop(context),
                  child: Text(widget.bolehBayar ? 'Batal' : 'Tutup')),
              const SizedBox(width: 8),
              if (widget.bolehBayar)
                FilledButton(
                  onPressed: _simpan ? null : _bayar,
                  child: _simpan
                      ? const SizedBox(
                          width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : const Text('Bayar'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
