import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/auth_provider.dart';
import '../theme/app_theme.dart';
import '../widgets/dialogs.dart';
import 'pengaturan_toko.dart';

class TokoKelompok {
  final String id;
  final String kode;
  final String nama;
  final String? alamat;
  final String? telp;
  final String tipe;
  final int jumlahAkun;
  final bool tokoIni;

  const TokoKelompok({
    required this.id,
    required this.kode,
    required this.nama,
    this.alamat,
    this.telp,
    required this.tipe,
    required this.jumlahAkun,
    required this.tokoIni,
  });

  bool get pusat => tipe == 'pusat';

  factory TokoKelompok.fromJson(Map<String, dynamic> j) => TokoKelompok(
        id: j['id'] as String,
        kode: j['kode'] as String? ?? '',
        nama: j['nama'] as String,
        alamat: j['alamat'] as String?,
        telp: j['telp'] as String?,
        tipe: j['tipe'] as String? ?? 'pusat',
        jumlahAkun: (j['jumlah_akun'] as num?)?.toInt() ?? 0,
        tokoIni: j['toko_ini'] as bool? ?? false,
      );
}

/// Pengaturan Umum → Kelompokan toko: satu pusat + cabang-cabang di server yang sama.
/// Katalog dipakai bersama; stok, transaksi, dan akun milik masing-masing toko.
/// Hanya admin toko pusat yang bisa menambah atau mengubah cabang.
class KartuKelompokToko extends ConsumerStatefulWidget {
  const KartuKelompokToko({super.key});

  @override
  ConsumerState<KartuKelompokToko> createState() => _KartuKelompokTokoState();
}

class _KartuKelompokTokoState extends ConsumerState<KartuKelompokToko> {
  String _nama = '';
  bool _bisaAtur = false;
  List<TokoKelompok> _toko = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _muat();
  }

  void _isi(Map<String, dynamic> d) {
    _nama = d['nama'] as String? ?? '';
    _bisaAtur = d['bisa_atur'] as bool? ?? false;
    _toko = [for (final t in (d['toko'] as List? ?? const [])) TokoKelompok.fromJson(t as Map<String, dynamic>)];
    _loading = false;
  }

  Future<void> _muat() async {
    try {
      final d = await ref.read(apiServiceProvider).get('/kelompok-toko') as Map<String, dynamic>;
      if (mounted) setState(() => _isi(d));
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      tampilkanError(context, e);
    }
  }

  Future<void> _ubahNama() async {
    final baru = await showDialog<String>(context: context, builder: (_) => _DialogNamaKelompok(awal: _nama));
    if (baru == null || baru == _nama) return;
    try {
      final d = await ref.read(apiServiceProvider).put('/kelompok-toko', {'nama': baru}) as Map<String, dynamic>;
      if (mounted) setState(() => _isi(d));
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    }
  }

  Future<void> _formCabang([TokoKelompok? toko]) async {
    final d = await showDialog<Map<String, dynamic>>(context: context, builder: (_) => _DialogCabang(toko: toko));
    if (d == null || !mounted) return;
    setState(() => _isi(d));
    tampilkanInfo(context, toko == null ? 'Cabang ditambahkan. Admin cabang bisa login dengan akun yang baru dibuat' : 'Data toko disimpan');
  }

  @override
  Widget build(BuildContext context) {
    return KartuPengaturan(
      ikon: Icons.store_mall_directory_outlined,
      judul: 'Kelompok toko',
      keterangan: _bisaAtur
          ? 'Cabang memakai katalog produk dari toko ini. Stok, transaksi, dan akun tetap milik masing-masing toko. '
              'Order Produk di pusat menghitung stok gabungan semua toko dalam kelompok'
          : 'Toko ini cabang. Katalog produk mengikuti toko pusat, dan kelompok hanya bisa diatur dari pusat',
      child: _loading
          ? const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Text(_nama, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                    const SizedBox(width: 8),
                    Text('${_toko.length} toko', style: const TextStyle(fontSize: 13, color: AppColors.textMuted)),
                    const Spacer(),
                    if (_bisaAtur) ...[
                      TextButton(onPressed: _ubahNama, child: const Text('Ganti nama')),
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        onPressed: () => _formCabang(),
                        icon: const Icon(Icons.add, size: 18),
                        label: const Text('Tambah cabang'),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 12),
                Container(
                  decoration: BoxDecoration(
                    border: Border.all(color: AppColors.border),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Column(
                    children: [
                      for (var i = 0; i < _toko.length; i++) ...[
                        if (i > 0) const Divider(height: 1, color: AppColors.border),
                        _BarisToko(
                          toko: _toko[i],
                          onUbah: _bisaAtur && !_toko[i].pusat ? () => _formCabang(_toko[i]) : null,
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}

class _BarisToko extends StatelessWidget {
  final TokoKelompok toko;
  final VoidCallback? onUbah;

  const _BarisToko({required this.toko, this.onUbah});

  @override
  Widget build(BuildContext context) {
    final detail = [
      if (toko.alamat != null) toko.alamat!,
      if (toko.telp != null) toko.telp!,
      '${toko.jumlahAkun} akun',
    ].join('  ·  ');
    return SizedBox(
      height: 56,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            SizedBox(
              width: 64,
              child: Text(
                toko.pusat ? 'Pusat' : 'Cabang',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: toko.pusat ? FontWeight.w600 : FontWeight.w400,
                  color: toko.pusat ? AppColors.textPrimary : AppColors.textSecondary,
                ),
              ),
            ),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text.rich(
                    TextSpan(children: [
                      TextSpan(text: toko.nama, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
                      if (toko.tokoIni)
                        const TextSpan(text: '  toko ini', style: TextStyle(fontSize: 12, color: AppColors.accent)),
                    ]),
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 2),
                  Text(detail,
                      overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
                ],
              ),
            ),
            Text(toko.kode, style: const TextStyle(fontSize: 12, fontFamily: 'Consolas', color: AppColors.textMuted)),
            const SizedBox(width: 8),
            SizedBox(
              width: 40,
              child: onUbah == null
                  ? null
                  : IconButton(
                      tooltip: 'Ubah data cabang',
                      onPressed: onUbah,
                      icon: const Icon(Icons.edit_outlined, size: 18, color: AppColors.textSecondary),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DialogNamaKelompok extends StatefulWidget {
  final String awal;

  const _DialogNamaKelompok({required this.awal});

  @override
  State<_DialogNamaKelompok> createState() => _DialogNamaKelompokState();
}

class _DialogNamaKelompokState extends State<_DialogNamaKelompok> {
  late final _ctrl = TextEditingController(text: widget.awal);

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _simpan() {
    final v = _ctrl.text.trim();
    if (v.isNotEmpty) Navigator.pop(context, v);
  }

  @override
  Widget build(BuildContext context) {
    return FormDialog(
      judul: 'Nama kelompok toko',
      onAksi: _simpan,
      child: FieldBaris(
        label: 'Nama',
        child: TextField(
          controller: _ctrl,
          autofocus: true,
          onSubmitted: (_) => _simpan(),
          decoration: const InputDecoration(isDense: true, hintText: 'Regional A'),
        ),
      ),
    );
  }
}

/// Tambah cabang (sekaligus akun admin pertamanya) atau ubah nama/alamat/telp cabang.
class _DialogCabang extends ConsumerStatefulWidget {
  final TokoKelompok? toko;

  const _DialogCabang({this.toko});

  @override
  ConsumerState<_DialogCabang> createState() => _DialogCabangState();
}

class _DialogCabangState extends ConsumerState<_DialogCabang> {
  late final _nama = TextEditingController(text: widget.toko?.nama);
  late final _alamat = TextEditingController(text: widget.toko?.alamat);
  late final _telp = TextEditingController(text: widget.toko?.telp);
  final _adminNama = TextEditingController();
  final _adminUser = TextEditingController();
  final _adminPass = TextEditingController();
  bool _loading = false;

  bool get _baru => widget.toko == null;

  @override
  void dispose() {
    for (final c in [_nama, _alamat, _telp, _adminNama, _adminUser, _adminPass]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _simpan() async {
    setState(() => _loading = true);
    final body = {
      'nama': _nama.text.trim(),
      'alamat': _alamat.text.trim(),
      'telp': _telp.text.trim(),
      if (_baru)
        'admin': {
          'nama': _adminNama.text.trim(),
          'username': _adminUser.text.trim(),
          'password': _adminPass.text,
        },
    };
    try {
      final api = ref.read(apiServiceProvider);
      final d = _baru
          ? await api.post('/kelompok-toko/cabang', body)
          : await api.put('/kelompok-toko/cabang/${widget.toko!.id}', body);
      if (mounted) Navigator.pop(context, d as Map<String, dynamic>);
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      tampilkanError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    return FormDialog(
      judul: _baru ? 'Tambah cabang' : 'Ubah cabang',
      labelAksi: _baru ? 'Tambah' : 'Simpan',
      loading: _loading,
      onAksi: _simpan,
      lebar: 500,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FieldBaris(
            label: 'Nama toko',
            child: TextField(
              controller: _nama,
              autofocus: true,
              decoration: const InputDecoration(isDense: true, hintText: 'Mesuji'),
            ),
          ),
          FieldBaris(label: 'Alamat', child: TextField(controller: _alamat, decoration: const InputDecoration(isDense: true))),
          FieldBaris(label: 'Nomor telepon', child: TextField(controller: _telp, decoration: const InputDecoration(isDense: true))),
          if (_baru) ...[
            const Padding(
              padding: EdgeInsets.only(top: 8, bottom: 4),
              child: Text('Akun admin cabang', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
            ),
            const Padding(
              padding: EdgeInsets.only(bottom: 12),
              child: Text(
                'Dipakai login di komputer cabang. Admin cabang bisa membuat akun kasir dan penjualan sendiri',
                style: TextStyle(fontSize: 12.5, color: AppColors.textMuted),
              ),
            ),
            FieldBaris(label: 'Nama', child: TextField(controller: _adminNama, decoration: const InputDecoration(isDense: true))),
            FieldBaris(
              label: 'Username',
              child: TextField(controller: _adminUser, decoration: const InputDecoration(isDense: true)),
            ),
            FieldBaris(
              label: 'Password',
              child: TextField(
                controller: _adminPass,
                obscureText: true,
                onSubmitted: (_) => _simpan(),
                decoration: const InputDecoration(isDense: true, hintText: 'Minimal 6 karakter'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
