import 'dart:convert';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/auth_provider.dart';
import '../services/api_service.dart';
import '../tampilan/logo.dart';
import '../theme/app_theme.dart';
import '../util/cetak.dart';
import '../util/perangkat.dart';
import '../widgets/dialogs.dart';

class KartuPengaturan extends StatelessWidget {
  final IconData ikon;
  final String judul;
  final String keterangan;
  final Widget child;

  const KartuPengaturan({
    super.key,
    required this.ikon,
    required this.judul,
    required this.keterangan,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(ikon, size: 20, color: AppColors.textSecondary),
              const SizedBox(width: 8),
              Text(judul, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            ],
          ),
          const SizedBox(height: 8),
          Text(keterangan, style: const TextStyle(fontSize: 13, color: AppColors.textSecondary)),
          const SizedBox(height: 16),
          child,
        ],
      ),
    );
  }
}

/// Pilih satu file gambar; null bila batal. `tipe` = MIME yang dikirim ke server.
Future<({Uint8List data, String tipe})?> _pilihGambar(
  BuildContext context, {
  required List<String> ekstensi,
  required int maksByte,
}) async {
  final f = await openFile(acceptedTypeGroups: [
    XTypeGroup(label: ekstensi.contains('mp4') ? 'Gambar / Video' : 'Gambar', extensions: ekstensi)
  ]);
  if (f == null) return null;
  final video = f.name.toLowerCase().endsWith('.mp4');
  // Video boleh lebih besar dari gambar (gambar dikompres server, video disimpan apa adanya).
  final maks = video ? 30 << 20 : maksByte;
  if (await f.length() > maks) {
    if (context.mounted) {
      tampilkanError(context, 'Ukuran ${video ? 'video' : 'gambar'} maksimal ${maks ~/ (1 << 20)} MB');
    }
    return null;
  }
  final data = await f.readAsBytes();
  final tipe = switch (f.name.split('.').last.toLowerCase()) {
    'png' => 'image/png',
    'jpg' || 'jpeg' => 'image/jpeg',
    'webp' => 'image/webp',
    'bmp' => 'image/bmp',
    'mp4' => 'video/mp4',
    _ => '',
  };
  if (tipe.isEmpty) {
    if (context.mounted) tampilkanError(context, 'Format gambar tidak didukung');
    return null;
  }
  return (data: data, tipe: tipe);
}

/// Nama, alamat, telp, dan logo toko. Dipakai di header semua aplikasi, Layar Pelanggan, dan nota.
class KartuIdentitasToko extends ConsumerStatefulWidget {
  const KartuIdentitasToko({super.key});

  @override
  ConsumerState<KartuIdentitasToko> createState() => _KartuIdentitasTokoState();
}

class _KartuIdentitasTokoState extends ConsumerState<KartuIdentitasToko> {
  final _nama = TextEditingController();
  final _alamat = TextEditingController();
  final _telp = TextEditingController();
  Toko? _toko;
  bool _menyimpan = false;

  ApiService get _api => ref.read(apiServiceProvider);

  @override
  void initState() {
    super.initState();
    _muat();
  }

  @override
  void dispose() {
    for (final c in [_nama, _alamat, _telp]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _muat({bool isiForm = true}) async {
    try {
      final t = Toko.fromJson(await _api.get('/toko') as Map<String, dynamic>);
      if (!mounted) return;
      setState(() {
        _toko = t;
        if (isiForm) {
          _nama.text = t.nama;
          _alamat.text = t.alamat;
          _telp.text = t.telp;
        }
      });
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    }
  }

  Future<void> _simpan() async {
    setState(() => _menyimpan = true);
    try {
      await _api.put('/toko', {'nama': _nama.text.trim(), 'alamat': _alamat.text, 'telp': _telp.text});
      ref.invalidate(tokoProvider);
      if (mounted) tampilkanInfo(context, 'Identitas toko disimpan');
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    } finally {
      if (mounted) setState(() => _menyimpan = false);
    }
  }

  Future<void> _gantiLogo() async {
    // Logo juga dicetak di nota PDF, jadi dibatasi PNG/JPG.
    final g = await _pilihGambar(context, ekstensi: const ['png', 'jpg', 'jpeg', 'webp'], maksByte: 5 << 20);
    if (g == null) return;
    try {
      await _api.put('/toko/logo', {'tipe': g.tipe, 'base64': base64Encode(g.data)});
      ref.invalidate(tokoProvider);
      await _muat(isiForm: false);
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    }
  }

  Future<void> _hapusLogo() async {
    if (!await konfirmasiHapus(context, judul: 'Hapus logo toko?')) return;
    try {
      await _api.delete('/toko/logo');
      ref.invalidate(tokoProvider);
      await _muat(isiForm: false);
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final toko = _toko;
    return KartuPengaturan(
      ikon: Icons.storefront_outlined,
      judul: 'Identitas Toko',
      keterangan: 'Nama dan logo tampil di aplikasi Admin, Kasir, Penjualan, Layar Pelanggan, dan nota.',
      child: toko == null
          ? const SizedBox(height: 40, child: Center(child: CircularProgressIndicator()))
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Column(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        border: Border.all(color: AppColors.border),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const LogoToko(ukuran: 112),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: _gantiLogo,
                      icon: const Icon(Icons.image_outlined, size: 18),
                      label: Text(toko.adaLogo ? 'Ganti logo' : 'Pilih logo'),
                    ),
                    if (toko.adaLogo)
                      TextButton(
                        onPressed: _hapusLogo,
                        child: const Text('Hapus logo', style: TextStyle(color: AppColors.error)),
                      ),
                    const Text('PNG/JPG/WEBP, maks 5 MB (otomatis dikompres)',
                        style: TextStyle(fontSize: 11.5, color: AppColors.textMuted)),
                  ],
                ),
                const SizedBox(width: 24),
                Flexible(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 520),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        TextField(controller: _nama, decoration: const InputDecoration(labelText: 'Nama toko')),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _alamat,
                          minLines: 2,
                          maxLines: 2,
                          decoration: const InputDecoration(labelText: 'Alamat'),
                        ),
                        const SizedBox(height: 12),
                        TextField(controller: _telp, decoration: const InputDecoration(labelText: 'No. telp / WA')),
                        const SizedBox(height: 16),
                        FilledButton.icon(
                          onPressed: _menyimpan ? null : _simpan,
                          icon: const Icon(Icons.save_outlined, size: 18),
                          label: const Text('Simpan'),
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

/// Mode tampilan: harga modal di layar Penjualan disamarkan atau ditampilkan.
class KartuModeTampilan extends ConsumerWidget {
  const KartuModeTampilan({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final toko = ref.watch(tokoProvider).valueOrNull;
    return KartuPengaturan(
      ikon: Icons.visibility_off_outlined,
      judul: 'Mode Tampilan',
      keterangan: 'Berlaku untuk semua komputer penjualan.',
      child: Column(children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Sembunyikan harga modal'),
          subtitle: const Text('Kolom modal di layar Penjualan, Cari Item, dan detail barang dibuat samar.'),
          value: toko?.sembunyikanModal ?? true,
          onChanged: toko == null
              ? null
              : (v) async {
                  try {
                    await ref.read(apiServiceProvider).put('/toko', {
                      'nama': toko.nama,
                      'alamat': toko.alamat,
                      'telp': toko.telp,
                      'sembunyikan_modal': v,
                    });
                    ref.invalidate(tokoProvider);
                  } catch (e) {
                    if (context.mounted) tampilkanError(context, e);
                  }
                },
        ),
        // PDF hal. 73 "Bintang Modal".
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Bintang modal'),
          subtitle: const Text('Modal ditutup ★★★★★ (bukan samar); tekan & tahan kolom modal untuk melihat kodenya.'),
          value: toko?.modalBintang ?? false,
          onChanged: toko == null || !toko.sembunyikanModal
              ? null
              : (v) async {
                  try {
                    await ref.read(apiServiceProvider).put('/toko/penjualan', {'modal_bintang': v});
                    ref.invalidate(tokoProvider);
                  } catch (e) {
                    if (context.mounted) tampilkanError(context, e);
                  }
                },
        ),
      ]),
    );
  }
}

/// Bagian layar yang bisa diberi gambar (PDF hal. 61 & 73).
const _posisiIklan = [
  ('atas', 'Layar pelanggan · bagian atas', 'Menggantikan kotak nama toko & alamat. Ukuran ideal 1920×120.'),
  (
    'tengah',
    'Layar pelanggan · bagian tengah (gambar / video)',
    'Iklan utama di samping daftar belanja. Ideal 16:9 (1600×900). Video MP4 maks 30 MB, diputar sampai selesai tanpa suara.',
  ),
  (
    'bawah',
    'Layar pelanggan · bagian bawah',
    'Menggantikan tulisan "Terima kasih sudah berbelanja". Ukuran ideal 1300×110.'
  ),
  (
    'penjualan',
    'Layar penjualan (karyawan) · banner atas',
    'Strip gambar di atas layar penjualan, mis. promo atau pengumuman. Ukuran ideal 1920×90.',
  ),
];

/// Gambar & iklan: layar pelanggan bagian atas/tengah/bawah dan banner layar penjualan; berganti tiap N detik.
class KartuIklan extends ConsumerStatefulWidget {
  const KartuIklan({super.key});

  @override
  ConsumerState<KartuIklan> createState() => _KartuIklanState();
}

class _KartuIklanState extends ConsumerState<KartuIklan> {
  List<({String id, String posisi, bool video})>? _daftar;
  final Map<String, Uint8List> _gambar = {};
  String? _proses;
  final _detik = TextEditingController();

  ApiService get _api => ref.read(apiServiceProvider);

  @override
  void initState() {
    super.initState();
    _muat();
  }

  @override
  void dispose() {
    _detik.dispose();
    super.dispose();
  }

  /// Respons /iklan berisi daftar id; gambar yang belum ada di cache diambil satu per satu (video tidak diunduh).
  Future<void> _terapkan(dynamic data) async {
    final daftar = [
      for (final j in (data as List).cast<Map<String, dynamic>>())
        (id: j['id'] as String, posisi: j['posisi'] as String? ?? 'tengah', video: j['video'] == true),
    ];
    for (final x in daftar.where((x) => !x.video && !_gambar.containsKey(x.id))) {
      final d = await _api.get('/iklan/${x.id}') as Map<String, dynamic>;
      _gambar[x.id] = base64Decode(d['base64'] as String);
    }
    _gambar.removeWhere((id, _) => !daftar.any((x) => x.id == id));
    if (mounted) setState(() => _daftar = daftar);
  }

  Future<void> _muat() async {
    try {
      await _terapkan(await _api.get('/iklan'));
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    }
  }

  Future<void> _tambah(String posisi) async {
    final g = await _pilihGambar(context,
        ekstensi: ['png', 'jpg', 'jpeg', 'webp', 'bmp', if (posisi == 'tengah') 'mp4'], maksByte: 10 << 20);
    if (g == null) return;
    setState(() => _proses = posisi);
    try {
      await _terapkan(await _api.post('/iklan', {'posisi': posisi, 'tipe': g.tipe, 'base64': base64Encode(g.data)}));
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    } finally {
      if (mounted) setState(() => _proses = null);
    }
  }

  Future<void> _hapus(String judul, String id) async {
    if (!await konfirmasiHapus(context, judul: 'Hapus $judul?')) return;
    try {
      await _terapkan(await _api.delete('/iklan/$id'));
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    }
  }

  Future<void> _simpanDetik() async {
    final n = int.tryParse(_detik.text.trim());
    if (n == null || n < 3 || n > 3600) {
      tampilkanError(context, 'Isi 3 sampai 3600 detik');
      return;
    }
    try {
      await _api.put('/toko/penjualan', {'iklan_detik': n});
      ref.invalidate(tokoProvider);
      if (mounted) tampilkanInfo(context, 'Lama tampil per gambar: $n detik');
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    }
  }

  Widget _kotak({required Widget? child, Color? warna, Color? garis}) => Container(
        width: 192,
        height: 108,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: warna ?? AppColors.surfaceAlt,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: garis ?? AppColors.border),
        ),
        child: child,
      );

  @override
  Widget build(BuildContext context) {
    final daftar = _daftar;
    final detik = ref.watch(tokoProvider).valueOrNull?.iklanDetik;
    if (detik != null && _detik.text.isEmpty) _detik.text = '$detik';
    return KartuPengaturan(
      ikon: Icons.slideshow_outlined,
      judul: 'Gambar & Iklan',
      keterangan: 'Tampil di Layar Pelanggan dan layar penjualan semua komputer toko ini. Tiap bagian boleh banyak '
          'gambar (maks 20) yang berganti bergiliran. Gambar maks 10 MB, otomatis dikompres. Bagian yang kosong '
          'memakai tampilan bawaan.',
      child: daftar == null
          ? const SizedBox(height: 40, child: Center(child: CircularProgressIndicator()))
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  const Text('Lama tampil per gambar', style: TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(width: 12),
                  SizedBox(
                    width: 90,
                    child: TextField(
                      controller: _detik,
                      textAlign: TextAlign.right,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(isDense: true, suffixText: 'detik'),
                      onSubmitted: (_) => _simpanDetik(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  TextButton(onPressed: _simpanDetik, child: const Text('Simpan')),
                ]),
                for (final (posisi, judul, ket) in _posisiIklan) ...[
                  const SizedBox(height: 18),
                  Text(judul, style: const TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(ket, style: const TextStyle(fontSize: 12.5, color: AppColors.textSecondary)),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    children: [
                      for (final (i, x) in daftar.where((x) => x.posisi == posisi).indexed)
                        Stack(
                          children: [
                            _kotak(
                              warna: x.video ? Colors.black : null,
                              child: x.video
                                  ? const Center(
                                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                                        Icon(Icons.play_circle_outline, color: Colors.white, size: 36),
                                        Text('Video', style: TextStyle(color: Colors.white)),
                                      ]),
                                    )
                                  : _gambar[x.id] == null
                                      ? null
                                      : Image.memory(_gambar[x.id]!, fit: BoxFit.contain),
                            ),
                            Positioned(
                              left: 6,
                              top: 6,
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                                decoration:
                                    BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(6)),
                                child: Text('${i + 1}', style: const TextStyle(color: Colors.white, fontSize: 12)),
                              ),
                            ),
                            Positioned(
                              right: 2,
                              top: 2,
                              child: IconButton.filledTonal(
                                tooltip: 'Hapus',
                                visualDensity: VisualDensity.compact,
                                onPressed: () => _hapus('${x.video ? 'video' : 'gambar'} ${i + 1} · $judul', x.id),
                                icon: const Icon(Icons.delete_outline, size: 18, color: AppColors.error),
                              ),
                            ),
                          ],
                        ),
                      InkWell(
                        onTap: _proses != null ? null : () => _tambah(posisi),
                        borderRadius: BorderRadius.circular(8),
                        child: _kotak(
                          warna: AppColors.accentLight,
                          garis: AppColors.accent,
                          child: Center(
                            child: _proses == posisi
                                ? const CircularProgressIndicator()
                                : Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(Icons.add_photo_alternate_outlined, color: AppColors.accent),
                                      const SizedBox(height: 4),
                                      Text(posisi == 'tengah' ? 'Tambah gambar / video' : 'Tambah gambar',
                                          style: const TextStyle(color: AppColors.accent, fontWeight: FontWeight.w600)),
                                    ],
                                  ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
    );
  }
}
