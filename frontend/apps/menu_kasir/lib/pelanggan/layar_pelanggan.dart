import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../util/cetak.dart';
import '../util/format.dart';
import 'iklan_media.dart';

/// Jendela terpisah untuk monitor pelanggan (PDF hal. 1 "Layar Bagian Pembeli").
/// Dibuka dengan argumen `--pelanggan <terminal>`; membaca isi keranjang terminal itu dari server.
/// File kunci per terminal: dipegang selama Layar Pelanggan terbuka, supaya Penjualan
/// tidak membuka jendela kedua saat buka otomatis.
File _fileKunci(String terminal) =>
    File('${Directory.systemTemp.path}${Platform.pathSeparator}rakapos_pelanggan_$terminal.lock');

// Disimpan agar kunci tidak lepas selama proses hidup.
// ignore: unused_element
RandomAccessFile? _kunci;

/// Dipanggil di awal Layar Pelanggan. false bila jendela untuk terminal ini sudah terbuka.
bool kunciLayarPelanggan(String terminal) {
  try {
    _kunci = _fileKunci(terminal).openSync(mode: FileMode.write)..lockSync(FileLock.exclusive);
    return true;
  } catch (_) {
    _kunci = null;
    return false;
  }
}

/// true bila Layar Pelanggan terminal ini sedang terbuka (kunci dipegang proses lain).
bool layarPelangganTerbuka(String terminal) {
  try {
    final f = _fileKunci(terminal).openSync(mode: FileMode.write);
    try {
      f.lockSync(FileLock.exclusive);
      f.unlockSync();
      return false;
    } catch (_) {
      return true;
    } finally {
      f.closeSync();
    }
  } catch (_) {
    return false;
  }
}

class LayarPelangganApp extends StatelessWidget {
  final String terminal;

  const LayarPelangganApp({super.key, required this.terminal});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'RAKA POS - Layar Pelanggan',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      home: _LayarPelanggan(terminal: terminal),
    );
  }
}

class _LayarPelanggan extends StatefulWidget {
  final String terminal;

  const _LayarPelanggan({required this.terminal});

  @override
  State<_LayarPelanggan> createState() => _LayarPelangganState();
}

class _LayarPelangganState extends State<_LayarPelanggan> {
  final _api = ApiService();
  Timer? _poll;
  Map<String, dynamic> _data = const {'status': 'kosong', 'items': []};
  Toko _toko = const Toko(nama: 'RAKA POS');
  // Iklan & logo diatur dari Pengaturan Umum (Admin) dan disimpan di server.
  // Iklan per bagian layar (PDF hal. 73): atas, tengah (gambar/video), bawah.
  late final _pemuat = PemuatIklan(_api);
  List<IklanMedia> _semuaIklan = const [];
  Uint8List? _logo;
  int _logoVersi = -1;
  bool _putus = false;
  Timer? _info;
  Timer? _token;

  @override
  void initState() {
    super.initState();
    _muatToko();
    _muatIklan();
    _ambil();
    _info = Timer.periodic(const Duration(seconds: 60), (_) {
      _muatToko();
      _muatIklan();
    });
    _poll = Timer.periodic(const Duration(seconds: 1), (_) => _ambil());
    // Komputer penjualan pindah toko → token berganti: muat ulang identitas toko, logo, dan iklan toko baru.
    _token = Timer.periodic(const Duration(seconds: 5), (_) async {
      if (await _api.bacaUlangToken() && mounted) {
        _logoVersi = -1;
        _semuaIklan = const [];
        _muatToko();
        _muatIklan();
      }
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    _info?.cancel();
    _token?.cancel();
    super.dispose();
  }

  Future<void> _muatToko() async {
    try {
      final t = Toko.fromJson(await _api.get('/toko') as Map<String, dynamic>);
      Uint8List? logo = _logo;
      if (t.logoVersi != _logoVersi) {
        logo =
            t.adaLogo ? base64Decode((await _api.get('/toko/logo') as Map<String, dynamic>)['base64'] as String) : null;
      }
      if (mounted) {
        setState(() {
          _toko = t;
          _logo = logo;
          _logoVersi = t.logoVersi;
        });
      }
    } catch (_) {}
  }

  Future<void> _muatIklan() async {
    try {
      final d = await _pemuat.muat();
      if (mounted) setState(() => _semuaIklan = d);
    } catch (_) {}
  }

  Future<void> _ambil() async {
    try {
      final d = await _api.get('/tampilan/${widget.terminal}') as Map<String, dynamic>;
      if (mounted) {
        setState(() {
          _data = d;
          _putus = false;
        });
      }
    } catch (_) {
      if (mounted && !_putus) setState(() => _putus = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = (_data['items'] as List? ?? const []).cast<Map<String, dynamic>>();
    final status = _data['status'] as String? ?? 'kosong';
    int n(String k) => (_data[k] as num?)?.toInt() ?? 0;
    final metode = _data['metode'] as String? ?? 'cash';
    final dibayar = status == 'lunas' || status == 'bon';
    final atas = _iklanDi('atas'), bawah = _iklanDi('bawah');

    return Scaffold(
      backgroundColor: AppColors.accent,
      body: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          children: [
            // Gambar bagian atas menggantikan kotak nama toko & alamat.
            if (atas.isNotEmpty)
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: SizedBox(height: 84, child: RotasiIklan(isi: atas, detik: _toko.iklanDetik)),
              )
            else
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(10)),
                child: Row(
                  children: [
                    if (_logo != null)
                      SizedBox(
                          height: 48,
                          width: 48,
                          child: Image.memory(_logo!, fit: BoxFit.contain, gaplessPlayback: true))
                    else
                      const Icon(Icons.storefront, size: 36, color: AppColors.accent),
                    const SizedBox(width: 12),
                    Text(_toko.nama, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800)),
                    const Spacer(),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (_toko.alamat.isNotEmpty)
                          Text('Alamat : ${_toko.alamat}', style: const TextStyle(fontSize: 15)),
                        if (_toko.telp.isNotEmpty)
                          Text('No Telp Toko : ${_toko.telp}', style: const TextStyle(fontSize: 15)),
                      ],
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 12),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Iklan memenuhi sisa layar; daftar belanja cukup panel sempit di kanan.
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(child: _panelIklan()),
                        const SizedBox(height: 12),
                        // Gambar bagian bawah menggantikan tulisan terima kasih.
                        if (bawah.isNotEmpty)
                          ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: SizedBox(height: 80, child: RotasiIklan(isi: bawah, detik: _toko.iklanDetik)),
                          )
                        else
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(10)),
                            child: Column(
                              children: [
                                const Text('TERIMA KASIH SUDAH BERBELANJA DI TOKO KAMI',
                                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
                                if (_toko.telp.isNotEmpty)
                                  Text('Kirim kritik dan saran melalui WA ${_toko.telp}',
                                      style: const TextStyle(fontSize: 15)),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  SizedBox(
                    width: 460,
                    child: Container(
                      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(10)),
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Container(
                            color: AppColors.accentLight,
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                            child: const Row(
                              children: [
                                SizedBox(width: 26, child: Text('#', style: _kepala)),
                                Expanded(child: Text('Barang', style: _kepala)),
                                SizedBox(width: 44, child: Text('Jml', style: _kepala, textAlign: TextAlign.center)),
                                SizedBox(width: 120, child: Text('Harga', style: _kepala, textAlign: TextAlign.right)),
                              ],
                            ),
                          ),
                          Expanded(
                            child: items.isEmpty
                                ? const Center(
                                    child: Text('Selamat datang',
                                        style: TextStyle(fontSize: 22, color: AppColors.textMuted)))
                                : ListView.builder(
                                    itemCount: items.length,
                                    itemBuilder: (_, i) {
                                      final it = items[i];
                                      return Container(
                                        color: i.isEven ? AppColors.accentLight.withValues(alpha: 0.5) : Colors.white,
                                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                                        child: Row(
                                          children: [
                                            SizedBox(
                                                width: 26,
                                                child: Text('${i + 1}', style: const TextStyle(fontSize: 15))),
                                            Expanded(
                                              child: Text.rich(
                                                  TextSpan(children: [
                                                    TextSpan(
                                                        text: '${it['nama']} ${it['merk']}',
                                                        style: const TextStyle(fontWeight: FontWeight.w700)),
                                                    if ((it['barcode'] as String? ?? '').isNotEmpty)
                                                      TextSpan(
                                                          text: '  |  ${it['barcode']}',
                                                          style: const TextStyle(color: AppColors.textSecondary)),
                                                  ]),
                                                  style: const TextStyle(fontSize: 15),
                                                  maxLines: 2,
                                                  overflow: TextOverflow.ellipsis),
                                            ),
                                            SizedBox(
                                                width: 44,
                                                child: Text('${it['qty']}',
                                                    textAlign: TextAlign.center, style: const TextStyle(fontSize: 15))),
                                            SizedBox(
                                              width: 120,
                                              child: Text(rupiah((it['total'] as num).toInt()),
                                                  textAlign: TextAlign.right, style: const TextStyle(fontSize: 15)),
                                            ),
                                          ],
                                        ),
                                      );
                                    },
                                  ),
                          ),
                          Container(
                            color: const Color(0xFFE2E8F0),
                            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                            child: Column(
                              children: [
                                _BarisTotal('Total', rupiah(n('total')), besar: true),
                                _BarisTotal(
                                  metode == 'bon'
                                      ? 'Bon (DP)'
                                      : metode == 'transfer'
                                          ? 'Transfer'
                                          : 'Cash',
                                  dibayar ? rupiah(n('bayar')) : '-',
                                ),
                                _BarisTotal(
                                  status == 'bon' ? 'Sisa Hutang' : 'Kembalian',
                                  dibayar ? rupiah(status == 'bon' ? n('sisa_hutang') : n('kembalian')) : '-',
                                  warna: dibayar
                                      ? (status == 'bon' ? const Color(0xFFB91C1C) : const Color(0xFF15803D))
                                      : null,
                                ),
                              ],
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.all(14),
                            color: dibayar
                                ? const Color(0xFFDCFCE7)
                                : status == 'menunggu'
                                    ? const Color(0xFFFEF3C7)
                                    : Colors.white,
                            child: Text(
                              _putus
                                  ? 'Menghubungkan ke server…'
                                  : dibayar
                                      ? 'Pembayaran diterima. Terima kasih!'
                                      : status == 'menunggu'
                                          ? 'Silakan lakukan pembayaran di kasir'
                                          : 'Keterangan : ${_data['keterangan'] ?? '-'}',
                              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<IklanMedia> _iklanDi(String posisi) => [
        for (final m in _semuaIklan)
          if (m.posisi == posisi) m
      ];

  Widget _panelIklan() {
    final tengah = _iklanDi('tengah');
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: tengah.isEmpty
          ? Container(
              color: Colors.white,
              alignment: Alignment.center,
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(_toko.nama,
                      style: const TextStyle(fontSize: 40, fontWeight: FontWeight.w800, color: AppColors.accent)),
                  const SizedBox(height: 12),
                  const Text('Gambar iklan diatur di aplikasi Admin: Pengaturan Umum > Gambar & Iklan.',
                      textAlign: TextAlign.center, style: TextStyle(color: AppColors.textMuted)),
                ],
              ),
            )
          // Iklan memenuhi seluruh panel (cover); buat gambar/video kira-kira 16:9 supaya tidak banyak terpotong.
          : ColoredBox(color: Colors.black, child: RotasiIklan(isi: tengah, detik: _toko.iklanDetik)),
    );
  }
}

const _kepala = TextStyle(fontSize: 15, fontWeight: FontWeight.w700);

class _BarisTotal extends StatelessWidget {
  final String label;
  final String nilai;
  final bool besar;
  final Color? warna;

  const _BarisTotal(this.label, this.nilai, {this.besar = false, this.warna});

  @override
  Widget build(BuildContext context) {
    final s = TextStyle(fontSize: besar ? 26 : 19, fontWeight: FontWeight.w800, color: warna);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(children: [Text(label, style: s), const Spacer(), Text(nilai, style: s)]),
    );
  }
}
