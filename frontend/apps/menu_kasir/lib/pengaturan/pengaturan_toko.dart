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
  final f = await openFile(acceptedTypeGroups: [XTypeGroup(label: 'Gambar', extensions: ekstensi)]);
  if (f == null) return null;
  final data = await f.readAsBytes();
  if (data.length > maksByte) {
    if (context.mounted) tampilkanError(context, 'Ukuran gambar maksimal ${maksByte ~/ (1 << 20)} MB');
    return null;
  }
  final tipe = switch (f.name.split('.').last.toLowerCase()) {
    'png' => 'image/png',
    'jpg' || 'jpeg' => 'image/jpeg',
    'webp' => 'image/webp',
    'bmp' => 'image/bmp',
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
                    const Text('PNG/JPG/WEBP, maks 5 MB (otomatis dikompres)', style: TextStyle(fontSize: 11.5, color: AppColors.textMuted)),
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
      child: SwitchListTile(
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
    );
  }
}

/// Gambar iklan untuk Layar Pelanggan; berganti tiap 30 detik.
class KartuIklan extends ConsumerStatefulWidget {
  const KartuIklan({super.key});

  @override
  ConsumerState<KartuIklan> createState() => _KartuIklanState();
}

class _KartuIklanState extends ConsumerState<KartuIklan> {
  List<String>? _ids;
  final Map<String, Uint8List> _gambar = {};
  bool _proses = false;

  ApiService get _api => ref.read(apiServiceProvider);

  @override
  void initState() {
    super.initState();
    _muat();
  }

  /// Respons /iklan berisi daftar id; gambar yang belum ada di cache diambil satu per satu.
  Future<void> _terapkan(dynamic data) async {
    final ids = [for (final j in (data as List)) (j as Map<String, dynamic>)['id'] as String];
    for (final id in ids.where((id) => !_gambar.containsKey(id))) {
      final d = await _api.get('/iklan/$id') as Map<String, dynamic>;
      _gambar[id] = base64Decode(d['base64'] as String);
    }
    _gambar.removeWhere((id, _) => !ids.contains(id));
    if (mounted) setState(() => _ids = ids);
  }

  Future<void> _muat() async {
    try {
      await _terapkan(await _api.get('/iklan'));
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    }
  }

  Future<void> _tambah() async {
    final g = await _pilihGambar(context, ekstensi: const ['png', 'jpg', 'jpeg', 'webp', 'bmp'], maksByte: 10 << 20);
    if (g == null) return;
    setState(() => _proses = true);
    try {
      await _terapkan(await _api.post('/iklan', {'tipe': g.tipe, 'base64': base64Encode(g.data)}));
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    } finally {
      if (mounted) setState(() => _proses = false);
    }
  }

  Future<void> _hapus(int nomor, String id) async {
    if (!await konfirmasiHapus(context, judul: 'Hapus gambar iklan $nomor?')) return;
    try {
      await _terapkan(await _api.delete('/iklan/$id'));
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ids = _ids;
    return KartuPengaturan(
      ikon: Icons.slideshow_outlined,
      judul: 'Iklan Layar Pelanggan',
      keterangan: 'Gambar berganti tiap 30 detik di Layar Pelanggan semua komputer penjualan. '
          'Ukuran ideal 16:9 (mis. 1600×900), maks 10 MB per gambar (otomatis dikompres ke WebP), maks 20 gambar.',
      child: ids == null
          ? const SizedBox(height: 40, child: Center(child: CircularProgressIndicator()))
          : Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (final (i, id) in ids.indexed)
                  Stack(
                    children: [
                      Container(
                        width: 192,
                        height: 108,
                        clipBehavior: Clip.antiAlias,
                        decoration: BoxDecoration(
                          color: AppColors.surfaceAlt,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: _gambar[id] == null ? null : Image.memory(_gambar[id]!, fit: BoxFit.contain),
                      ),
                      Positioned(
                        left: 6,
                        top: 6,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                          decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(6)),
                          child: Text('${i + 1}', style: const TextStyle(color: Colors.white, fontSize: 12)),
                        ),
                      ),
                      Positioned(
                        right: 2,
                        top: 2,
                        child: IconButton.filledTonal(
                          tooltip: 'Hapus gambar',
                          visualDensity: VisualDensity.compact,
                          onPressed: () => _hapus(i + 1, id),
                          icon: const Icon(Icons.delete_outline, size: 18, color: AppColors.error),
                        ),
                      ),
                    ],
                  ),
                InkWell(
                  onTap: _proses ? null : _tambah,
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    width: 192,
                    height: 108,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: AppColors.accent),
                      color: AppColors.accentLight,
                    ),
                    child: Center(
                      child: _proses
                          ? const CircularProgressIndicator()
                          : const Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.add_photo_alternate_outlined, color: AppColors.accent),
                                SizedBox(height: 4),
                                Text('Tambah gambar',
                                    style: TextStyle(color: AppColors.accent, fontWeight: FontWeight.w600)),
                              ],
                            ),
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}
