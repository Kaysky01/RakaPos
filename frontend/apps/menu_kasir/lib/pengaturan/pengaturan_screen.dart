import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/auth_provider.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../util/perangkat.dart';
import '../widgets/dialogs.dart';
import '../widgets/page_header.dart';
import 'kelompok_toko.dart';
import 'pengaturan_toko.dart';
import 'setting_kode_screen.dart';

/// Pengaturan Umum (Admin): identitas & logo toko, mode tampilan, iklan Layar Pelanggan,
/// jumlah komputer penjualan, dan panduan menyambungkan komputer lewat LAN.
class PengaturanScreen extends ConsumerStatefulWidget {
  const PengaturanScreen({super.key});

  @override
  ConsumerState<PengaturanScreen> createState() => _PengaturanScreenState();
}

class _PengaturanScreenState extends ConsumerState<PengaturanScreen> {
  int? _jumlah;
  List<String> _ipLan = const [];

  ApiService get _api => ref.read(apiServiceProvider);

  /// Server ada di komputer ini kalau aplikasi Admin terhubung ke 127.0.0.1 / localhost.
  bool get _serverDiSini {
    final host = ApiService.server.split(':').first;
    return host == '127.0.0.1' || host == 'localhost';
  }

  String get _port => ApiService.server.contains(':') ? ApiService.server.split(':').last : '8080';

  @override
  void initState() {
    super.initState();
    _muat();
  }

  Future<void> _muat() async {
    try {
      final toko = await _api.get('/toko') as Map<String, dynamic>;
      if (mounted) setState(() => _jumlah = (toko['jumlah_komputer'] as num?)?.toInt() ?? 4);
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    }
    try {
      final ip = <String>[];
      for (final ni in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
        for (final a in ni.addresses) {
          if (!a.isLoopback && !a.isLinkLocal) ip.add(a.address);
        }
      }
      if (mounted) setState(() => _ipLan = ip);
    } catch (_) {}
  }

  Future<void> _ubah(int jumlah) async {
    try {
      final d = await _api.put('/toko/komputer', {'jumlah': jumlah}) as Map<String, dynamic>;
      if (!mounted) return;
      setState(() => _jumlah = (d['jumlah_komputer'] as num).toInt());
      ref.invalidate(jumlahKomputerProvider);
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const PageHeader(title: 'Pengaturan Umum'),
        const SizedBox(height: 16),
        const KartuIdentitasToko(),
        const SizedBox(height: 16),
        const KartuKelompokToko(),
        const SizedBox(height: 16),
        const AturanBarcode(),
        const SizedBox(height: 16),
        const KartuModeTampilan(),
        const SizedBox(height: 16),
        const KartuIklan(),
        const SizedBox(height: 16),
        KartuPengaturan(
          ikon: Icons.computer,
          judul: 'Komputer Penjualan',
          keterangan: 'Jumlah komputer penjualan di toko. Kasir menampilkan satu kotak antrian per komputer, '
              'dan komputer penjualan memilih nomornya dari daftar ini.',
          child: Row(
            children: [
              IconButton.outlined(
                tooltip: 'Kurangi',
                onPressed: _jumlah != null && _jumlah! > 1 ? () => _ubah(_jumlah! - 1) : null,
                icon: const Icon(Icons.remove),
              ),
              SizedBox(
                width: 140,
                child: Text(
                  _jumlah == null ? '…' : '$_jumlah komputer',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                ),
              ),
              IconButton.outlined(
                tooltip: 'Tambah',
                onPressed: _jumlah != null && _jumlah! < 30 ? () => _ubah(_jumlah! + 1) : null,
                icon: const Icon(Icons.add),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        KartuPengaturan(
          ikon: Icons.lan_outlined,
          judul: 'Menyambungkan Komputer (Jaringan Toko / LAN)',
          keterangan: 'Semua komputer kasir dan penjualan terhubung ke satu komputer utama yang menjalankan server.',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_serverDiSini) ...[
                const Text('Server berjalan di komputer ini. Di komputer lain, isi alamat server:',
                    style: TextStyle(fontSize: 13.5)),
                const SizedBox(height: 8),
                if (_ipLan.isEmpty)
                  const Text('Komputer ini belum tersambung ke jaringan (kabel LAN / WiFi).',
                      style: TextStyle(color: AppColors.error))
                else
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [for (final ip in _ipLan) _Alamat('$ip:$_port')],
                  ),
              ] else ...[
                const Text('Aplikasi ini terhubung ke server di:', style: TextStyle(fontSize: 13.5)),
                const SizedBox(height: 8),
                _Alamat(ApiService.server),
                const SizedBox(height: 4),
                const Text('Pakai alamat yang sama di komputer kasir dan penjualan.',
                    style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary)),
              ],
              const SizedBox(height: 16),
              const Text('Langkah', style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              for (final (i, s) in const [
                'Sambungkan semua komputer ke router/switch yang sama (kabel LAN atau WiFi toko).',
                'Pastikan komputer utama menyala dan server berjalan (installer Admin tipe "Komputer utama" '
                    'membuatnya jalan otomatis saat komputer menyala).',
                'Di komputer kasir/penjualan, buka aplikasinya. Di layar login klik "Ubah" pada baris Server.',
                'Isi alamat di atas lalu klik "Tes & Simpan". Kalau tersambung, login dengan akun komputer itu.',
                'Komputer penjualan: pilih nomor komputer di pojok kanan atas (Komputer 1, 2, ...).',
              ].indexed)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text('${i + 1}.  $s', style: const TextStyle(fontSize: 13.5)),
                ),
              const SizedBox(height: 8),
              const Text(
                'Tidak tersambung? Cek kedua komputer ada di jaringan yang sama, dan Windows Firewall di komputer utama '
                'mengizinkan port 8080 (installer sudah membukanya untuk jaringan Private). Atur jaringan WiFi/LAN '
                'di komputer utama sebagai "Private network".',
                style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Alamat extends StatelessWidget {
  final String alamat;

  const _Alamat(this.alamat);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.only(left: 14, right: 4),
      decoration: BoxDecoration(
        color: AppColors.accentLight,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.accentSurface),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SelectableText(alamat,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.accent)),
          IconButton(
            tooltip: 'Salin',
            icon: const Icon(Icons.copy, size: 16),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: alamat));
              tampilkanInfo(context, 'Disalin: $alamat');
            },
          ),
        ],
      ),
    );
  }
}
