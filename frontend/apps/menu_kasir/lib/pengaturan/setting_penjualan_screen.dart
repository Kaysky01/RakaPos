import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/auth_provider.dart';
import '../util/cetak.dart';
import '../util/perangkat.dart';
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

  @override
  void initState() {
    super.initState();
    _muat();
  }

  Future<void> _muat() async {
    try {
      final t = Toko.fromJson(await ref.read(apiServiceProvider).get('/toko') as Map<String, dynamic>);
      if (mounted) setState(() => _toko = t);
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    }
  }

  Future<void> _ubahKunci(bool kunci) async {
    setState(() => _simpan = true);
    try {
      final d = await ref.read(apiServiceProvider).put('/toko/penjualan', {'kunci_pcs': kunci}) as Map<String, dynamic>;
      if (!mounted) return;
      setState(() => _toko = Toko.fromJson(d));
      ref.invalidate(tokoProvider);
      tampilkanInfo(context,
          kunci ? 'Pcs dikunci: tambah jumlah barang harus scan barcode' : 'Pcs bisa diketik lagi di layar penjualan');
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    } finally {
      if (mounted) setState(() => _simpan = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = _toko;
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const PageHeader(title: 'Setting Penjualan'),
        const SizedBox(height: 16),
        KartuPengaturan(
          ikon: Icons.pin_outlined,
          judul: 'Edit Jumlah (Pcs)',
          keterangan: 'Berlaku untuk semua komputer penjualan. Kalau dimatikan, kolom Pcs tidak bisa diketik: '
              'untuk menambah jumlah barang harus scan barcode barangnya lagi (setiap scan menambah 1). '
              'Barang yang salah tetap bisa dihapus dari keranjang.',
          child: t == null
              ? const Padding(padding: EdgeInsets.all(12), child: LinearProgressIndicator())
              : SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(t.kunciPcs ? 'Pcs tidak bisa diketik (harus scan)' : 'Pcs bisa diketik',
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Text(t.kunciPcs
                      ? 'Penjualan menambah jumlah dengan scan barcode.'
                      : 'Penjualan boleh mengetik jumlah langsung di kolom Pcs.'),
                  value: !t.kunciPcs,
                  onChanged: _simpan ? null : (bisaEdit) => _ubahKunci(!bisaEdit),
                ),
        ),
      ],
    );
  }
}
