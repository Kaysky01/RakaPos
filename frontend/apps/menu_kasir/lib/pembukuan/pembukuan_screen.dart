import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../customer/daftar_customer_dialog.dart';
import '../laporan/ui.dart';
import '../providers/auth_provider.dart';
import '../theme/app_theme.dart';
import '../util/format.dart';
import '../widgets/app_table.dart';
import '../widgets/dialogs.dart';
import 'dialog_pembukuan.dart';
import 'dialog_retur_customer.dart';

/// Menu Pembukuan: omset harian tanpa keuntungan — pemasukan kas, bon, saldo kas, pengeluaran, bayar sales.
class PembukuanScreen extends ConsumerStatefulWidget {
  const PembukuanScreen({super.key});

  @override
  ConsumerState<PembukuanScreen> createState() => _PembukuanScreenState();
}

class _PembukuanScreenState extends ConsumerState<PembukuanScreen> {
  DateTime _tanggal = _hari(DateTime.now());
  bool _loading = false;
  String? _error;
  Map<String, dynamic>? _data;

  static DateTime _hari(DateTime d) => DateTime(d.year, d.month, d.day);

  bool get _hariIni => _tanggal == _hari(DateTime.now());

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
      final d = await ref.read(apiServiceProvider).get('/pembukuan', query: {'tanggal': isoTanggal(_tanggal)}) as Map<String, dynamic>;
      if (mounted) setState(() => _data = d);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _pilihTanggal() async {
    final d = await showDatePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
      initialDate: _tanggal,
      helpText: 'Pilih tanggal pembukuan',
    );
    if (d == null) return;
    setState(() => _tanggal = _hari(d));
    _muat();
  }

  Future<void> _buka(Widget dialog, String pesan) async {
    final ok = await showDialog<bool>(context: context, builder: (_) => dialog);
    if (ok != true || !mounted) return;
    tampilkanInfo(context, pesan);
    _muat();
  }

  Future<void> _retur() async {
    if (!await dialogReturCustomer(context, ref.read(apiServiceProvider)) || !mounted) return;
    tampilkanInfo(context, 'Retur disimpan, stok barang kembali');
    if (!_hariIni) setState(() => _tanggal = _hari(DateTime.now()));
    _muat();
  }

  Future<void> _tambahKaryawan(Offset posisi) async {
    final jenis = await menuAksi<String>(context, posisi, const [
      ('harian', 'Uang Harian'),
      ('bon', 'Bon'),
      ('gaji', 'Gaji Bulanan'),
    ]);
    switch (jenis) {
      case 'harian':
        await _buka(const UangHarianDialog(), 'Daftar hadir & uang harian disimpan');
      case 'bon':
      case 'gaji':
        await _buka(BonGajiDialog(jenis: jenis!), jenis == 'bon' ? 'Bon karyawan dicatat' : 'Pengambilan gaji dicatat');
    }
  }

  Future<void> _hapus(String path, String judul, String pesan) async {
    final ok = await konfirmasiHapus(context, judul: judul, pesan: pesan);
    if (!ok) return;
    try {
      await ref.read(apiServiceProvider).delete(path);
      if (!mounted) return;
      tampilkanInfo(context, 'Dihapus');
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
        Padding(padding: const EdgeInsets.fromLTRB(20, 20, 20, 0), child: _barAtas(d)),
        if (_loading) const LinearProgressIndicator(minHeight: 2) else const SizedBox(height: 2),
        Expanded(
          child: _error != null && d == null
              ? Center(child: TextButton(onPressed: _muat, child: Text('$_error  ·  Coba lagi')))
              : d == null
                  ? const Center(child: CircularProgressIndicator())
                  : SingleChildScrollView(padding: const EdgeInsets.fromLTRB(20, 14, 20, 28), child: _isi(d)),
        ),
      ],
    );
  }

  Widget _barAtas(Map<String, dynamic>? d) {
    final menunggu = daftar(d?['penarikan_menunggu']);
    final totalMenunggu = menunggu.fold<int>(0, (a, p) => a + nInt(p['jumlah']));
    return Row(
      children: [
        Text(_hariIni ? 'Pembukuan hari ini' : 'Pembukuan',
            style: const TextStyle(fontSize: 13, color: AppColors.textSecondary)),
        const SizedBox(width: 8),
        SizedBox(
          height: 40,
          child: OutlinedButton.icon(
            onPressed: _pilihTanggal,
            icon: const Icon(Icons.calendar_today_outlined, size: 16),
            label: Text(tanggalPanjang(_tanggal)),
          ),
        ),
        if (!_hariIni) ...[
          const SizedBox(width: 6),
          TextButton(
            onPressed: () {
              setState(() => _tanggal = _hari(DateTime.now()));
              _muat();
            },
            child: const Text('Kembali ke hari ini'),
          ),
        ],
        const SizedBox(width: 8),
        SizedBox(
          height: 40,
          child: OutlinedButton.icon(
            onPressed: _retur,
            icon: const Icon(Icons.assignment_return_outlined, size: 17),
            label: const Text('Retur Barang Customer'),
          ),
        ),
        const SizedBox(width: 8),
        SizedBox(
          height: 40,
          child: OutlinedButton.icon(
            onPressed: () => dialogDaftarCustomer(context, ref.read(apiServiceProvider)),
            icon: const Icon(Icons.contacts_outlined, size: 17),
            label: const Text('Daftar Customer'),
          ),
        ),
        const SizedBox(width: 16),
        if (menunggu.isNotEmpty)
          Expanded(
            child: Notifikasi(
              teks: 'Terdapat pengiriman saldo ${rupiah(totalMenunggu)} yang menunggu konfirmasi toko/pemilik',
            ),
          )
        else
          const Spacer(),
      ],
    );
  }

  Widget _isi(Map<String, dynamic> d) {
    final kas = Kanal.dari(d['pemasukan_kas']);
    final saldo = Kanal.dari(d['saldo_kas']);
    final bon = d['bon'] as Map<String, dynamic>;
    final harian = daftar(d['pengeluaran_harian']);
    final karyawan = daftar(d['pengeluaran_karyawan']);
    final bayarSales = daftar(d['bayar_sales']);
    final retur = daftar(d['retur']);
    final bayarBon = daftar(d['bayar_bon']);
    Color? merah(int v) => v < 0 ? AppColors.error : null;
    int jumlah(List<Map<String, dynamic>> l, String k) => l.fold<int>(0, (a, x) => a + nInt(x[k]));
    final tidakBisaTambah = _hariIni ? null : 'Pengeluaran hanya bisa ditambah di pembukuan hari ini';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: KartuAngka(judul: 'Total Saldo (pemasukan kas)', isi: [
                  BarisAngka('Cash', rupiahTanda(kas.cash), warna: merah(kas.cash)),
                  BarisAngka('Rekening', rupiahTanda(kas.transfer), warna: merah(kas.transfer)),
                ]),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: KartuAngka(judul: 'Bon Customer', isi: [
                  BarisAngka('Jumlah bon', rupiah(nInt(bon['jumlah']))),
                  BarisAngka('Jumlah nota', angka(nInt(bon['nota']))),
                ]),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: KartuAngka(
                  judul: 'Saldo Kas (saat ini)',
                  isi: [
                    BarisAngka('Cash', rupiahTanda(saldo.cash), warna: merah(saldo.cash)),
                    BarisAngka('Rekening', rupiahTanda(saldo.transfer), warna: merah(saldo.transfer)),
                    const GarisTotal(),
                    BarisAngka('Total', rupiahTanda(saldo.total), tebal: true, warna: merah(saldo.total)),
                  ],
                  bawah: FilledButton.icon(
                    onPressed: () => _buka(KirimSaldoDialog(saldo: saldo), 'Saldo dikirim, menunggu konfirmasi pemilik'),
                    icon: const Icon(Icons.outbox_outlined, size: 17),
                    label: const Text('Kirim Saldo ke Toko Pusat / Pemilik'),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 22),
        const JudulSeksi('Daftar Pengeluaran'),
        _subJudul(
          'Pengeluaran Harian',
          Tooltip(
            message: tidakBisaTambah ?? '',
            child: OutlinedButton.icon(
              onPressed: _hariIni ? () => _buka(const TambahPengeluaranDialog(), 'Pengeluaran ditambahkan') : null,
              icon: const Icon(Icons.add, size: 16),
              label: const Text('Tambah Pengeluaran Harian'),
            ),
          ),
        ),
        TabelTotal<Map<String, dynamic>>(
          kolom: const [
            Kolom('Pengeluaran', flex: 4),
            Kolom('Jumlah', flex: 2, align: TextAlign.right),
            Kolom('Metode pembayaran', flex: 2),
            Kolom('Kasir', flex: 2),
            Kolom('Jam', flex: 1),
            Kolom('', flex: 1, align: TextAlign.center),
          ],
          rows: harian,
          kosong: 'Belum ada pengeluaran harian',
          total: rupiah(jumlah(harian, 'jumlah')),
          sel: (p, _) => [
            Sel('${p['keterangan']}'),
            selAngka(rupiah(nInt(p['jumlah']))),
            Sel(labelMetode(p['metode'])),
            Sel('${p['kasir']}'),
            Sel(waktu(p['waktu']).split(', ').last),
            TombolHapus(
              onTap: () => _hapus('/pengeluaran/${p['id']}', 'Hapus pengeluaran ini?', '${p['keterangan']} ${rupiah(nInt(p['jumlah']))}'),
            ),
          ],
        ),
        const SizedBox(height: 16),
        _subJudul(
          'Pengeluaran Karyawan',
          Tooltip(
            message: tidakBisaTambah ?? '',
            child: Builder(
              builder: (ctx) => OutlinedButton.icon(
                onPressed: _hariIni
                    ? () {
                        final box = ctx.findRenderObject() as RenderBox;
                        _tambahKaryawan(box.localToGlobal(Offset(0, box.size.height)));
                      }
                    : null,
                icon: const Icon(Icons.add, size: 16),
                label: const Text('Tambah Pengeluaran Karyawan'),
              ),
            ),
          ),
        ),
        TabelTotal<Map<String, dynamic>>(
          kolom: const [
            Kolom('Nama', flex: 3),
            Kolom('Jenis', flex: 3),
            Kolom('Jumlah', flex: 2, align: TextAlign.right),
            Kolom('Pembayaran', flex: 2),
            Kolom('Kasir', flex: 2),
            Kolom('Jam', flex: 1),
            Kolom('', flex: 1, align: TextAlign.center),
          ],
          rows: karyawan,
          kosong: 'Belum ada pengeluaran karyawan',
          total: rupiah(jumlah(karyawan, 'jumlah')),
          sel: (p, _) => [
            Sel('${p['nama']}'),
            Sel(labelJenis(p['jenis'])),
            selAngka(rupiah(nInt(p['jumlah']))),
            Sel(labelMetode(p['metode'])),
            Sel('${p['kasir']}'),
            Sel(waktu(p['waktu']).split(', ').last),
            TombolHapus(
              onTap: () => _hapus(
                '/pengeluaran-karyawan/${p['id']}',
                'Hapus pengeluaran karyawan ini?',
                '${labelJenis(p['jenis'])} ${p['nama']} ${rupiah(nInt(p['jumlah']))}'
                    '${p['jenis'] == 'harian' ? '\nAbsen hari itu ikut dihapus.' : ''}',
              ),
            ),
          ],
        ),
        const SizedBox(height: 22),
        const JudulSeksi('Retur Barang Customer'),
        TabelTotal<Map<String, dynamic>>(
          kolom: const [
            Kolom('Barang', flex: 3),
            Kolom('Mobil', flex: 3),
            Kolom('Merk', flex: 2),
            Kolom('Jumlah', flex: 1, align: TextAlign.center),
            Kolom('Total', flex: 2, align: TextAlign.right),
            Kolom('Metode', flex: 2),
            Kolom('Waktu pembelian', flex: 2),
            Kolom('Staff penerima', flex: 2),
            Kolom('Jam', flex: 1),
          ],
          rows: retur,
          kosong: 'Belum ada retur barang customer',
          total: rupiah(jumlah(retur, 'total')),
          sel: (r, _) => [
            Sel('${r['nama']}'),
            Sel('${r['mobil']}'),
            Sel('${r['merk']}'),
            Text('${r['jumlah']}', textAlign: TextAlign.center, style: angkaStyle),
            selAngka(rupiah(nInt(r['total']))),
            Sel(r['metode'] == 'bon' ? 'Potong bon' : labelMetode(r['metode'])),
            Sel(waktu(r['waktu_pembelian'])),
            Sel('${r['staff_penerima']}'),
            Sel(waktu(r['waktu_retur']).split(', ').last),
          ],
        ),
        const SizedBox(height: 22),
        const JudulSeksi('Pembayaran Bon Customer'),
        TabelTotal<Map<String, dynamic>>(
          kolom: const [
            Kolom('Customer', flex: 3),
            Kolom('No nota', flex: 2),
            Kolom('Jumlah dibayar', flex: 2, align: TextAlign.right),
            Kolom('Sisa hutang', flex: 2, align: TextAlign.right),
            Kolom('Metode pembayaran', flex: 2),
            Kolom('Kasir', flex: 2),
            Kolom('Jam', flex: 1),
          ],
          rows: bayarBon,
          kosong: 'Belum ada pembayaran bon',
          total: rupiah(jumlah(bayarBon, 'jumlah')),
          sel: (b, _) => [
            Sel('${b['customer']}'),
            Sel('${b['no_nota']}'),
            selAngka(rupiah(nInt(b['jumlah']))),
            selAngka(nInt(b['sisa_hutang']) == 0 ? 'Lunas' : rupiah(nInt(b['sisa_hutang']))),
            Sel(labelMetode(b['metode'])),
            Sel('${b['kasir']}'),
            Sel(waktu(b['waktu']).split(', ').last),
          ],
        ),
        const SizedBox(height: 22),
        const JudulSeksi('Pengeluaran Kas'),
        const Text('Bayar Sales', style: TextStyle(fontSize: 13, color: AppColors.textSecondary)),
        const SizedBox(height: 6),
        TabelTotal<Map<String, dynamic>>(
          kolom: const [
            Kolom('Sales', flex: 3),
            Kolom('Tanggal jatuh tempo', flex: 2),
            Kolom('Tanggal barang masuk', flex: 2),
            Kolom('Tanggal order', flex: 2),
            Kolom('Jumlah yang dibayar', flex: 2, align: TextAlign.right),
            Kolom('Metode pembayaran', flex: 2),
            Kolom('Kasir', flex: 2),
          ],
          rows: bayarSales,
          kosong: 'Belum ada pembayaran ke sales',
          total: rupiah(jumlah(bayarSales, 'jumlah')),
          sel: (x, _) => [
            Sel('${x['sales']}'),
            Sel(tanggal(x['jatuh_tempo'])),
            Sel(tanggal(x['tanggal_masuk'])),
            Sel(tanggal(x['tanggal_order'])),
            selAngka(rupiah(nInt(x['jumlah']))),
            Sel(labelMetode(x['metode'])),
            Sel('${x['kasir']}'),
          ],
        ),
      ],
    );
  }

  Widget _subJudul(String teks, Widget tombol) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(
          children: [
            Text(teks, style: const TextStyle(fontSize: 13, color: AppColors.textSecondary)),
            const SizedBox(width: 12),
            tombol,
          ],
        ),
      );
}
