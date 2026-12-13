import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/auth_provider.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/app_table.dart';
import '../widgets/dialogs.dart';
import '../widgets/page_header.dart';

/// Satu toko di Menu Kelola Toko (pemilik).
class TokoKelola {
  final String id;
  final String kode;
  final String nama;
  final String alamat;
  final String telp;
  final String tipe;
  final bool aktif;
  final String kelompokId;
  final String kelompokNama;

  /// Daftar pelanggan dipakai bersama satu regional (PDF hal. 74 "Kelompokkan daftar pelanggan").
  final bool pelangganGabung;
  final String pusatId;
  final int jumlahAkun;
  final bool tokoIni;

  const TokoKelola({
    required this.id,
    required this.kode,
    required this.nama,
    required this.alamat,
    required this.telp,
    required this.tipe,
    required this.aktif,
    this.kelompokId = '',
    required this.kelompokNama,
    this.pelangganGabung = false,
    required this.pusatId,
    required this.jumlahAkun,
    required this.tokoIni,
  });

  bool get pusat => tipe == 'pusat';

  factory TokoKelola.fromJson(Map<String, dynamic> j) => TokoKelola(
        id: j['id'] as String,
        kode: j['kode'] as String? ?? '',
        nama: j['nama'] as String? ?? '',
        alamat: j['alamat'] as String? ?? '',
        telp: j['telp'] as String? ?? '',
        tipe: j['tipe'] as String? ?? 'pusat',
        aktif: j['aktif'] as bool? ?? true,
        kelompokId: j['kelompok_id'] as String? ?? '',
        kelompokNama: j['kelompok_nama'] as String? ?? '',
        pelangganGabung: j['pelanggan_gabung'] as bool? ?? false,
        pusatId: j['pusat_id'] as String? ?? '',
        jumlahAkun: (j['jumlah_akun'] as num?)?.toInt() ?? 0,
        tokoIni: j['toko_ini'] as bool? ?? false,
      );
}

/// Menu Kelola Toko (khusus pemilik): semua toko pusat & cabang di server.
/// Pusat baru = regional baru dengan katalog sendiri; cabang ikut katalog pusatnya, stoknya sendiri.
class KelolaTokoScreen extends ConsumerStatefulWidget {
  const KelolaTokoScreen({super.key});

  @override
  ConsumerState<KelolaTokoScreen> createState() => _KelolaTokoScreenState();
}

class _KelolaTokoScreenState extends ConsumerState<KelolaTokoScreen> {
  List<TokoKelola> _toko = const [];
  bool _loading = true;
  Object? _error;

  ApiService get _api => ref.read(apiServiceProvider);

  @override
  void initState() {
    super.initState();
    _muat();
  }

  void _isi(dynamic d) => _toko = [for (final t in d as List) TokoKelola.fromJson(t as Map<String, dynamic>)];

  Future<void> _muat() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final d = await _api.get('/kelola-toko');
      if (mounted) setState(() => _isi(d));
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _form({TokoKelola? toko, String tipe = 'pusat', String? pusatId}) async {
    final d = await showDialog<dynamic>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _DialogToko(api: _api, toko: toko, tipe: tipe, pusatId: pusatId, daftar: _toko),
    );
    if (d == null || !mounted) return;
    setState(() => _isi(d));
    // Pemilik langsung bisa memilih toko baru di bar atas.
    ref.read(authProvider.notifier).segarkan();
    tampilkanInfo(context, toko == null ? 'Toko ditambahkan' : 'Toko disimpan');
  }

  Future<void> _aktif(TokoKelola t, bool aktif) async {
    if (!aktif &&
        !await konfirmasiHapus(context,
            judul: 'Nonaktifkan ${t.nama}?',
            pesan: 'Toko tidak bisa dipilih saat login dan semua yang sedang membuka toko ini langsung keluar. '
                'Data toko tetap tersimpan dan bisa diaktifkan lagi.')) {
      return;
    }
    try {
      final d =
          await _api.put('/kelola-toko/${t.id}', {'nama': t.nama, 'alamat': t.alamat, 'telp': t.telp, 'aktif': aktif});
      if (!mounted) return;
      setState(() => _isi(d));
      ref.read(authProvider.notifier).segarkan();
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    }
  }

  /// Hapus permanen: hanya toko yang belum punya data (server menolak toko yang sudah dipakai — cukup dinonaktifkan).
  Future<void> _hapus(TokoKelola t) async {
    if (!await konfirmasiHapus(context,
        judul: 'Apakah yakin menghapus toko ${t.nama}?',
        pesan: 'Toko dihapus permanen dan tidak bisa dipulihkan. Hanya toko yang belum punya data '
            '(transaksi, stok, produk, pelanggan, akun) yang bisa dihapus.'
            '${t.pusat ? '\nToko pusat: hapus dulu semua cabangnya.' : ''}')) {
      return;
    }
    try {
      final d = await _api.delete('/kelola-toko/${t.id}');
      if (!mounted) return;
      setState(() => _isi(d));
      ref.read(authProvider.notifier).segarkan();
      tampilkanInfo(context, 'Toko ${t.nama} dihapus');
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    }
  }

  Future<void> _pelanggan(TokoKelola t, bool gabung) async {
    final ok = await konfirmasi(
      context,
      judul: gabung ? 'Gabungkan daftar pelanggan ${t.kelompokNama}?' : 'Pisahkan daftar pelanggan ${t.kelompokNama}?',
      pesan: gabung
          ? 'Pusat dan semua cabang di regional ini memakai daftar pelanggan yang sama: pelanggan dari toko mana pun '
              'bisa dicari & dipakai bon di toko lain. Hutang tetap tercatat di toko tempat belanja, tapi batas bon '
              'menghitung hutang pelanggan di semua toko. No member yang kebetulan sama diberi nomor baru.'
          : 'Tiap toko kembali hanya melihat pelanggan yang didaftarkan di toko itu. Hutang yang sudah ada tidak berubah.',
      ya: gabung ? 'Ya, Gabungkan' : 'Ya, Pisahkan',
    );
    if (!ok || !mounted) return;
    try {
      final d =
          await _api.put('/kelola-toko/regional/${t.kelompokId}', {'pelanggan_gabung': gabung}) as Map<String, dynamic>;
      if (!mounted) return;
      final baru = (d['no_member_baru'] as num?)?.toInt() ?? 0;
      tampilkanInfo(
          context,
          gabung
              ? 'Daftar pelanggan ${t.kelompokNama} digabung${baru > 0 ? ' · $baru no member diganti karena sama' : ''}'
              : 'Daftar pelanggan ${t.kelompokNama} dipisah per toko');
      _muat();
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final jumlahPusat = _toko.where((t) => t.pusat).length;
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PageHeader(
            title: 'Kelola Toko',
            badge: '$jumlahPusat pusat · ${_toko.length - jumlahPusat} cabang',
            action: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                OutlinedButton.icon(
                  onPressed: jumlahPusat == 0 ? null : () => _form(tipe: 'cabang'),
                  icon: const Icon(Icons.add_business_outlined, size: 18),
                  label: const Text('Tambah Cabang'),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  onPressed: () => _form(),
                  icon: const Icon(Icons.storefront, size: 18),
                  label: const Text('Tambah Pusat'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'Pusat memegang katalog produk untuk dirinya dan cabangnya. Tiap toko punya stok, transaksi, dan kas sendiri. '
            'Siapa yang boleh membuka toko mana diatur di Setting Daftar Akun. '
            'Daftar Pelanggan: Pisah = tiap toko punya pelanggan sendiri; Gabung = pusat & cabang satu regional '
            'berbagi pelanggan.',
            style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
          ),
          const SizedBox(height: 16),
          Expanded(
            child: Panel(
              child: _error != null
                  ? Center(child: TextButton(onPressed: _muat, child: Text('$_error  ·  Coba lagi')))
                  : _loading && _toko.isEmpty
                      ? const Center(child: CircularProgressIndicator())
                      : AppTable<TokoKelola>(
                          kolom: const [
                            Kolom('Toko', flex: 4),
                            Kolom('Regional', flex: 3),
                            Kolom('Daftar Pelanggan', flex: 3),
                            Kolom('Alamat / Telp', flex: 4),
                            Kolom('Akun', flex: 1, align: TextAlign.center),
                            Kolom('Aktif', flex: 1, align: TextAlign.center),
                            Kolom('Aksi', flex: 3, align: TextAlign.center),
                          ],
                          rows: _toko,
                          kosong: 'Belum ada toko',
                          warnaBaris: (t) => t.aktif ? null : const Color(0xFFF8FAFC),
                          sel: (t, _) => [
                            Padding(
                              padding: EdgeInsets.only(left: t.pusat ? 0 : 22),
                              child: Row(
                                children: [
                                  Icon(t.pusat ? Icons.storefront : Icons.subdirectory_arrow_right,
                                      size: 17, color: t.aktif ? AppColors.accent : AppColors.textMuted),
                                  const SizedBox(width: 8),
                                  Flexible(
                                    child: Text(t.nama,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                            fontWeight: FontWeight.w700,
                                            color: t.aktif ? AppColors.textPrimary : AppColors.textMuted)),
                                  ),
                                  const SizedBox(width: 6),
                                  _Label(t.pusat ? 'Pusat' : 'Cabang', pusat: t.pusat),
                                  if (t.tokoIni) ...[
                                    const SizedBox(width: 6),
                                    const Text('(dibuka)', style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
                                  ],
                                ],
                              ),
                            ),
                            Sel(t.kelompokNama),
                            if (t.pusat && t.kelompokId.isNotEmpty)
                              Align(
                                alignment: Alignment.centerLeft,
                                child: SegmentedButton<bool>(
                                  showSelectedIcon: false,
                                  style: const ButtonStyle(visualDensity: VisualDensity.compact),
                                  segments: const [
                                    ButtonSegment(value: false, label: Text('Pisah')),
                                    ButtonSegment(value: true, label: Text('Gabung')),
                                  ],
                                  selected: {t.pelangganGabung},
                                  onSelectionChanged: (s) => _pelanggan(t, s.first),
                                ),
                              )
                            else
                              Sel(
                                  t.pusat
                                      ? '-'
                                      : (t.pelangganGabung ? 'Gabung (ikut regional)' : 'Pisah (ikut regional)'),
                                  warna: AppColors.textMuted),
                            Sel([t.alamat, t.telp].where((x) => x.isNotEmpty).join(' · ')),
                            Sel('${t.jumlahAkun}'),
                            Center(
                              child: Switch(
                                value: t.aktif,
                                onChanged: t.tokoIni ? null : (v) => _aktif(t, v),
                              ),
                            ),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                if (t.pusat)
                                  TextButton.icon(
                                    onPressed: t.aktif ? () => _form(tipe: 'cabang', pusatId: t.id) : null,
                                    icon: const Icon(Icons.add, size: 16),
                                    label: const Text('Cabang'),
                                  ),
                                TombolAksi(
                                  onEdit: () => _form(toko: t),
                                  // Toko yang sedang dibuka tidak bisa dihapus.
                                  onHapus: t.tokoIni ? null : () => _hapus(t),
                                  kecil: true,
                                ),
                              ],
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

class _Label extends StatelessWidget {
  final String teks;
  final bool pusat;

  const _Label(this.teks, {required this.pusat});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        decoration: BoxDecoration(
            color: pusat ? AppColors.accentLight : const Color(0xFFF1F5F9), borderRadius: BorderRadius.circular(4)),
        child: Text(teks,
            style: TextStyle(
                fontSize: 11, fontWeight: FontWeight.w700, color: pusat ? AppColors.accent : AppColors.textSecondary)),
      );
}

/// Tambah pusat / tambah cabang / edit toko.
class _DialogToko extends StatefulWidget {
  final ApiService api;
  final TokoKelola? toko;
  final String tipe;
  final String? pusatId;
  final List<TokoKelola> daftar;

  const _DialogToko({required this.api, this.toko, required this.tipe, this.pusatId, required this.daftar});

  @override
  State<_DialogToko> createState() => _DialogTokoState();
}

class _DialogTokoState extends State<_DialogToko> {
  late final _nama = TextEditingController(text: widget.toko?.nama);
  late final _alamat = TextEditingController(text: widget.toko?.alamat);
  late final _telp = TextEditingController(text: widget.toko?.telp);
  final _regional = TextEditingController();
  late String? _pusat = widget.pusatId ?? _daftarPusat.firstOrNull?.id;
  bool _loading = false;
  String? _pesan;

  bool get _edit => widget.toko != null;
  bool get _cabang => !_edit && widget.tipe == 'cabang';
  List<TokoKelola> get _daftarPusat => [
        for (final t in widget.daftar)
          if (t.pusat && t.aktif) t
      ];

  @override
  void dispose() {
    for (final c in [_nama, _alamat, _telp, _regional]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _simpan() async {
    if (_nama.text.trim().isEmpty) return setState(() => _pesan = 'Nama toko wajib diisi');
    if (_cabang && _pusat == null) return setState(() => _pesan = 'Pilih toko pusat');
    setState(() {
      _loading = true;
      _pesan = null;
    });
    try {
      final body = {'nama': _nama.text.trim(), 'alamat': _alamat.text.trim(), 'telp': _telp.text.trim()};
      final d = _edit
          ? await widget.api.put('/kelola-toko/${widget.toko!.id}', {...body, 'aktif': widget.toko!.aktif})
          : await widget.api.post('/kelola-toko', {
              ...body,
              'tipe': widget.tipe,
              if (_cabang) 'pusat_id': _pusat,
              if (!_cabang) 'regional': _regional.text.trim(),
            });
      if (mounted) Navigator.pop(context, d);
    } on ApiException catch (e) {
      if (mounted) setState(() => _pesan = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final judul = _edit ? 'Edit ${widget.toko!.nama}' : (_cabang ? 'Tambah Cabang' : 'Tambah Toko Pusat');
    return FormDialog(
      judul: judul,
      labelAksi: _edit ? 'Simpan' : 'Tambah',
      loading: _loading,
      onAksi: _simpan,
      lebar: 540,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_pesan != null)
            Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: AppColors.errorLight, borderRadius: BorderRadius.circular(8)),
              child: Text(_pesan!, style: const TextStyle(color: AppColors.error, fontSize: 13)),
            ),
          if (_cabang)
            FieldBaris(
              label: 'Cabang dari',
              child: DropdownButtonFormField<String>(
                initialValue: _pusat,
                isExpanded: true,
                items: [
                  for (final p in _daftarPusat)
                    DropdownMenuItem(
                        value: p.id, child: Text('${p.nama}  ·  ${p.kelompokNama}', overflow: TextOverflow.ellipsis)),
                ],
                onChanged: (v) => setState(() => _pusat = v),
              ),
            ),
          FieldBaris(label: 'Nama toko', child: TextField(controller: _nama, autofocus: true)),
          if (!_edit && !_cabang)
            FieldBaris(
              label: 'Nama regional',
              child: TextField(
                controller: _regional,
                decoration: const InputDecoration(hintText: 'Kosongkan = "Regional <nama toko>"'),
              ),
            ),
          FieldBaris(label: 'Alamat', child: TextField(controller: _alamat)),
          FieldBaris(label: 'Telepon', child: TextField(controller: _telp, onSubmitted: (_) => _simpan())),
          if (!_edit)
            Text(
              _cabang
                  ? 'Cabang memakai katalog produk pusatnya. Stok awal kosong; isi lewat Antar Toko atau Order Produk.'
                  : 'Pusat baru memulai katalog produknya sendiri (kosong) dan bisa punya cabang.',
              style: const TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
            ),
        ],
      ),
    );
  }
}
