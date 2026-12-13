import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/auth_provider.dart';
import '../services/api_service.dart';
import '../tampilan/barcode_strip.dart';
import '../theme/app_theme.dart';

/// Login tiap stasiun (Admin / Kasir / Penjualan). Kiri: nama stasiun dan label barcode
/// seperti yang dicetak app; kanan: form masuk.
class LoginScreen extends ConsumerStatefulWidget {
  final String subjudul;

  const LoginScreen({super.key, this.subjudul = 'Menu Utama'});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  final _passwordFocus = FocusNode();
  bool _obscurePassword = true;
  String? _kosong;

  @override
  Widget build(BuildContext context) {
    final authState = ref.watch(authProvider);
    final pesan = _kosong ?? authState.error;

    return Scaffold(
      backgroundColor: AppColors.bg,
      body: LayoutBuilder(
        builder: (context, c) {
          final panel = c.maxWidth >= 880;
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (panel)
                SizedBox(width: (c.maxWidth * 0.44).clamp(400, 640), child: _PanelStasiun(subjudul: widget.subjudul)),
              Expanded(
                child: Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(32),
                    child: SizedBox(
                      width: authState.pilihanToko != null ? 420 : 360,
                      child: authState.pilihanToko != null ? _pilihToko(authState) : _form(authState, pesan),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _form(AuthState authState, String? pesan) {
    final app = ApiService.aplikasi;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('Masuk', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w600, color: AppColors.textPrimary)),
        const SizedBox(height: 4),
        Text('Pakai akun yang punya akses ${app.label}',
            style: const TextStyle(fontSize: 14, color: AppColors.textSecondary)),
        const SizedBox(height: 32),
        TextField(
          controller: _usernameController,
          autofocus: true,
          textInputAction: TextInputAction.next,
          onChanged: (_) => _bersihkanPesan(),
          onSubmitted: (_) => _passwordFocus.requestFocus(),
          decoration: const InputDecoration(
            labelText: 'Username',
            prefixIcon: Icon(Icons.person_outline, size: 18),
          ),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _passwordController,
          focusNode: _passwordFocus,
          obscureText: _obscurePassword,
          onChanged: (_) => _bersihkanPesan(),
          onSubmitted: (_) => _handleLogin(),
          decoration: InputDecoration(
            labelText: 'Password',
            prefixIcon: const Icon(Icons.lock_outline, size: 18),
            suffixIcon: IconButton(
              tooltip: _obscurePassword ? 'Tampilkan password' : 'Sembunyikan password',
              icon: Icon(_obscurePassword ? Icons.visibility_off_outlined : Icons.visibility_outlined, size: 18),
              onPressed: () => setState(() => _obscurePassword = !_obscurePassword),
            ),
          ),
        ),
        if (pesan != null) ...[
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: AppColors.errorLight,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.error_outline, size: 18, color: AppColors.error),
                const SizedBox(width: 8),
                Expanded(child: Text(pesan, style: const TextStyle(fontSize: 13, color: Color(0xFF991B1B)))),
              ],
            ),
          ),
        ],
        const SizedBox(height: 24),
        SizedBox(
          height: 44,
          child: FilledButton(
            onPressed: authState.isLoading ? null : _handleLogin,
            child: authState.isLoading
                ? const SizedBox(
                    height: 18, width: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : const Text('Masuk', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
          ),
        ),
        const SizedBox(height: 32),
        const Divider(height: 1, color: AppColors.border),
        const SizedBox(height: 12),
        Row(
          children: [
            const Icon(Icons.dns_outlined, size: 16, color: AppColors.textMuted),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Server ${ApiService.server}',
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 13, color: AppColors.textSecondary, fontFeatures: [FontFeature.tabularFigures()]),
              ),
            ),
            TextButton(onPressed: _aturServer, child: const Text('Ubah')),
          ],
        ),
        Row(
          children: [
            const Icon(Icons.wifi_off_outlined, size: 16, color: AppColors.textMuted),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                ApiService.adaCadangan ? 'Cadangan offline ${ApiService.cadangan}' : 'Cadangan offline belum diatur',
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13, color: AppColors.textSecondary),
              ),
            ),
            TextButton(onPressed: _aturCadangan, child: const Text('Atur')),
          ],
        ),
      ],
    );
  }

  /// Akun dengan beberapa toko: pilih toko yang dibuka di komputer ini (diingat untuk login berikutnya).
  Widget _pilihToko(AuthState authState) {
    final daftar = authState.pilihanToko!;
    final kelompok = <String, List<TokoAkses>>{};
    for (final t in daftar) {
      kelompok.putIfAbsent(t.kelompokNama, () => []).add(t);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('Pilih Toko',
            style: TextStyle(fontSize: 24, fontWeight: FontWeight.w600, color: AppColors.textPrimary)),
        const SizedBox(height: 4),
        const Text('Toko yang dibuka di komputer ini. Bisa dipindah kapan saja dari bar atas.',
            style: TextStyle(fontSize: 14, color: AppColors.textSecondary)),
        const SizedBox(height: 20),
        if (authState.error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(authState.error!, style: const TextStyle(color: AppColors.error, fontSize: 13)),
          ),
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 420),
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final e in kelompok.entries) ...[
                Padding(
                  padding: const EdgeInsets.only(top: 8, bottom: 6),
                  child: Text(e.key.isEmpty ? 'Toko' : e.key,
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.textMuted)),
                ),
                for (final t in e.value)
                  Padding(
                    padding: EdgeInsets.only(bottom: 6, left: t.pusat ? 0 : 18),
                    child: Material(
                      color: AppColors.surface,
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10), side: const BorderSide(color: AppColors.border)),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: authState.isLoading ? null : () => ref.read(authProvider.notifier).pilihToko(t),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                          child: Row(
                            children: [
                              Icon(t.pusat ? Icons.storefront : Icons.store_outlined,
                                  size: 20, color: AppColors.accent),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(t.aktif ? t.nama : '${t.nama}  (nonaktif)',
                                    style: TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w600,
                                        color: t.aktif ? AppColors.textPrimary : AppColors.textMuted)),
                              ),
                              Text(t.pusat ? 'Pusat' : 'Cabang',
                                  style: const TextStyle(fontSize: 12, color: AppColors.textSecondary)),
                              const SizedBox(width: 8),
                              const Icon(Icons.chevron_right, size: 18, color: AppColors.textMuted),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (authState.isLoading) const LinearProgressIndicator(),
        TextButton(
          onPressed: authState.isLoading ? null : () => ref.read(authProvider.notifier).logout(),
          child: const Text('Kembali ke login'),
        ),
      ],
    );
  }

  void _bersihkanPesan() {
    if (_kosong != null) setState(() => _kosong = null);
  }

  Future<void> _aturCadangan() async {
    final hasil = await showDialog<String>(context: context, builder: (_) => const _DialogCadangan());
    if (hasil == null) return;
    await ApiService.simpanCadangan(hasil);
    if (mounted) setState(() {});
  }

  Future<void> _aturServer() async {
    final hasil = await showDialog<String>(context: context, builder: (_) => const _DialogServer());
    if (hasil == null) return;
    await ApiService.simpanServer(hasil);
    if (mounted) setState(() {});
  }

  Future<void> _handleLogin() async {
    final username = _usernameController.text.trim();
    final password = _passwordController.text;

    if (username.isEmpty || password.isEmpty) {
      setState(() => _kosong = 'Isi username dan password');
      return;
    }
    setState(() => _kosong = null);

    // Pindah halaman diatur oleh router/aplikasi yang memantau authProvider.
    await ref.read(authProvider.notifier).login(username, password);
  }

  @override
  void dispose() {
    _usernameController.dispose();
    _passwordController.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }
}

/// Panel kiri: nama stasiun dan label barcode 60×30 mm seperti yang dicetak app untuk barang.
class _PanelStasiun extends StatelessWidget {
  final String subjudul;

  const _PanelStasiun({required this.subjudul});

  static const _fungsi = {
    Aplikasi.admin: 'Katalog, order ke sales, transaksi, dan pengaturan toko',
    Aplikasi.kasir: 'Terima nota dari komputer penjualan, pembayaran, dan pengeluaran',
    Aplikasi.penjualan: 'Susun keranjang pelanggan lalu kirim ke kasir',
  };

  @override
  Widget build(BuildContext context) {
    final app = ApiService.aplikasi;
    return Container(
      color: AppColors.sidebar,
      padding: const EdgeInsets.fromLTRB(48, 40, 48, 40),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('RAKA POS',
              style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600, letterSpacing: 0.4)),
          const Spacer(),
          Text(subjudul, style: const TextStyle(color: AppColors.sidebarMuted, fontSize: 14)),
          const SizedBox(height: 8),
          Text(app.label,
              style: const TextStyle(color: Colors.white, fontSize: 44, fontWeight: FontWeight.w500, height: 1.1)),
          const SizedBox(height: 12),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Text(_fungsi[app]!, style: const TextStyle(color: AppColors.sidebarText, fontSize: 15, height: 1.5)),
          ),
          const SizedBox(height: 40),
          _LabelBarcode(judul: 'Stasiun ${app.label}', kode: 'RAKA-${app.name.toUpperCase()}'),
          const Spacer(),
          const Text('Toko sparepart mobil', style: TextStyle(color: AppColors.sidebarMuted, fontSize: 13)),
        ],
      ),
    );
  }
}

/// Label stiker 60×30 mm: judul dan barcode Code128 (encoder yang sama dengan label cetak).
class _LabelBarcode extends StatelessWidget {
  final String judul;
  final String kode;

  const _LabelBarcode({required this.judul, required this.kode});

  @override
  Widget build(BuildContext context) {
    const tinta = Color(0xFF111827);
    return Container(
      width: 300,
      height: 150,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      decoration: BoxDecoration(
        color: const Color(0xFFFBFBF8),
        borderRadius: BorderRadius.circular(6),
        boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 16, offset: Offset(0, 6))],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(judul, style: const TextStyle(color: tinta, fontSize: 13, fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          Expanded(child: BarcodeStrip(kode, warna: tinta)),
          const SizedBox(height: 4),
          Text(kode,
              textAlign: TextAlign.center,
              style: const TextStyle(color: tinta, fontSize: 11, letterSpacing: 1.2, fontFamily: 'Consolas')),
        ],
      ),
    );
  }
}

/// Alamat server toko. Di komputer server cukup 127.0.0.1:8080; komputer lain di LAN memakai IP komputer server.
class _DialogServer extends StatefulWidget {
  const _DialogServer();

  @override
  State<_DialogServer> createState() => _DialogServerState();
}

class _DialogServerState extends State<_DialogServer> {
  final _c = TextEditingController(text: ApiService.server);
  String? _pesan;
  bool _cek = false;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  Future<void> _simpan() async {
    // https://domain → server internet (VPS), skema dan domain disimpan apa adanya.
    // Selain itu IP:port di LAN; tanpa port dianggap 8080.
    final teks = _c.text.trim();
    final https = teks.startsWith('https://');
    var alamat = teks.replaceFirst(RegExp(r'^https?://'), '').replaceAll(RegExp(r'/.*$'), '');
    if (alamat.isEmpty) return;
    if (https) {
      alamat = 'https://$alamat';
    } else if (!alamat.contains(':')) {
      alamat = '$alamat:8080';
    }
    setState(() {
      _cek = true;
      _pesan = null;
    });
    final ok = await ApiService.cekServer(alamat);
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context, alamat);
    } else {
      setState(() {
        _cek = false;
        _pesan = 'Server $alamat tidak menjawab. Cek koneksi (LAN/internet), alamat, dan pastikan server menyala.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Alamat server'),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Server online: ${ApiService.serverBawaan}\n'
              'Komputer server di toko: ${ApiService.serverLokal}\n'
              'Komputer lain lewat LAN: IP komputer server, mis. 192.168.1.10:8080',
              style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _c,
              autofocus: true,
              onSubmitted: (_) => _simpan(),
              decoration: const InputDecoration(labelText: 'IP:port atau https://domain'),
            ),
            if (_pesan != null) ...[
              const SizedBox(height: 12),
              Text(_pesan!, style: const TextStyle(fontSize: 13, color: AppColors.error)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => _c.text = ApiService.serverBawaan, child: const Text('Server online')),
        TextButton(onPressed: () => _c.text = ApiService.serverLokal, child: const Text('Pakai komputer ini')),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Batal')),
        FilledButton(
          onPressed: _cek ? null : _simpan,
          child: _cek
              ? const SizedBox(
                  width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : const Text('Tes & simpan'),
        ),
      ],
    );
  }
}

/// Server cadangan saat internet mati: server lokal di komputer kasir toko ini (installer Kasir + Server lokal).
/// Dicek harus benar-benar server lokal RAKA POS (bukan server online).
class _DialogCadangan extends StatefulWidget {
  const _DialogCadangan();

  @override
  State<_DialogCadangan> createState() => _DialogCadanganState();
}

class _DialogCadanganState extends State<_DialogCadangan> {
  final _c = TextEditingController(text: ApiService.cadangan ?? '');
  String? _pesan;
  bool _cek = false;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  Future<void> _simpan() async {
    var alamat = _c.text.trim().replaceFirst(RegExp(r'^https?://'), '').replaceAll(RegExp(r'/.*$'), '');
    if (alamat.isEmpty) return Navigator.pop(context, '');
    if (!alamat.contains(':')) alamat = '$alamat:8080';
    setState(() {
      _cek = true;
      _pesan = null;
    });
    final status = await ApiService.cekCadangan(alamat);
    if (!mounted) return;
    if (status != null) {
      Navigator.pop(context, alamat);
    } else {
      setState(() {
        _cek = false;
        _pesan = 'Di $alamat tidak ada server lokal RAKA POS. Cek IP komputer kasir, pastikan komputernya menyala '
            'dan dipasang "Kasir + Server lokal".';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Server cadangan (offline)'),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Saat internet mati, aplikasi otomatis pindah ke server lokal di komputer kasir toko ini. '
              'Isi IP komputer kasir di jaringan toko, mis. 192.168.1.20:8080. Di komputer kasir itu sendiri: 127.0.0.1:8080.',
              style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _c,
              autofocus: true,
              onSubmitted: (_) => _simpan(),
              decoration: const InputDecoration(labelText: 'IP:port komputer kasir (kosongkan = matikan)'),
            ),
            if (_pesan != null) ...[
              const SizedBox(height: 12),
              Text(_pesan!, style: const TextStyle(fontSize: 13, color: AppColors.error)),
            ],
            const SizedBox(height: 10),
            const Text('Setelah diatur, login sekali saat internet nyala supaya mode offline siap dipakai.',
                style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => _c.text = ApiService.serverLokal, child: const Text('Komputer ini')),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Batal')),
        FilledButton(
          onPressed: _cek ? null : _simpan,
          child: _cek
              ? const SizedBox(
                  width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : const Text('Tes & simpan'),
        ),
      ],
    );
  }
}
