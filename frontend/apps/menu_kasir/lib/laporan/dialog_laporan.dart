import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/auth_provider.dart';
import '../theme/app_theme.dart';
import '../util/format.dart';
import '../widgets/app_table.dart';
import '../widgets/dialogs.dart';
import 'ui.dart';

/// Kerangka popup laporan: judul, isi, tombol Tutup.
class _PopupLaporan extends StatelessWidget {
  final String judul;
  final Widget child;
  final double lebar;
  final Widget? aksi;

  const _PopupLaporan({required this.judul, required this.child, this.lebar = 900, this.aksi});

  @override
  Widget build(BuildContext context) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: lebar, maxHeight: MediaQuery.of(context).size.height * 0.9),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 18, 16, 12),
                child: Row(
                  children: [
                    Expanded(child: Text(judul, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600))),
                    if (aksi != null) aksi!,
                  ],
                ),
              ),
              Flexible(child: SingleChildScrollView(padding: const EdgeInsets.symmetric(horizontal: 24), child: child)),
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 14, 24, 18),
                child: Center(
                  child: SizedBox(
                    width: 160,
                    child: OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('Tutup')),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
}

// ---------------------------------------------------------------- Rincian

class _BarisRincian {
  final String label;
  final int? cash, transfer, bon;
  final int total;
  final bool tebal;

  const _BarisRincian(this.label, this.cash, this.transfer, this.bon, this.total, {this.tebal = false});
}

/// Satu kelompok di popup rincian (Omset, Laba Kotor, ...): kartu dengan garis warna di kiri.
class _Bagian {
  final String judul;
  final IconData ikon;
  final Color warna;
  final List<_BarisRincian> baris;
  final bool utama;

  const _Bagian(this.judul, this.ikon, this.warna, this.baris, {this.utama = false});
}

int? _bukanNol(int v) => v == 0 ? null : v;

/// Popup "Tampilkan Secara Detail": Laporan Pembukuan per Cash / TF / Bon.
/// Baris retur dan pembayaran bon hanya muncul kalau ada (PDF hal. 2 vs hal. 3).
class RincianDialog extends StatelessWidget {
  final Map<String, dynamic> rincian;
  final String periode;

  const RincianDialog({super.key, required this.rincian, required this.periode});

  // Lebar kolom: rincian, cash, tf, bon, total.
  static const _flex = [26, 16, 16, 16, 18];

  @override
  Widget build(BuildContext context) {
    final r = rincian;
    final jual = Kanal.dari(r['penjualan']);
    final retur = Kanal.dari(r['retur']);
    final pdp = Kanal.dari(r['pendapatan']);
    final harian = Kanal.dari(r['pengeluaran_harian']);
    final kary = Kanal.dari(r['pengeluaran_karyawan']);
    final keluar = Kanal.dari(r['pengeluaran']);
    final bayarBon = Kanal.dari(r['bayar_bon']);
    final kas = Kanal.dari(r['pemasukan_kas']);
    final modal = nInt(r['modal']);
    final modalRetur = nInt(r['modal_retur']);
    final labaKotor = nInt(r['laba_kotor']);

    final bagian = <_Bagian>[
      _Bagian('Omset', Icons.shopping_bag_outlined, AppColors.accent, [
        // Uang muka bon ikut Penjualan Lunas (cash); sisa bon = Penjualan Hutang.
        _BarisRincian('Penjualan Lunas', jual.cash, jual.transfer, null, jual.cash + jual.transfer),
        _BarisRincian('Penjualan Hutang', null, null, jual.bon, jual.bon),
        if (retur.total != 0)
          _BarisRincian('Retur Penjualan', -retur.cash, -retur.transfer, _bukanNol(-retur.bon), -retur.total),
        _BarisRincian('Total', pdp.cash, pdp.transfer, pdp.bon, pdp.total, tebal: true),
      ]),
      // Laba Kotor = Omset (sudah dipotong retur) − Modal Barang (semua terjual) + Modal Barang Retur (masuk stok lagi).
      _Bagian('Laba Kotor', Icons.trending_up, AppColors.success, [
        _BarisRincian('Omset', pdp.cash, pdp.transfer, pdp.bon, pdp.total),
        _BarisRincian('Modal Barang', null, null, null, -modal),
        _BarisRincian('Modal Barang Retur', null, null, null, modalRetur),
        _BarisRincian('Total', null, null, null, labaKotor, tebal: true),
      ]),
      _Bagian('Pengeluaran Operasional', Icons.receipt_long_outlined, AppColors.warning, [
        _BarisRincian('Pengeluaran Harian', -harian.cash, -harian.transfer, null, -harian.total),
        _BarisRincian('Pengeluaran Karyawan', -kary.cash, -kary.transfer, null, -kary.total),
        _BarisRincian('Total', -keluar.cash, -keluar.transfer, null, -keluar.total, tebal: true),
      ]),
      _Bagian(
          'Laba Bersih',
          Icons.savings_outlined,
          const Color(0xFF7C3AED),
          [
            _BarisRincian('Laba Kotor', null, null, null, labaKotor),
            _BarisRincian('Pengeluaran Operasional', -keluar.cash, -keluar.transfer, null, -keluar.total),
            _BarisRincian('Total', null, null, null, nInt(r['laba_bersih']), tebal: true),
          ],
          utama: true),
      _Bagian('Pemasukan Kas', Icons.account_balance_wallet_outlined, AppColors.info, [
        _BarisRincian('Penjualan Lunas', pdp.cash, pdp.transfer, null, pdp.cash + pdp.transfer),
        if (bayarBon.total != 0)
          _BarisRincian('Pembayaran Bon', bayarBon.cash, bayarBon.transfer, null, bayarBon.total),
        _BarisRincian('Pengeluaran Operasional', -keluar.cash, -keluar.transfer, null, -keluar.total),
        _BarisRincian('Total', kas.cash, kas.transfer, null, kas.total, tebal: true),
      ]),
    ];

    return _PopupLaporan(
      judul: 'Laporan Pembukuan  ·  $periode',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _kepala(),
          const SizedBox(height: 10),
          for (final b in bagian) _kartu(b),
        ],
      ),
    );
  }

  static Widget _kolom(int i, Widget w) => Expanded(flex: _flex[i], child: w);

  static Widget _kepala() {
    Widget t(String s, {bool kanan = true}) => Text(
          s,
          textAlign: kanan ? TextAlign.right : TextAlign.left,
          style: const TextStyle(
              fontSize: 11.5, fontWeight: FontWeight.w700, letterSpacing: 0.5, color: AppColors.textSecondary),
        );
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 10, 14, 10),
      decoration: BoxDecoration(color: AppColors.surfaceAlt, borderRadius: BorderRadius.circular(8)),
      child: Row(children: [
        _kolom(0, t('RINCIAN TRANSAKSI', kanan: false)),
        _kolom(1, t('CASH')),
        _kolom(2, t('TF/REKENING')),
        _kolom(3, t('BON')),
        _kolom(4, t('TOTAL')),
      ]),
    );
  }

  static Widget _kartu(_Bagian g) {
    Widget angka(int? v, {bool tebal = false, bool warnai = false, double ukuran = 13}) {
      if (v == null) return const SizedBox.shrink();
      final warna = v == 0
          ? AppColors.textMuted
          : warnai && v < 0
              ? AppColors.error
              : AppColors.textPrimary;
      return Text(
        rupiahTanda(v),
        textAlign: TextAlign.right,
        style:
            angkaStyle.copyWith(fontSize: ukuran, fontWeight: tebal ? FontWeight.w700 : FontWeight.w400, color: warna),
      );
    }

    Widget baris(_BarisRincian b) {
      final ukuranTotal = b.tebal && g.utama ? 15.0 : 13.0;
      return Container(
        padding: const EdgeInsets.fromLTRB(14, 9, 14, 9),
        decoration: BoxDecoration(
          color: b.tebal ? g.warna.withValues(alpha: 0.07) : null,
          border: b.tebal ? Border(top: BorderSide(color: g.warna.withValues(alpha: 0.25))) : null,
        ),
        child: Row(children: [
          _kolom(
            0,
            Text(b.label,
                style: TextStyle(
                  fontSize: b.tebal ? 13.5 : 13,
                  fontWeight: b.tebal ? FontWeight.w700 : FontWeight.w400,
                  color: b.tebal ? g.warna : AppColors.textPrimary,
                )),
          ),
          _kolom(1, angka(b.cash, tebal: b.tebal)),
          _kolom(2, angka(b.transfer, tebal: b.tebal)),
          _kolom(3, angka(b.bon, tebal: b.tebal)),
          _kolom(4, angka(b.total, tebal: true, warnai: true, ukuran: ukuranTotal)),
        ]),
      );
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: g.utama ? g.warna.withValues(alpha: 0.45) : AppColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(width: 4, color: g.warna),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
                    child: Row(children: [
                      Icon(g.ikon, size: 16, color: g.warna),
                      const SizedBox(width: 8),
                      Text(g.judul, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: g.warna)),
                    ]),
                  ),
                  for (var i = 0; i < g.baris.length; i++) ...[
                    if (i > 0 && !g.baris[i].tebal)
                      const Divider(height: 1, thickness: 0.6, indent: 14, endIndent: 14, color: AppColors.border),
                    baris(g.baris[i]),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- Keuangan keseluruhan

/// Popup "Laporan Keuangan Keseluruhan Waktu": posisi saldo, barang, dan bon saat ini.
class KeseluruhanDialog extends ConsumerStatefulWidget {
  const KeseluruhanDialog({super.key});

  @override
  ConsumerState<KeseluruhanDialog> createState() => _KeseluruhanDialogState();
}

class _KeseluruhanDialogState extends ConsumerState<KeseluruhanDialog> {
  Map<String, dynamic>? _data;
  String? _error;

  @override
  void initState() {
    super.initState();
    _muat();
  }

  Future<void> _muat() async {
    try {
      final d = await ref.read(apiServiceProvider).get('/laporan/keseluruhan') as Map<String, dynamic>;
      if (mounted) setState(() => _data = d);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    return _PopupLaporan(
      judul: 'Laporan Keuangan Keseluruhan Waktu',
      lebar: 860,
      aksi: OutlinedButton.icon(
        onPressed: () async {
          await showDialog(context: context, builder: (_) => const RiwayatPenarikanDialog());
          _muat();
        },
        icon: const Icon(Icons.history, size: 16),
        label: const Text('Riwayat Penarikan Saldo'),
      ),
      child: _isi(),
    );
  }

  Widget _isi() {
    if (_error != null) return Padding(padding: const EdgeInsets.all(24), child: Text(_error!));
    final d = _data;
    if (d == null) return const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()));
    final saldo = Kanal.dari(d['saldo_kas']);
    final barang = d['barang'] as Map<String, dynamic>;
    final bon = d['bon_customer'] as Map<String, dynamic>;
    final kotor = d['saldo_kotor'] as Map<String, dynamic>;
    final bersih = d['saldo_bersih'] as Map<String, dynamic>;
    Color? merah(int v) => v < 0 ? AppColors.error : null;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          flex: 4,
          child: Column(
            children: [
              KartuAngka(judul: 'Saldo Kas', isi: [
                BarisAngka('Cash', rupiahTanda(saldo.cash), warna: merah(saldo.cash)),
                BarisAngka('Rekening', rupiahTanda(saldo.transfer), warna: merah(saldo.transfer)),
                const GarisTotal(),
                BarisAngka('Total', rupiahTanda(saldo.total), tebal: true, warna: merah(saldo.total)),
              ]),
              const SizedBox(height: 12),
              KartuAngka(judul: 'Jumlah Seluruh Nilai Barang', isi: [
                BarisAngka('Barang cash', rupiah(nInt(barang['cash']))),
                BarisAngka('Barang hutang', rupiah(nInt(barang['hutang']))),
                const GarisTotal(),
                BarisAngka('Total', rupiah(nInt(barang['total'])), tebal: true),
              ]),
              const SizedBox(height: 12),
              KartuAngka(judul: 'Jumlah Seluruh Bon Customer', isi: [
                BarisAngka('${angka(nInt(bon['nota']))} nota', rupiah(nInt(bon['jumlah'])), tebal: true),
              ]),
            ],
          ),
        ),
        const SizedBox(width: 16),
        Expanded(
          flex: 6,
          child: Column(
            children: [
              KartuAngka(judul: 'Saldo Kotor yang Dapat Diambil', isi: [
                BarisAngka('Saldo kas', rupiahTanda(nInt(kotor['saldo_kas']))),
                BarisAngka('Total hutang ke sales', rupiahTanda(-nInt(kotor['hutang_sales']))),
                const GarisTotal(),
                BarisAngka('Total', rupiahTanda(nInt(kotor['total'])), tebal: true, warna: merah(nInt(kotor['total']))),
              ]),
              const SizedBox(height: 12),
              KartuAngka(judul: 'Saldo Bersih yang Dapat Diambil', isi: [
                BarisAngka('Saldo kas', rupiahTanda(nInt(bersih['saldo_kas']))),
                BarisAngka('Total hutang ke sales', rupiahTanda(-nInt(bersih['hutang_sales']))),
                BarisAngka('Nilai barang sedang dalam orderan', rupiahTanda(-nInt(bersih['nilai_order']))),
                BarisAngka('Nilai stok kosong belum diorder', rupiahTanda(-nInt(bersih['stok_kosong']))),
                const GarisTotal(),
                BarisAngka('Total', rupiahTanda(nInt(bersih['total'])),
                    tebal: true, warna: merah(nInt(bersih['total']))),
              ]),
              const SizedBox(height: 8),
              const Text(
                'Stok kosong = kekurangan dari stok ideal (di luar yang sedang diorder) × harga modal terakhir.',
                style: TextStyle(fontSize: 12, color: AppColors.textMuted),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Popup Riwayat Penarikan Saldo, dengan Hapus (saldo kas kembali seperti sebelum dikirim).
class RiwayatPenarikanDialog extends ConsumerStatefulWidget {
  const RiwayatPenarikanDialog({super.key});

  @override
  ConsumerState<RiwayatPenarikanDialog> createState() => _RiwayatPenarikanDialogState();
}

class _RiwayatPenarikanDialogState extends ConsumerState<RiwayatPenarikanDialog> {
  List<Map<String, dynamic>>? _list;
  String? _error;

  @override
  void initState() {
    super.initState();
    _muat();
  }

  Future<void> _muat() async {
    try {
      final d = await ref.read(apiServiceProvider).get('/penarikan-saldo');
      if (mounted) setState(() => _list = daftar(d));
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  Future<void> _hapus(Map<String, dynamic> p) async {
    final ok = await konfirmasiHapus(context,
        pesan: '${rupiah(nInt(p['jumlah']))} atas nama ${p['atas_nama']}. Saldo kas akan kembali bertambah.');
    if (!ok) return;
    try {
      await ref.read(apiServiceProvider).delete('/penarikan-saldo/${p['id']}');
      _muat();
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = _list;
    return _PopupLaporan(
      judul: 'Riwayat Penarikan Saldo',
      lebar: 980,
      child: _error != null
          ? Text(_error!)
          : list == null
              ? const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()))
              : Panel(
                  child: AppTable<Map<String, dynamic>>(
                    shrinkWrap: true,
                    kosong: 'Belum ada penarikan saldo',
                    kolom: const [
                      Kolom('Kategori', flex: 4),
                      Kolom('Jumlah', flex: 3, align: TextAlign.right),
                      Kolom('Tanggal waktu', flex: 3),
                      Kolom('Ke atas nama', flex: 3),
                      Kolom('Pembayaran', flex: 4),
                      Kolom('Kasir', flex: 3),
                      Kolom('Status', flex: 3),
                      Kolom('', flex: 1, align: TextAlign.center),
                    ],
                    rows: list,
                    sel: (p, _) => [
                      Sel(kategoriPenarikan(p)),
                      selAngka(rupiah(nInt(p['jumlah'])), tebal: true),
                      Sel(waktu(p['waktu'])),
                      Sel('${p['atas_nama']}'),
                      Sel(p['metode'] == 'transfer' ? 'Transfer (${p['rekening'] ?? '-'})' : 'Cash'),
                      Sel('${p['kasir']}'),
                      p['status'] == 'diterima'
                          ? Sel('Diterima ${p['penerima'] ?? ''}', warna: AppColors.success)
                          : const Sel('Menunggu konfirmasi', warna: Color(0xFFB45309)),
                      // Kiriman ke toko pusat yang sudah diterima sudah masuk kas pusat: tidak bisa dihapus.
                      p['tujuan'] == 'toko' && p['status'] == 'diterima'
                          ? const SizedBox.shrink()
                          : TombolHapus(onTap: () => _hapus(p)),
                    ],
                  ),
                ),
    );
  }
}

// ---------------------------------------------------------------- Kinerja karyawan

/// Popup Kinerja Karyawan untuk periode laporan yang sedang dibuka.
class KinerjaDialog extends ConsumerStatefulWidget {
  final DateTimeRange rentang;

  const KinerjaDialog({super.key, required this.rentang});

  @override
  ConsumerState<KinerjaDialog> createState() => _KinerjaDialogState();
}

class _KinerjaDialogState extends ConsumerState<KinerjaDialog> {
  Map<String, dynamic>? _data;
  String? _error;

  @override
  void initState() {
    super.initState();
    _muat();
  }

  Future<void> _muat() async {
    try {
      final d = await ref.read(apiServiceProvider).get('/laporan/kinerja', query: {
        'dari': isoTanggal(widget.rentang.start),
        'sampai': isoTanggal(widget.rentang.end),
      }) as Map<String, dynamic>;
      if (mounted) setState(() => _data = d);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.rentang;
    final periode = r.start == r.end ? tanggal(r.start) : '${tanggal(r.start)} – ${tanggal(r.end)}';
    final d = _data;
    return _PopupLaporan(
      judul: 'Kinerja Karyawan  ·  $periode',
      lebar: 1100,
      child: _error != null
          ? Text(_error!)
          : d == null
              ? const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()))
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Panel(
                      child: AppTable<Map<String, dynamic>>(
                        shrinkWrap: true,
                        kosong: 'Belum ada karyawan',
                        kolom: const [
                          Kolom('Nama', flex: 3),
                          Kolom('Pekerjaan', flex: 2),
                          Kolom('Total penjualan rill', flex: 3, align: TextAlign.right),
                          Kolom('Nilai harga pasaran', flex: 3, align: TextAlign.right),
                          Kolom('Keuntungan & persentase', flex: 4, align: TextAlign.right),
                          Kolom('Total nota', flex: 2, align: TextAlign.right),
                          Kolom('Poin', flex: 2, align: TextAlign.right),
                          Kolom('Kehadiran', flex: 2, align: TextAlign.right),
                        ],
                        rows: daftar(d['karyawan']),
                        sel: (k, _) => [
                          Sel('${k['nama']}', tebal: true),
                          Sel('${k['pekerjaan']}'),
                          selAngka(rupiah(nInt(k['total']))),
                          selAngka(rupiah(nInt(k['nilai_pasaran']))),
                          selAngka('${rupiahTanda(nInt(k['keuntungan']))}  (${_persen(k['persen'])})'),
                          selAngka(angka(nInt(k['jumlah_nota']))),
                          selAngka(angka(nInt(k['poin'])), tebal: true, warna: AppColors.accent),
                          selAngka('${angka(nInt(k['kehadiran']))} hari'),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Penjualan atas nama pembuat nota. ${d['poin_aktif'] == false ? 'Sistem point dimatikan' : d['keterangan_poin'] ?? '1 poin tiap ${rupiah(nInt(d['poin_per_nominal']))}'}. '
                            'Kehadiran dari daftar hadir Uang Harian di Pembukuan.',
                            style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                          ),
                        ),
                        const Text('Total semua poin karyawan',
                            style: TextStyle(fontSize: 13, color: AppColors.textSecondary)),
                        const SizedBox(width: 10),
                        Text(angka(nInt(d['total_poin'])),
                            style: angkaStyle.copyWith(
                                fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.accent)),
                      ],
                    ),
                  ],
                ),
    );
  }
}

String _persen(Object? v) {
  final p = (v as num?)?.toDouble() ?? 0;
  return '${p.toStringAsFixed(1).replaceAll('.', ',')}%';
}

String persenTeks(Object? v) => _persen(v);

// ---------------------------------------------------------------- Per toko

/// Perbandingan antar toko + total gabungan untuk rentang tanggal yang sama dengan Menu Laporan.
/// Regional = pusat & cabang toko yang sedang dibuka; Semua toko hanya untuk pemilik.
class PerTokoDialog extends ConsumerStatefulWidget {
  final DateTimeRange rentang;

  const PerTokoDialog({super.key, required this.rentang});

  @override
  ConsumerState<PerTokoDialog> createState() => _PerTokoDialogState();
}

class _PerTokoDialogState extends ConsumerState<PerTokoDialog> {
  String _lingkup = 'regional';
  Map<String, dynamic>? _data;
  String? _error;

  @override
  void initState() {
    super.initState();
    _muat();
  }

  Future<void> _muat() async {
    setState(() {
      _data = null;
      _error = null;
    });
    try {
      final d = await ref.read(apiServiceProvider).get('/laporan/per-toko', query: {
        'dari': isoTanggal(widget.rentang.start),
        'sampai': isoTanggal(widget.rentang.end),
        'lingkup': _lingkup,
      }) as Map<String, dynamic>;
      if (mounted) setState(() => _data = d);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.rentang;
    final periode = r.start == r.end ? tanggal(r.start) : '${tanggal(r.start)} – ${tanggal(r.end)}';
    final pemilik = ref.watch(authProvider).user?.pemilik ?? false;
    final d = _data;
    final baris = d == null
        ? <Map<String, dynamic>>[]
        : [
            ...daftar(d['toko']),
            {...(d['total'] as Map<String, dynamic>), 'nama': 'Total gabungan', '_total': true},
          ];
    int n(Map<String, dynamic> m, String k) => (m[k] as num?)?.toInt() ?? 0;
    Widget uang(Map<String, dynamic> m, String k, {bool tebal = false, bool tanda = false}) {
      final v = n(m, k);
      return Sel(rupiah(v),
          tebal: tebal || m['_total'] == true,
          warna: tanda && v < 0 ? AppColors.error : (tanda && v > 0 ? AppColors.success : null));
    }

    return _PopupLaporan(
      judul: 'Laporan Per Toko  ·  $periode',
      lebar: 1250,
      aksi: pemilik
          ? SegmentedButton<String>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: 'regional', label: Text('Regional ini')),
                ButtonSegment(value: 'semua', label: Text('Semua toko')),
              ],
              selected: {_lingkup},
              onSelectionChanged: (s) {
                _lingkup = s.first;
                _muat();
              },
            )
          : null,
      child: _error != null
          ? Text(_error!)
          : d == null
              ? const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()))
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Panel(
                      child: AppTable<Map<String, dynamic>>(
                        shrinkWrap: true,
                        kosong: 'Tidak ada toko yang laporannya boleh Anda lihat',
                        warnaBaris: (m) => m['_total'] == true ? AppColors.accentLight : null,
                        kolom: const [
                          Kolom('Toko', flex: 4),
                          Kolom('Pendapatan', flex: 3, align: TextAlign.right),
                          Kolom('Laba kotor', flex: 3, align: TextAlign.right),
                          Kolom('Pengeluaran', flex: 3, align: TextAlign.right),
                          Kolom('Laba bersih', flex: 3, align: TextAlign.right),
                          Kolom('Nota', flex: 1, align: TextAlign.right),
                          Kolom('Item', flex: 1, align: TextAlign.right),
                          Kolom('Bon belum lunas', flex: 3, align: TextAlign.right),
                          Kolom('Saldo kas', flex: 3, align: TextAlign.right),
                          Kolom('Nilai stok', flex: 3, align: TextAlign.right),
                        ],
                        rows: baris,
                        sel: (m, _) => [
                          m['_total'] == true
                              ? Sel('${m['nama']}', tebal: true)
                              : Padding(
                                  padding: EdgeInsets.only(left: m['tipe'] == 'cabang' ? 16 : 0),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Sel('${m['nama']}', tebal: true),
                                      Text(
                                        [
                                          m['tipe'] == 'cabang' ? 'Cabang' : 'Pusat',
                                          if ('${m['kelompok']}'.isNotEmpty) '${m['kelompok']}',
                                        ].join(' · '),
                                        style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted),
                                      ),
                                    ],
                                  ),
                                ),
                          uang(m, 'pendapatan'),
                          uang(m, 'laba_kotor', tanda: true),
                          uang(m, 'pengeluaran'),
                          uang(m, 'laba_bersih', tebal: true, tanda: true),
                          Sel(angka(n(m, 'jumlah_nota')), tebal: m['_total'] == true),
                          Sel(angka(n(m, 'jumlah_item')), tebal: m['_total'] == true),
                          uang(m, 'piutang_bon'),
                          uang(m, 'saldo_kas'),
                          uang(m, 'nilai_stok'),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    const Text(
                      'Angka tiap toko dihitung sama seperti Menu Laporan toko itu. Saldo kas dan nilai stok adalah posisi saat ini, '
                      'bukan per periode. Hanya toko yang Anda punya akses Laporan-nya yang ikut dihitung.',
                      style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                    ),
                  ],
                ),
    );
  }
}
