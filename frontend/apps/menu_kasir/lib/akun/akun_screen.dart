import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/auth_provider.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/app_table.dart';
import '../widgets/dialogs.dart';
import '../widgets/page_header.dart';
import 'dialog_akses.dart';

class Akun {
  final String id;
  final String nama;
  final String username;
  final String role;
  final bool aktif;
  final String dibuat;
  final bool saya;
  final bool pemilik;

  /// Toko asal akun & semua toko yang boleh dibuka.
  final String tokoAsal;
  final String aksesToko;

  /// Peran template di toko yang sedang dibuka ('khusus' kalau panelnya diubah manual; kosong = tidak punya akses).
  final String peranDiSini;

  const Akun({
    required this.id,
    required this.nama,
    required this.username,
    required this.role,
    required this.aktif,
    required this.dibuat,
    required this.saya,
    this.pemilik = false,
    this.tokoAsal = '',
    this.aksesToko = '',
    this.peranDiSini = '',
  });

  factory Akun.fromJson(Map<String, dynamic> j) => Akun(
        id: j['id'] as String,
        nama: j['nama'] as String,
        username: j['username'] as String,
        role: j['role'] as String,
        aktif: j['aktif'] as bool,
        dibuat: j['dibuat'] as String? ?? '',
        saya: j['saya'] as bool? ?? false,
        pemilik: j['pemilik'] as bool? ?? false,
        tokoAsal: j['toko_asal'] as String? ?? '',
        aksesToko: j['akses_toko'] as String? ?? '',
        peranDiSini: j['peran_di_sini'] as String? ?? '',
      );
}

/// Peran = aplikasi yang boleh dibuka. Keterangannya ditampilkan supaya admin paham akibat pilihannya.
const _peran = [
  (
    'admin',
    'Admin',
    'Semua panel di toko ini: katalog, transaksi, order, laporan, akun, juga aplikasi Kasir & Penjualan.'
  ),
  ('kasir', 'Kasir', 'Panel Kasir: menerima nota, pembayaran, batal nota, pengeluaran.'),
  ('penjualan', 'Penjualan', 'Panel Penjualan: cari barang, susun keranjang, kirim ke kasir, bayar bon.'),
];

class AkunScreen extends ConsumerStatefulWidget {
  const AkunScreen({super.key});

  @override
  ConsumerState<AkunScreen> createState() => _AkunScreenState();
}

class _AkunScreenState extends ConsumerState<AkunScreen> {
  List<Akun> _akun = const [];
  bool _loading = true;
  Object? _error;

  /// Pemilik: tampilkan akun semua toko, bukan hanya toko yang sedang dibuka.
  bool _semua = false;

  ApiService get _api => ref.read(apiServiceProvider);

  Future<void> _akses(Akun a) async {
    if (await dialogAturAkses(context, akunId: a.id, nama: a.nama)) {
      _muat();
      if (mounted) tampilkanInfo(context, 'Akses ${a.nama} disimpan');
    }
  }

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
      final d = (await _api.get('/akun', query: {if (_semua) 'semua': '1'}) as List).cast<Map<String, dynamic>>();
      if (mounted) setState(() => _akun = d.map(Akun.fromJson).toList());
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _form([Akun? a]) async {
    final ok = await showDialog<bool>(
        context: context, barrierDismissible: false, builder: (_) => _DialogAkun(api: _api, akun: a));
    if (ok == true) {
      _muat();
      if (mounted) tampilkanInfo(context, a == null ? 'Akun ditambahkan' : 'Akun disimpan');
    }
  }

  Future<void> _hapus(Akun a) async {
    if (!await konfirmasiHapus(context,
        judul: 'Hapus akun ${a.nama}?', pesan: 'Akun tidak bisa login lagi. Riwayat transaksinya tetap tersimpan.')) {
      return;
    }
    try {
      await _api.delete('/akun/${a.id}');
      if (!mounted) return;
      tampilkanInfo(context, 'Akun dihapus');
      _muat();
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PageHeader(
            title: 'Setting Daftar Akun',
            badge: '${_akun.length} akun',
            action: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (ref.watch(authProvider).user?.pemilik ?? false) ...[
                  FilterChip(
                    label: const Text('Semua toko'),
                    selected: _semua,
                    onSelected: (v) {
                      setState(() => _semua = v);
                      _muat();
                    },
                  ),
                  const SizedBox(width: 8),
                ],
                OutlinedButton.icon(
                  onPressed: () => showDialog<void>(context: context, builder: (_) => _DialogPassword(api: _api)),
                  icon: const Icon(Icons.key_outlined, size: 18),
                  label: const Text('Ganti Password Saya'),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  onPressed: () => _form(),
                  icon: const Icon(Icons.person_add_alt_1_outlined, size: 18),
                  label: const Text('Tambah Akun'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          const _InfoPeran(),
          const SizedBox(height: 16),
          Expanded(
            child: Panel(
              child: _error != null
                  ? Center(child: TextButton(onPressed: _muat, child: Text('$_error  ·  Coba lagi')))
                  : _loading && _akun.isEmpty
                      ? const Center(child: CircularProgressIndicator())
                      : AppTable<Akun>(
                          kolom: const [
                            Kolom('Nama', flex: 3),
                            Kolom('Username', flex: 3),
                            Kolom('Peran', flex: 2),
                            Kolom('Akses Toko', flex: 4),
                            Kolom('Status', flex: 2),
                            Kolom('Aksi', flex: 3, align: TextAlign.center),
                          ],
                          rows: _akun,
                          kosong: 'Belum ada akun',
                          sel: (a, _) => [
                            Row(
                              children: [
                                Flexible(child: Sel(a.nama, tebal: true)),
                                if (a.saya) ...[
                                  const SizedBox(width: 6),
                                  const Text('(Anda)', style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
                                ],
                              ],
                            ),
                            Sel(a.username),
                            Align(
                              alignment: Alignment.centerLeft,
                              child:
                                  _BadgePeran(a.pemilik ? 'pemilik' : (a.peranDiSini.isEmpty ? a.role : a.peranDiSini)),
                            ),
                            Sel(a.pemilik ? 'Semua toko' : (a.aksesToko.isEmpty ? 'Tidak ada akses' : a.aksesToko)),
                            Align(
                              alignment: Alignment.centerLeft,
                              child: Text(a.aktif ? 'Aktif' : 'Nonaktif',
                                  style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                      color: a.aktif ? AppColors.success : AppColors.textMuted)),
                            ),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                TextButton.icon(
                                  onPressed: a.pemilik || a.saya ? null : () => _akses(a),
                                  icon: const Icon(Icons.admin_panel_settings_outlined, size: 16),
                                  label: const Text('Akses'),
                                ),
                                TombolAksi(
                                    onEdit: () => _form(a),
                                    onHapus: a.saya || a.pemilik ? null : () => _hapus(a),
                                    kecil: true),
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

class _InfoPeran extends StatelessWidget {
  const _InfoPeran();

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        for (final (i, p) in _peran.indexed) ...[
          if (i > 0) const SizedBox(width: 12),
          Expanded(
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppColors.border),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _BadgePeran(p.$1),
                  const SizedBox(width: 10),
                  Expanded(child: Text(p.$3, style: const TextStyle(fontSize: 12.5, color: AppColors.textSecondary))),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _BadgePeran extends StatelessWidget {
  final String role;

  const _BadgePeran(this.role);

  @override
  Widget build(BuildContext context) {
    final (fg, bg) = switch (role) {
      'pemilik' => (const Color(0xFF7C2D12), const Color(0xFFFFEDD5)),
      'khusus' => (const Color(0xFF6D28D9), const Color(0xFFEDE9FE)),
      'admin' => (const Color(0xFF1D4ED8), const Color(0xFFDBEAFE)),
      'kasir' => (const Color(0xFF15803D), const Color(0xFFDCFCE7)),
      _ => (const Color(0xFFB45309), AppColors.warningLight),
    };
    final label = switch (role) {
      'pemilik' => 'Pemilik',
      'khusus' => 'Khusus',
      _ => _peran.firstWhere((p) => p.$1 == role, orElse: () => (role, role, '')).$2,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(4)),
      child: Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: fg)),
    );
  }
}

class _DialogAkun extends StatefulWidget {
  final ApiService api;
  final Akun? akun;

  const _DialogAkun({required this.api, this.akun});

  @override
  State<_DialogAkun> createState() => _DialogAkunState();
}

class _DialogAkunState extends State<_DialogAkun> {
  late final _nama = TextEditingController(text: widget.akun?.nama);
  late final _username = TextEditingController(text: widget.akun?.username);
  final _password = TextEditingController();
  late String _role = widget.akun?.role ?? 'kasir';
  late bool _aktif = widget.akun?.aktif ?? true;
  bool _lihat = false;
  bool _loading = false;
  String? _pesan;

  bool get _baru => widget.akun == null;
  bool get _saya => widget.akun?.saya ?? false;

  @override
  void dispose() {
    for (final c in [_nama, _username, _password]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _simpan() async {
    final nama = _nama.text.trim(), username = _username.text.trim(), pwd = _password.text;
    String? cek;
    if (nama.isEmpty || username.isEmpty) {
      cek = 'Nama dan username wajib diisi';
    } else if (username.contains(' ')) {
      cek = 'Username tidak boleh berisi spasi';
    } else if (_baru && pwd.length < 6 || !_baru && pwd.isNotEmpty && pwd.length < 6) {
      cek = 'Password minimal 6 karakter';
    }
    if (cek != null) return setState(() => _pesan = cek);

    setState(() {
      _loading = true;
      _pesan = null;
    });
    final body = {
      'nama': nama,
      'username': username,
      'role': _role,
      'aktif': _aktif,
      if (pwd.isNotEmpty) 'password': pwd
    };
    try {
      _baru ? await widget.api.post('/akun', body) : await widget.api.put('/akun/${widget.akun!.id}', body);
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _pesan = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return FormDialog(
      judul: _baru ? 'Tambah Akun' : 'Edit Akun ${widget.akun!.nama}',
      labelAksi: _baru ? 'Tambah' : 'Simpan',
      loading: _loading,
      onAksi: _simpan,
      lebar: 560,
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
          FieldBaris(label: 'Nama', child: TextField(controller: _nama, autofocus: true)),
          FieldBaris(label: 'Username', child: TextField(controller: _username)),
          FieldBaris(
            label: 'Password',
            child: TextField(
              controller: _password,
              obscureText: !_lihat,
              onSubmitted: (_) => _simpan(),
              decoration: InputDecoration(
                hintText: _baru ? 'Minimal 6 karakter' : 'Kosongkan kalau tidak diganti',
                suffixIcon: IconButton(
                  icon: Icon(_lihat ? Icons.visibility_off_outlined : Icons.visibility_outlined, size: 18),
                  onPressed: () => setState(() => _lihat = !_lihat),
                ),
              ),
            ),
          ),
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Text('Peran (template panel di toko ini; bisa diubah lagi lewat tombol Akses)',
                style: TextStyle(fontSize: 13.5, color: AppColors.textSecondary)),
          ),
          RadioGroup<String>(
            groupValue: _role,
            onChanged: (v) => setState(() => _role = v!),
            child: Column(
              children: [
                for (final p in _peran)
                  RadioListTile<String>(
                    value: p.$1,
                    // Admin tidak bisa menurunkan perannya sendiri (dicek juga di server).
                    enabled: !(_saya && p.$1 != 'admin'),
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(p.$2, style: const TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: Text(p.$3, style: const TextStyle(fontSize: 12)),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 4),
          SwitchListTile(
            value: _aktif,
            onChanged: _saya ? null : (v) => setState(() => _aktif = v),
            contentPadding: EdgeInsets.zero,
            title: const Text('Akun aktif'),
            subtitle: const Text('Akun nonaktif langsung tidak bisa dipakai, termasuk yang sedang login.',
                style: TextStyle(fontSize: 12)),
          ),
        ],
      ),
    );
  }
}

class _DialogPassword extends StatefulWidget {
  final ApiService api;

  const _DialogPassword({required this.api});

  @override
  State<_DialogPassword> createState() => _DialogPasswordState();
}

class _DialogPasswordState extends State<_DialogPassword> {
  final _lama = TextEditingController();
  final _baru = TextEditingController();
  final _ulang = TextEditingController();
  bool _loading = false;
  String? _pesan;

  @override
  void dispose() {
    for (final c in [_lama, _baru, _ulang]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _simpan() async {
    if (_baru.text.length < 6) return setState(() => _pesan = 'Password baru minimal 6 karakter');
    if (_baru.text != _ulang.text) return setState(() => _pesan = 'Ulangi password baru tidak sama');
    setState(() {
      _loading = true;
      _pesan = null;
    });
    try {
      await widget.api.gantiPassword(_lama.text, _baru.text);
      if (!mounted) return;
      Navigator.pop(context);
      tampilkanInfo(context, 'Password diganti');
    } on ApiException catch (e) {
      if (mounted) setState(() => _pesan = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget field(TextEditingController c, String label, {bool fokus = false}) => FieldBaris(
          label: label,
          lebarLabel: 150,
          child: TextField(controller: c, obscureText: true, autofocus: fokus, onSubmitted: (_) => _simpan()),
        );
    return FormDialog(
      judul: 'Ganti Password Saya',
      loading: _loading,
      onAksi: _simpan,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_pesan != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(_pesan!, style: const TextStyle(color: AppColors.error, fontSize: 13)),
            ),
          field(_lama, 'Password lama', fokus: true),
          field(_baru, 'Password baru'),
          field(_ulang, 'Ulangi password baru'),
        ],
      ),
    );
  }
}
