import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../antar_toko/antar_toko_screen.dart';
import '../customer/daftar_customer_dialog.dart';
import '../order/nota_sales_screen.dart' show bukaDetailNotaSales;
import '../providers/auth_provider.dart';
import '../theme/app_theme.dart';
import '../util/format.dart';
import '../widgets/app_table.dart';
import '../widgets/dialogs.dart';
import 'dialog_laporan.dart';
import 'grafik.dart';
import 'ui.dart';

/// Menu Laporan: pembukuan lengkap termasuk keuntungan untuk rentang tanggal (PDF "LAPORAN terbaru").
class LaporanScreen extends ConsumerStatefulWidget {
  const LaporanScreen({super.key});

  @override
  ConsumerState<LaporanScreen> createState() => _LaporanScreenState();
}

class _LaporanScreenState extends ConsumerState<LaporanScreen> {
  late DateTimeRange _rentang = _hariIni();
  bool _loading = false;
  String? _error;
  Map<String, dynamic>? _data;
  SeriGrafik _seri = SeriGrafik.semua;
  int _perHalaman = 25;
  int _halaman = 0;

  static DateTime _hari(DateTime d) => DateTime(d.year, d.month, d.day);
  static DateTimeRange _hariIni() => DateTimeRange(start: _hari(DateTime.now()), end: _hari(DateTime.now()));
  static DateTimeRange _bulanIni() {
    final now = DateTime.now();
    return DateTimeRange(start: DateTime(now.year, now.month), end: _hari(now));
  }

  static DateTimeRange _bulanLalu() {
    final now = DateTime.now();
    return DateTimeRange(start: DateTime(now.year, now.month - 1), end: DateTime(now.year, now.month, 0));
  }

  String get _labelPeriode => _rentang.start == _rentang.end
      ? tanggal(_rentang.start)
      : '${tanggal(_rentang.start)} – ${tanggal(_rentang.end)}';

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
      final d = await ref.read(apiServiceProvider).get('/laporan', query: {
        'dari': isoTanggal(_rentang.start),
        'sampai': isoTanggal(_rentang.end),
      }) as Map<String, dynamic>;
      if (mounted) {
        setState(() {
          _data = d;
          _halaman = 0;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _setRentang(DateTimeRange r) {
    setState(() => _rentang = r);
    _muat();
  }

  Future<void> _pilihTanggal() async {
    final r = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 1)),
      initialDateRange: _rentang,
      helpText: 'Pilih tanggal laporan',
    );
    if (r != null) _setRentang(r);
  }

  Future<void> _terima(Map<String, dynamic> p) async {
    final rek = p['metode'] == 'transfer' ? 'transfer ke ${p['rekening'] ?? '-'}' : 'cash';
    final dariToko = p['tujuan'] == 'toko';
    final ok = await konfirmasi(
      context,
      judul: 'Saldo ${rupiah(nInt(p['jumlah']))} sudah diterima?',
      pesan: dariToko
          ? 'Kiriman dari toko ${p['asal_toko']} oleh ${p['kasir']} pada ${waktu(p['waktu'])}, $rek. '
              'Setelah dikonfirmasi, jumlah ini masuk kas toko ini.'
          : 'Dikirim ${p['kasir']} pada ${waktu(p['waktu'])}, $rek atas nama ${p['atas_nama']}.',
      ya: 'Ya, Sudah Diterima',
    );
    if (!ok) return;
    try {
      await ref.read(apiServiceProvider).post('/penarikan-saldo/${p['id']}/terima');
      if (!mounted) return;
      tampilkanInfo(context, 'Penarikan saldo dikonfirmasi');
      _muat();
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(padding: const EdgeInsets.fromLTRB(20, 20, 20, 0), child: _barFilter()),
        if (_loading) const LinearProgressIndicator(minHeight: 2) else const SizedBox(height: 2),
        Expanded(
          child: _error != null && d == null
              ? Center(child: TextButton(onPressed: _muat, child: Text('$_error  ·  Coba lagi')))
              : d == null
                  ? const Center(child: CircularProgressIndicator())
                  : SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(20, 14, 20, 28),
                      child: _isi(d),
                    ),
        ),
      ],
    );
  }

  Widget _barFilter() {
    Widget preset(String teks, DateTimeRange r) {
      final aktif = r.start == _rentang.start && r.end == _rentang.end;
      return TextButton(
        onPressed: aktif ? null : () => _setRentang(r),
        style: TextButton.styleFrom(
          disabledForegroundColor: AppColors.accent,
          textStyle: TextStyle(fontSize: 13, fontWeight: aktif ? FontWeight.w600 : FontWeight.w400),
        ),
        child: Text(teks),
      );
    }

    return Row(
      children: [
        const Text('Pilih Tanggal', style: TextStyle(fontSize: 13, color: AppColors.textSecondary)),
        const SizedBox(width: 8),
        SizedBox(
          height: 40,
          child: OutlinedButton.icon(
            onPressed: _pilihTanggal,
            icon: const Icon(Icons.calendar_today_outlined, size: 16),
            label: Text(_labelPeriode),
          ),
        ),
        const SizedBox(width: 8),
        preset('Hari ini', _hariIni()),
        preset('Bulan ini', _bulanIni()),
        preset('Bulan lalu', _bulanLalu()),
        const Spacer(),
        OutlinedButton.icon(
          onPressed: () => dialogDaftarCustomer(context, ref.read(apiServiceProvider)),
          icon: const Icon(Icons.contacts_outlined, size: 17),
          label: const Text('Daftar Customer'),
        ),
        const SizedBox(width: 8),
        OutlinedButton.icon(
          onPressed: () => showDialog(context: context, builder: (_) => PerTokoDialog(rentang: _rentang)),
          icon: const Icon(Icons.store_mall_directory_outlined, size: 17),
          label: const Text('Per Toko'),
        ),
        const SizedBox(width: 8),
        OutlinedButton.icon(
          onPressed: () => showDialog(context: context, builder: (_) => KinerjaDialog(rentang: _rentang)),
          icon: const Icon(Icons.groups_outlined, size: 17),
          label: const Text('Kinerja Karyawan'),
        ),
        const SizedBox(width: 8),
        FilledButton.icon(
          onPressed: () async {
            await showDialog(context: context, builder: (_) => const KeseluruhanDialog());
            _muat();
          },
          icon: const Icon(Icons.account_balance_outlined, size: 17),
          label: const Text('Laporan Keuangan Keseluruhan'),
        ),
      ],
    );
  }

  Widget _isi(Map<String, dynamic> d) {
    final r = d['rincian'] as Map<String, dynamic>;
    final menunggu = daftar(d['penarikan_menunggu']);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final p in menunggu) ...[
          Notifikasi(
            teks: p['tujuan'] == 'toko'
                ? 'Konfirmasi kiriman saldo ${rupiah(nInt(p['jumlah']))} dari toko ${p['asal_toko']} '
                    '(${p['metode'] == 'transfer' ? 'transfer' : 'cash'}, dikirim ${p['kasir']} ${waktu(p['waktu'])})'
                : 'Konfirmasi penerimaan penarikan saldo ${rupiah(nInt(p['jumlah']))} '
                    '(${p['metode'] == 'transfer' ? 'transfer' : 'cash'}, atas nama ${p['atas_nama']}, dikirim ${p['kasir']} '
                    '${waktu(p['waktu'])})',
            labelAksi: 'Konfirmasi Diterima',
            onAksi: () => _terima(p),
          ),
          const SizedBox(height: 10),
        ],
        // Dua kelompok berwarna beda supaya mudah dibedakan: Pembukuan (sampai Produk Terjual) dan Kas (sampai
        // Penjualan ke Toko Cabang).
        _Kelompok(
          judul: 'Laporan Pembukuan',
          ikon: Icons.menu_book_outlined,
          warna: const Color(0xFF2563EB),
          latar: const Color(0xFFEFF5FF),
          children: [
            _ringkasan(r, daftar(d['retur'])),
            const SizedBox(height: 16),
            _grafik(d),
            const SizedBox(height: 22),
            _pengeluaran(d, r),
            const SizedBox(height: 22),
            _retur(d),
            const SizedBox(height: 22),
            _produkTerjual(d),
          ],
        ),
        const SizedBox(height: 24),
        _Kelompok(
          judul: 'Laporan KAS',
          ikon: Icons.account_balance_wallet_outlined,
          warna: const Color(0xFF059669),
          latar: const Color(0xFFECFDF5),
          children: [
            _laporanKas(d),
            _jualCabang(d),
          ],
        ),
      ],
    );
  }

  Widget _ringkasan(Map<String, dynamic> r, List<Map<String, dynamic>> listRetur) {
    final pendapatan = Kanal.dari(r['pendapatan']).total;
    final pengeluaran = Kanal.dari(r['pengeluaran']).total;
    final kas = Kanal.dari(r['pemasukan_kas']).total;
    final retur = Kanal.dari(r['retur']).total;
    final labaKotor = nInt(r['laba_kotor']);
    final labaBersih = nInt(r['laba_bersih']);
    Color? merah(int v) => v < 0 ? AppColors.error : null;
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            flex: 6,
            child: KartuAngka(
              judul: 'Laporan Pembukuan',
              isi: [
                BarisAngka('Omset', rupiahTanda(pendapatan)),
                BarisAngka('Laba Kotor', rupiahTanda(labaKotor), warna: merah(labaKotor)),
                BarisAngka('Pengeluaran', rupiahTanda(pengeluaran)),
                BarisAngka('Laba Bersih', rupiahTanda(labaBersih), tebal: true, warna: merah(labaBersih)),
                BarisAngka('Pemasukan Kas', rupiahTanda(kas), warna: merah(kas)),
              ],
              bawah: Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  onPressed: () => showDialog(
                    context: context,
                    builder: (_) => RincianDialog(rincian: r, periode: _labelPeriode),
                  ),
                  icon: const Icon(Icons.table_chart_outlined, size: 16),
                  label: const Text('Tampilkan Secara Detail'),
                ),
              ),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            flex: 4,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: KartuAngka(judul: 'Penjualan', isi: [
                    BarisAngka('Total pembeli / nota', angka(nInt(r['jumlah_nota']))),
                    BarisAngka('Total jenis barang', angka(nInt(r['jenis_barang']))),
                    BarisAngka('Total item barang', angka(nInt(r['jumlah_item']))),
                  ]),
                ),
                const SizedBox(height: 12),
                KartuAngka(judul: 'Retur Barang', isi: [
                  BarisAngka('Nilai retur', rupiah(retur)),
                  BarisAngka('Jumlah barang', angka(listRetur.fold<int>(0, (a, x) => a + nInt(x['jumlah'])))),
                ]),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _grafik(Map<String, dynamic> d) {
    final data = [for (final t in daftar(d['grafik'])) TitikGrafik.dari(t)];
    return Panel(
      padding: const EdgeInsets.fromLTRB(16, 14, 20, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(_seri == SeriGrafik.semua ? 'Pendapatan & Laba Kotor' : _seri.label,
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
              const Spacer(),
              SegmentedButton<SeriGrafik>(
                showSelectedIcon: false,
                style: const ButtonStyle(visualDensity: VisualDensity.compact),
                segments: [for (final s in SeriGrafik.values) ButtonSegment(value: s, label: Text(s.label))],
                selected: {_seri},
                onSelectionChanged: (s) => setState(() => _seri = s.first),
              ),
            ],
          ),
          const SizedBox(height: 14),
          SizedBox(
            height: 260,
            child: data.length < 2
                ? const Center(
                    child: Text('Pilih rentang lebih dari satu hari untuk melihat grafik',
                        style: TextStyle(color: AppColors.textMuted)))
                : GrafikLaporan(data: data, seri: _seri),
          ),
        ],
      ),
    );
  }

  Widget _pengeluaran(Map<String, dynamic> d, Map<String, dynamic> r) {
    final harian = daftar(d['pengeluaran_harian']);
    final karyawan = daftar(d['pengeluaran_karyawan']);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const JudulSeksi('Daftar Pengeluaran'),
        const Text('Pengeluaran Harian', style: TextStyle(fontSize: 13, color: AppColors.textSecondary)),
        const SizedBox(height: 6),
        TabelTotal<Map<String, dynamic>>(
          kolom: const [
            Kolom('Pengeluaran', flex: 4),
            Kolom('Jumlah', flex: 2, align: TextAlign.right),
            Kolom('Metode pembayaran', flex: 2),
            Kolom('Kasir', flex: 2),
            Kolom('Waktu', flex: 2),
          ],
          rows: harian,
          kosong: 'Tidak ada pengeluaran harian',
          total: rupiah(Kanal.dari(r['pengeluaran_harian']).total),
          sel: (p, _) => [
            Sel('${p['keterangan']}'),
            selAngka(rupiah(nInt(p['jumlah']))),
            Sel(labelMetode(p['metode'])),
            Sel('${p['kasir']}'),
            Sel(waktu(p['waktu'])),
          ],
        ),
        const SizedBox(height: 14),
        const Text('Pengeluaran Karyawan', style: TextStyle(fontSize: 13, color: AppColors.textSecondary)),
        const SizedBox(height: 6),
        TabelTotal<Map<String, dynamic>>(
          kolom: const [
            Kolom('Nama', flex: 3),
            Kolom('Jenis', flex: 3),
            Kolom('Jumlah', flex: 2, align: TextAlign.right),
            Kolom('Pembayaran', flex: 2),
            Kolom('Kasir', flex: 2),
            Kolom('Waktu', flex: 2),
          ],
          rows: karyawan,
          kosong: 'Tidak ada pengeluaran karyawan',
          total: rupiah(Kanal.dari(r['pengeluaran_karyawan']).total),
          sel: (p, _) => [
            Sel('${p['nama']}'),
            Sel(labelJenis(p['jenis'])),
            selAngka(rupiah(nInt(p['jumlah']))),
            Sel(labelMetode(p['metode'])),
            Sel('${p['kasir']}'),
            Sel(waktu(p['waktu'])),
          ],
        ),
      ],
    );
  }

  Widget _retur(Map<String, dynamic> d) {
    final retur = daftar(d['retur']);
    final total = retur.fold<int>(0, (a, x) => a + nInt(x['total']));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const JudulSeksi('Retur Barang'),
        TabelTotal<Map<String, dynamic>>(
          kolom: const [
            Kolom('Nama', flex: 3),
            Kolom('Mobil', flex: 3),
            Kolom('Merk', flex: 2),
            Kolom('Jumlah', flex: 2, align: TextAlign.right),
            Kolom('Total harga', flex: 2, align: TextAlign.right),
            Kolom('Waktu pembelian', flex: 3),
            Kolom('Staff penjualan', flex: 2),
            Kolom('Waktu retur', flex: 3),
            Kolom('Staff penerima', flex: 2),
          ],
          rows: retur,
          kosong: 'Tidak ada retur barang',
          total: rupiah(total),
          sel: (x, _) => [
            Sel('${x['nama']}'),
            Sel('${x['mobil']}'),
            Sel('${x['merk']}'),
            selAngka(angka(nInt(x['jumlah']))),
            selAngka(rupiah(nInt(x['total']))),
            Sel(waktu(x['waktu_pembelian'])),
            Sel('${x['staff_penjualan']}'),
            Sel(waktu(x['waktu_retur'])),
            Sel('${x['staff_penerima']}'),
          ],
        ),
      ],
    );
  }

  Widget _produkTerjual(Map<String, dynamic> d) {
    final semua = daftar(d['produk_terjual']);
    int jumlah(String k) => semua.fold<int>(0, (a, x) => a + nInt(x[k]));
    final total = jumlah('total');
    final untung = jumlah('keuntungan');
    final tampil = Paginasi.potong(semua, _perHalaman, _halaman);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        JudulSeksi(
          'Produk Terjual',
          aksi:
              Text('${angka(semua.length)} jenis', style: const TextStyle(fontSize: 12.5, color: AppColors.textMuted)),
        ),
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AppTable<Map<String, dynamic>>(
                shrinkWrap: true,
                kosong: 'Belum ada barang terjual',
                kolom: const [
                  Kolom('Nama', flex: 3),
                  Kolom('Mobil', flex: 3),
                  Kolom('Merk', flex: 2),
                  Kolom('Jumlah penjualan', flex: 2, align: TextAlign.right),
                  Kolom('Total nilai penjualan rill', flex: 3, align: TextAlign.right),
                  Kolom('Nilai jika harga pasaran', flex: 3, align: TextAlign.right),
                  Kolom('Total keuntungan', flex: 3, align: TextAlign.right),
                ],
                rows: tampil,
                sel: (x, _) {
                  final u = nInt(x['keuntungan']);
                  return [
                    Sel('${x['nama']}'),
                    Sel('${x['mobil']}'),
                    Sel('${x['merk']}'),
                    selAngka(angka(nInt(x['jumlah']))),
                    selAngka(rupiah(nInt(x['total']))),
                    selAngka(rupiah(nInt(x['nilai_pasaran']))),
                    selAngka('${rupiahTanda(u)}  (${persenTeks(x['persen'])})', warna: u < 0 ? AppColors.error : null),
                  ];
                },
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                child: Row(
                  children: [
                    const Text('Total', style: TextStyle(fontSize: 13, color: AppColors.textSecondary)),
                    const SizedBox(width: 12),
                    Text(
                        '${angka(jumlah('jumlah'))} item  ·  ${rupiah(total)}  ·  untung ${rupiahTanda(untung)} '
                        '(${persenTeks(total == 0 ? 0 : untung * 100 / total)})',
                        style: angkaStyle.copyWith(fontSize: 13.5, fontWeight: FontWeight.w600)),
                    const Spacer(),
                    if (semua.length > 10)
                      Paginasi(
                        total: semua.length,
                        perHalaman: _perHalaman,
                        halaman: _halaman,
                        onPerHalaman: (v) => setState(() {
                          _perHalaman = v;
                          _halaman = 0;
                        }),
                        onHalaman: (h) => setState(() => _halaman = h),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// Laporan Antar Toko (berlaku untuk semua toko): Pengiriman Barang (dari toko ini) dan Penerimaan Barang (dari toko
  /// lain). Hanya laporan, tidak masuk omset & kas. Klik baris untuk detail barang.
  Widget _jualCabang(Map<String, dynamic> d) {
    const sub = TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: AppColors.textSecondary);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const JudulSeksi('Laporan Antar Toko'),
        const Text('Pengiriman Barang', style: sub),
        const SizedBox(height: 6),
        _tabelAntarToko(daftar(d['penjualan_cabang']), masuk: false),
        const SizedBox(height: 18),
        const Text('Penerimaan Barang', style: sub),
        const SizedBox(height: 6),
        _tabelAntarToko(daftar(d['penerimaan_toko']), masuk: true),
      ],
    );
  }

  Widget _tabelAntarToko(List<Map<String, dynamic>> list, {required bool masuk}) {
    int jml(String k) => list.fold<int>(0, (a, x) => a + nInt(x[k]));
    String persen(num p) => '${p.toStringAsFixed(p == p.roundToDouble() ? 0 : 1)}%';
    String isi(Object? v) => '${v ?? ''}'.isEmpty ? '-' : '$v';
    return TabelTotal<Map<String, dynamic>>(
      kolom: [
        Kolom(masuk ? 'Dari toko' : 'Ke toko', flex: 3),
        const Kolom('Jumlah koli', flex: 2, align: TextAlign.center),
        const Kolom('Jumlah barang', flex: 2, align: TextAlign.center),
        if (!masuk) ...const [
          Kolom('Modal', flex: 2, align: TextAlign.right),
          Kolom('Laba', flex: 2, align: TextAlign.right),
        ],
        const Kolom('Total', flex: 2, align: TextAlign.right),
        const Kolom('Staf pengirim', flex: 2),
        const Kolom('Kurir', flex: 2),
        const Kolom('Staf penerima', flex: 2),
        const Kolom('Tanggal / waktu', flex: 2),
      ],
      rows: list,
      kosong: masuk ? 'Tidak ada penerimaan barang pada tanggal ini' : 'Tidak ada pengiriman barang pada tanggal ini',
      total: masuk
          ? '${angka(jml('jumlah_barang'))} barang  ·  ${rupiah(jml('total'))}'
          : '${angka(jml('jumlah_barang'))} barang  ·  modal ${rupiah(jml('modal'))}  ·  laba ${rupiah(jml('laba'))}  ·  '
              '${rupiah(jml('total'))}',
      onTapRow: (x) async {
        if (await bukaDetailKirim(context, '${x['id']}')) _muat();
      },
      sel: (x, _) => [
        Sel('${x['ke']}${x['status'] == 'dikirim' ? ' (belum diterima)' : ''}'),
        Sel(x['koli'] == null ? '-' : '${x['koli']} koli'),
        Sel('${angka(nInt(x['jumlah_barang']))} pcs'),
        if (!masuk) ...[
          selAngka(rupiah(nInt(x['modal']))),
          selAngka('${rupiah(nInt(x['laba']))} (${persen(x['persen'] as num? ?? 0)})'),
        ],
        selAngka(rupiah(nInt(x['total']))),
        Sel(isi(x['staf_gudang'])),
        Sel(isi(x['kurir'])),
        Sel(isi(x['staf_cabang'])),
        Sel(waktu(x['waktu'])),
      ],
    );
  }

  /// Laporan KAS (PDF LAPORAN): saldo awal → pemasukan → pengeluaran → saldo akhir per Cash / Rekening untuk
  /// rentang terpilih, rincian per kategori, pembayaran nota sales (klik = detail barang), dan penarikan saldo.
  Widget _laporanKas(Map<String, dynamic> d) {
    final kas = d['kas'] as Map<String, dynamic>? ?? const {};
    const sub = TextStyle(fontSize: 13, color: AppColors.textSecondary);
    Widget kotak(String judul, Object? v, {bool keluar = false}) {
      final k = Kanal.dari(v);
      String f(int n) => keluar ? rupiah(n) : rupiahTanda(n);
      Color? merah(int n) => !keluar && n < 0 ? AppColors.error : null;
      return Expanded(
        child: KartuAngka(judul: judul, isi: [
          BarisAngka('Cash', f(k.cash), warna: merah(k.cash)),
          BarisAngka('Rekening', f(k.transfer), warna: merah(k.transfer)),
          const Divider(height: 12),
          BarisAngka('Total', f(k.total), tebal: true, warna: merah(k.total)),
        ]),
      );
    }

    Widget rekap(List<Map<String, dynamic>> rows, String kosong, Object? total) => TabelTotal<Map<String, dynamic>>(
          kolom: const [
            Kolom('Kategori', flex: 4),
            Kolom('Cash', flex: 3, align: TextAlign.right),
            Kolom('Rekening', flex: 3, align: TextAlign.right),
            Kolom('Total', flex: 3, align: TextAlign.right),
            Kolom('Tanggal & waktu', flex: 3),
          ],
          rows: rows,
          kosong: kosong,
          total: rupiah(Kanal.dari(total).total),
          sel: (x, _) => [
            Sel('${x['kategori']}'),
            selAngka(rupiah(nInt(x['cash']))),
            selAngka(rupiah(nInt(x['transfer']))),
            selAngka(rupiah(nInt(x['total']))),
            Sel(x['waktu'] == null ? '' : waktu(x['waktu'])),
          ],
        );

    final penarikan = daftar(kas['penarikan']);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              kotak('Saldo Awal', kas['saldo_awal']),
              const SizedBox(width: 12),
              kotak('Pemasukan', kas['pemasukan'], keluar: true),
              const SizedBox(width: 12),
              kotak('Pengeluaran', kas['pengeluaran'], keluar: true),
              const SizedBox(width: 12),
              kotak('Saldo Akhir', kas['saldo_akhir']),
            ],
          ),
        ),
        const SizedBox(height: 6),
        const Text('Saldo awal = saldo sebelum tanggal awal; saldo akhir = saldo di akhir tanggal terpilih.',
            style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
        const SizedBox(height: 14),
        const Text('Pemasukan Kas', style: sub),
        const SizedBox(height: 6),
        rekap(daftar(kas['masuk']), 'Tidak ada pemasukan kas', kas['pemasukan']),
        const SizedBox(height: 14),
        const Text('Pengeluaran Kas', style: sub),
        const SizedBox(height: 6),
        rekap(daftar(kas['keluar']), 'Tidak ada pengeluaran kas', kas['pengeluaran']),
        const SizedBox(height: 14),
        _bayarSales(d),
        const SizedBox(height: 14),
        const Text('Penarikan Saldo', style: sub),
        const SizedBox(height: 6),
        TabelTotal<Map<String, dynamic>>(
          kolom: const [
            Kolom('Kategori', flex: 3),
            Kolom('Jumlah', flex: 2, align: TextAlign.right),
            Kolom('Tanggal & waktu', flex: 2),
            Kolom('Ke atas nama', flex: 3),
            Kolom('Pembayaran', flex: 3),
            Kolom('Kasir', flex: 2),
            Kolom('Status', flex: 2),
          ],
          rows: penarikan,
          kosong: 'Tidak ada penarikan saldo',
          total: rupiah(penarikan.fold<int>(0, (a, x) => a + nInt(x['jumlah']))),
          sel: (p, _) => [
            Sel(kategoriPenarikan(p)),
            selAngka(rupiah(nInt(p['jumlah']))),
            Sel(waktu(p['waktu'])),
            Sel('${p['atas_nama']}'),
            Sel(p['metode'] == 'transfer' ? 'Transfer (${p['rekening'] ?? '-'})' : 'Cash'),
            Sel('${p['kasir']}'),
            p['status'] == 'diterima'
                ? Sel('Diterima${p['penerima'] == null ? '' : ' (${p['penerima']})'}')
                : const Sel('Menunggu konfirmasi', warna: Color(0xFFB45309)),
          ],
        ),
        const SizedBox(height: 22),
      ],
    );
  }

  Widget _bayarSales(Map<String, dynamic> d) {
    final list = daftar(d['bayar_sales']);
    final total = list.fold<int>(0, (a, x) => a + nInt(x['jumlah']));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('Pembayaran Nota Sales  (klik baris untuk melihat daftar barang di nota)',
            style: TextStyle(fontSize: 13, color: AppColors.textSecondary)),
        const SizedBox(height: 6),
        TabelTotal<Map<String, dynamic>>(
          onTapRow: (x) {
            if (x['nota_id'] != null) {
              bukaDetailNotaSales(context, ref.read(apiServiceProvider), '${x['nota_id']}', bolehCetak: false);
            }
          },
          kolom: const [
            Kolom('Sales', flex: 3),
            Kolom('Jumlah bayar', flex: 2, align: TextAlign.right),
            Kolom('Tanggal nota masuk', flex: 2),
            Kolom('Nomor nota', flex: 2),
            Kolom('Metode pembayaran', flex: 2),
            Kolom('Kasir', flex: 2),
            Kolom('Waktu bayar', flex: 2),
          ],
          rows: list,
          kosong: 'Tidak ada pembayaran nota sales',
          total: rupiah(total),
          sel: (x, _) => [
            Sel('${x['sales']}'),
            selAngka(rupiah(nInt(x['jumlah']))),
            Sel(tanggal(x['tanggal_masuk'])),
            Sel('${x['no_nota']}'),
            Sel(labelMetode(x['metode'])),
            Sel('${x['kasir']}'),
            Sel(waktu(x['waktu'])),
          ],
        ),
      ],
    );
  }
}

/// Kotak kelompok laporan: garis kiri + judul berwarna dan latar lembut (isi tabel tetap putih).
class _Kelompok extends StatelessWidget {
  final String judul;
  final IconData ikon;
  final Color warna;
  final Color latar;
  final List<Widget> children;

  const _Kelompok({
    required this.judul,
    required this.ikon,
    required this.warna,
    required this.latar,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: latar,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: warna.withValues(alpha: 0.35)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            color: warna,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Row(
              children: [
                Icon(ikon, size: 18, color: Colors.white),
                const SizedBox(width: 8),
                Text(judul, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: Colors.white)),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
          ),
        ],
      ),
    );
  }
}
