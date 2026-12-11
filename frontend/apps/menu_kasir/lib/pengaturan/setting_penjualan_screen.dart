import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/auth_provider.dart';
import '../util/cetak.dart';
import '../util/format.dart';
import '../util/perangkat.dart';
import '../util/suara.dart';
import '../widgets/dialogs.dart';
import '../widgets/page_header.dart';
import 'pengaturan_toko.dart';

/// Setting Penjualan (Admin): aturan layar penjualan untuk semua komputer penjualan toko ini (disimpan di server).
class SettingPenjualanScreen extends ConsumerStatefulWidget {
  const SettingPenjualanScreen({super.key});

  @override
  ConsumerState<SettingPenjualanScreen> createState() => _SettingPenjualanScreenState();
}

class _SettingPenjualanScreenState extends ConsumerState<SettingPenjualanScreen> {
  Toko? _toko;
  bool _simpan = false;
  final _batasBon = TextEditingController();
  final _batasNota = TextEditingController();

  @override
  void initState() {
    super.initState();
    _muat();
  }

  @override
  void dispose() {
    _batasBon.dispose();
    _batasNota.dispose();
    super.dispose();
  }

  void _isi(Toko t) {
    _toko = t;
    _batasBon.text = t.batasBon > 0 ? angka(t.batasBon) : '';
    _batasNota.text = t.batasNotaBon > 0 ? '${t.batasNotaBon}' : '';
  }

  Future<void> _muat() async {
    try {
      final t = Toko.fromJson(await ref.read(apiServiceProvider).get('/toko') as Map<String, dynamic>);
      if (mounted) setState(() => _isi(t));
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    }
  }

  Future<void> _ubah(Map<String, dynamic> isi, String pesan) async {
    setState(() => _simpan = true);
    try {
      final d = await ref.read(apiServiceProvider).put('/toko/penjualan', isi) as Map<String, dynamic>;
      if (!mounted) return;
      setState(() => _isi(Toko.fromJson(d)));
      ref.invalidate(tokoProvider);
      tampilkanInfo(context, pesan);
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    } finally {
      if (mounted) setState(() => _simpan = false);
    }
  }

  Future<void> _simpanBatas() async {
    final rp = parseRupiah(_batasBon.text);
    final nota = int.tryParse(_batasNota.text.trim()) ?? 0;
    await _ubah({'batas_bon': rp, 'batas_nota_bon': nota},
        rp == 0 && nota == 0 ? 'Batas bon dimatikan (tanpa batas)' : 'Batas bon customer disimpan');
  }

  @override
  Widget build(BuildContext context) {
    final t = _toko;
    const memuat = Padding(padding: EdgeInsets.all(12), child: LinearProgressIndicator());
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const PageHeader(title: 'Setting Penjualan'),
        const SizedBox(height: 16),
        KartuPengaturan(
          ikon: Icons.visibility_outlined,
          judul: 'Tampilan Data',
          keterangan: 'Sembunyikan angka yang tidak perlu dilihat karyawan. Berlaku untuk semua komputer toko ini; '
              'data tetap tersimpan dan laporan tidak berubah.',
          child: t == null
              ? memuat
              : Column(
                  children: [
                    for (final (kunci, judul, sub, nilai) in [
                      (
                        'tampil_nilai_katalog',
                        'Tampilkan total nilai barang di katalog produk',
                        'Kolom Total Nilai, Total Nilai Produk di bawah katalog, di halaman produk, dan di export Excel.',
                        t.tampilNilaiKatalog
                      ),
                      (
                        'tampil_nilai_transaksi',
                        'Tampilkan total nilai transaksi',
                        'Total Transaksi dan Total Keuntungan di atas menu Transaksi.',
                        t.tampilNilaiTransaksi
                      ),
                      (
                        'tampil_stok_ideal_order',
                        'Tampilkan kolom stok ideal di Order Produk',
                        'Kalau dimatikan, kolom Stok Ideal, Kosong, dan Perlu Order tidak muncul di Order Produk.',
                        t.tampilStokIdealOrder
                      ),
                      (
                        'opname_sembunyi_stok',
                        'Sembunyikan stok sistem saat stok opname',
                        'Penghitung tidak melihat angka stok sistem sampai tombol mata ditekan.',
                        t.opnameSembunyiStok
                      ),
                    ])
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(judul, style: const TextStyle(fontWeight: FontWeight.w600)),
                        subtitle: Text(sub),
                        value: nilai,
                        onChanged: _simpan ? null : (v) => _ubah({kunci: v}, '$judul: ${v ? 'nyala' : 'mati'}'),
                      ),
                  ],
                ),
        ),
        const SizedBox(height: 16),
        KartuPengaturan(
          ikon: Icons.pin_outlined,
          judul: 'Edit Jumlah (Pcs)',
          keterangan: 'Berlaku untuk semua komputer penjualan. Kalau dimatikan, kolom Pcs tidak bisa diketik: '
              'untuk menambah jumlah barang harus scan barcode barangnya lagi (setiap scan menambah 1). '
              'Barang yang salah tetap bisa dihapus dari keranjang.',
          child: t == null
              ? memuat
              : SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(t.kunciPcs ? 'Pcs tidak bisa diketik (harus scan)' : 'Pcs bisa diketik',
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Text(t.kunciPcs
                      ? 'Penjualan menambah jumlah dengan scan barcode.'
                      : 'Penjualan boleh mengetik jumlah langsung di kolom Pcs.'),
                  value: !t.kunciPcs,
                  onChanged: _simpan
                      ? null
                      : (bisaEdit) => _ubah(
                          {'kunci_pcs': !bisaEdit},
                          bisaEdit
                              ? 'Pcs bisa diketik lagi di layar penjualan'
                              : 'Pcs dikunci: tambah jumlah barang harus scan barcode'),
                ),
        ),
        const SizedBox(height: 16),
        KartuPengaturan(
          ikon: Icons.volume_up_outlined,
          judul: 'Suara Total',
          keterangan: 'Komputer penjualan membacakan total supaya customer mendengar jumlah yang harus dibayar. '
              'Tombol speaker di samping Checkout selalu bisa dipakai untuk membacakan total kapan saja. '
              'Suara bahasa Indonesia memakai "Microsoft Andika" bawaan Windows; kalau belum ada, pasang di '
              'Settings Windows > Time & Language > Speech > Add voices > Indonesian.',
          child: t == null
              ? memuat
              : Column(
                  children: [
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Bunyikan suara total harga transaksi penjualan',
                          style: TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: const Text('Dibacakan saat nota dikirim ke kasir (Checkout).'),
                      value: t.suaraTotal,
                      onChanged: _simpan
                          ? null
                          : (v) => _ubah({'suara_total': v},
                              v ? 'Suara total transaksi dinyalakan' : 'Suara total transaksi dimatikan'),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Bunyikan suara total harga transaksi retur',
                          style: TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: const Text('Dibacakan saat retur dikirim ke kasir.'),
                      value: t.suaraRetur,
                      onChanged: _simpan
                          ? null
                          : (v) => _ubah(
                              {'suara_retur': v}, v ? 'Suara total retur dinyalakan' : 'Suara total retur dimatikan'),
                    ),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: () => ucapkanTotal(130000),
                        icon: const Icon(Icons.play_arrow_rounded, size: 18),
                        label: const Text('Tes suara di komputer ini'),
                      ),
                    ),
                  ],
                ),
        ),
        const SizedBox(height: 16),
        KartuPengaturan(
          ikon: Icons.credit_score_outlined,
          judul: 'Batas Bon Customer',
          keterangan: 'Bon ditolak (di layar penjualan dan di kasir) kalau hutang customer melebihi batas. '
              'Kosongkan atau isi 0 untuk tanpa batas. Berlaku untuk semua customer toko ini.',
          child: t == null
              ? memuat
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 16,
                      runSpacing: 12,
                      children: [
                        SizedBox(
                          width: 260,
                          child: TextField(
                            controller: _batasBon,
                            inputFormatters: [RibuanFormatter()],
                            textAlign: TextAlign.right,
                            decoration: const InputDecoration(
                              labelText: 'Maksimal total hutang per customer',
                              prefixText: 'Rp ',
                              hintText: 'tanpa batas',
                            ),
                          ),
                        ),
                        SizedBox(
                          width: 260,
                          child: TextField(
                            controller: _batasNota,
                            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                            textAlign: TextAlign.right,
                            decoration: const InputDecoration(
                              labelText: 'Maksimal nota bon belum lunas',
                              suffixText: 'nota',
                              hintText: 'tanpa batas',
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      t.batasBon == 0 && t.batasNotaBon == 0
                          ? 'Saat ini: tanpa batas.'
                          : 'Saat ini: ${t.batasBon > 0 ? 'hutang maks ${rupiah(t.batasBon)}' : 'hutang tanpa batas'}'
                              ' · ${t.batasNotaBon > 0 ? 'maks ${t.batasNotaBon} nota bon' : 'jumlah nota tanpa batas'}.',
                      style: const TextStyle(fontSize: 13),
                    ),
                    const SizedBox(height: 8),
                    FilledButton.icon(
                      onPressed: _simpan ? null : _simpanBatas,
                      icon: const Icon(Icons.save_outlined, size: 18),
                      label: const Text('Simpan batas bon'),
                    ),
                  ],
                ),
        ),
      ],
    );
  }
}
