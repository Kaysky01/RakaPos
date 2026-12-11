import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/auth_provider.dart';
import '../services/api_service.dart';
import '../tampilan/logo.dart';
import '../theme/app_theme.dart';
import '../util/cetak.dart';
import '../util/format.dart';
import '../util/laci.dart';
import '../util/perangkat.dart';
import '../pengaturan/setting_print_screen.dart' show dialogSettingNota;
import '../widgets/dialogs.dart';
import 'notif_kasir.dart';

const _hijau = Color(0xFF16A34A);
const _merah = Color(0xFFDC2626);
const _kartu = Color(0xFF0F172A);
const _kartuIsi = Color(0xFF1E293B);

/// Layar Kasir (PDF hal. 2-3): menerima nota dari Komputer 1-4, uang diterima, Enter = bayar + cetak nota.
class KasirScreen extends ConsumerStatefulWidget {
  const KasirScreen({super.key});

  @override
  ConsumerState<KasirScreen> createState() => _KasirScreenState();
}

class _KasirScreenState extends ConsumerState<KasirScreen> {
  Timer? _timer;
  List<Map<String, dynamic>> _antrian = [];
  final Set<String> _dikenal = {};
  bool _pertama = true;
  bool _offline = false;
  int _jumlahKomputer = 4;
  Toko _toko = const Toko(nama: 'Toko');
  Timer? _timerInfo;

  ApiService get _api => ref.read(apiServiceProvider);

  @override
  void initState() {
    super.initState();
    _muat();
    _muatInfo();
    _timer = Timer.periodic(const Duration(seconds: 2), (_) => _muat());
    // Jumlah komputer diatur dari aplikasi Admin; kasir mengikutinya tanpa perlu dibuka ulang.
    _timerInfo = Timer.periodic(const Duration(seconds: 20), (_) => _muatInfo());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _timerInfo?.cancel();
    super.dispose();
  }

  Future<void> _muatInfo() async {
    try {
      final toko = Toko.fromJson(await _api.get('/toko') as Map<String, dynamic>);
      // Nama/logo diubah dari Admin: header ikut diperbarui.
      if (toko.nama != _toko.nama || toko.logoVersi != _toko.logoVersi) ref.invalidate(tokoProvider);
      if (mounted) {
        setState(() {
          _toko = toko;
          _jumlahKomputer = toko.jumlahKomputer;
        });
      }
    } catch (_) {}
  }

  Future<void> _muat() async {
    try {
      final hasil = await Future.wait([
        _api.get('/kasir/antrian'),
        _api.get('/kasir/retur'),
        // Bayar bon dari layar penjualan (server lama belum punya: dianggap kosong).
        _api.get('/kasir/bayar-bon').catchError((_) => <dynamic>[]),
      ]);
      // Nota, permintaan retur (jenis: retur), dan bayar bon (jenis: bayar_bon) antre bersama per komputer,
      // urut waktu masuk. Bayar bon tanpa komputer (aplikasi penjualan lama) masuk Komputer 1.
      final data = [
        for (final l in hasil)
          for (final n in (l as List).cast<Map<String, dynamic>>())
            n['jenis'] == 'bayar_bon' && n['terminal'] == null ? {...n, 'terminal': '1'} : n,
      ]..sort((a, b) => (a['waktu'] as String).compareTo(b['waktu'] as String));
      if (!mounted) return;
      final baru = data.where((n) => !_dikenal.contains(n['id'])).toList();
      _dikenal
        ..clear()
        ..addAll(data.map((n) => n['id'] as String));
      setState(() {
        _antrian = data;
        _offline = false;
      });
      if (!_pertama && baru.isNotEmpty) _popupBaru(baru);
      _pertama = false;
    } catch (_) {
      if (mounted && !_offline) setState(() => _offline = true);
    }
  }

  /// Enter pada bayar bon: belum lunas → struk bayar bon dicetak di kasir; lunas → hanya bukti bayar
  /// (nota putih sudah dicetak di komputer penjualan).
  Future<void> _selesaiBayarBon(Map<String, dynamic> d) async {
    final sisa = (d['sisa_hutang'] as num).toInt();
    try {
      await _api.post('/kasir/bayar-bon/${d['id']}/selesai', {});
    } catch (e) {
      if (mounted) tampilkanError(context, e);
      _muat();
      return;
    }
    if (d['metode'] == 'cash') _lacia();
    if (sisa > 0) {
      try {
        await cetakBayarBon(d, _toko, logo: ref.read(logoProvider).valueOrNull);
      } catch (e) {
        if (mounted) tampilkanError(context, 'Struk bayar bon gagal dicetak: $e');
      }
    }
    if (mounted) {
      tampilkanInfo(
          context,
          'Bayar bon ${d['customer']} ${rupiah((d['jumlah'] as num).toInt())} · '
          '${sisa > 0 ? 'sisa ${rupiah(sisa)}' : 'LUNAS (nota putih dicetak di penjualan)'}');
    }
    _muat();
  }

  void _popupBaru(List<Map<String, dynamic>> baru) {
    SystemSound.play(SystemSoundType.alert);
    for (final n in baru) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        behavior: SnackBarBehavior.floating,
        backgroundColor: AppColors.accent,
        duration: const Duration(seconds: 4),
        content: Text(
          '${switch (n['jenis']) {
            'retur' => 'RETUR BARANG',
            'bayar_bon' => 'BAYAR BON ${n['customer']}',
            _ => 'Nota baru'
          }}'
          ' dari Komputer ${n['terminal'] ?? '-'} · ${n['karyawan']} · '
          '${rupiah(((n['jenis'] == 'bayar_bon' ? n['jumlah'] : n['total']) as num).toInt())}',
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ));
    }
  }

  Future<void> _bayar(Map<String, dynamic> nota, String metode, int uang) async {
    final total = (nota['total'] as num).toInt();
    if (metode != 'bon' && uang < total) {
      tampilkanError(context, 'Uang kurang ${rupiah(total - uang)}');
      return;
    }
    try {
      final hasil =
          await _api.post('/kasir/${nota['id']}/bayar', {'metode': metode, 'bayar': uang}) as Map<String, dynamic>;
      // Uang cash masuk laci (cash, atau DP bon dibayar cash): laci dibuka otomatis (PDF hal. 5).
      // DP bon lewat transfer tidak membuka laci.
      if (metode == 'cash' || (metode == 'bon' && uang > 0 && nota['metode_dp'] != 'transfer')) _lacia();
      if (!mounted) return;
      await _muat();
      if (!mounted) return;
      final bon = hasil['status'] == 'bon';
      // Cash/transfer sudah dicetak di komputer penjualan saat dikirim; kasir hanya mencetak nota bon.
      final otomatis = bon && (await Perangkat.setelanNota()).cetakOtomatis;
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        behavior: SnackBarBehavior.floating,
        backgroundColor: _hijau,
        duration: Duration(seconds: otomatis ? 5 : 10),
        content: Text(
          'Nota ${hasil['no_nota']} ${bon ? 'dicatat sebagai bon · sisa ${rupiah((hasil['sisa_hutang'] as num).toInt())}' : 'lunas · kembalian ${rupiah((hasil['kembalian'] as num).toInt())}'}',
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        ),
        // Nota cash/transfer (sudah dicetak di penjualan) atau cetak otomatis dimatikan: cetak manual dari sini.
        action: otomatis
            ? null
            : SnackBarAction(
                label: 'Cetak nota',
                textColor: Colors.white,
                onPressed: () => cetakNota(hasil, _toko, logo: ref.read(logoProvider).valueOrNull)
                    .catchError((Object e) => _gagalCetak(hasil, e)),
              ),
      ));
      try {
        if (otomatis) await cetakNota(hasil, _toko, logo: ref.read(logoProvider).valueOrNull);
      } catch (e) {
        if (mounted) _gagalCetak(hasil, e);
      }
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    }
  }

  void _gagalCetak(Map<String, dynamic> nota, Object e) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      behavior: SnackBarBehavior.floating,
      backgroundColor: _merah,
      duration: const Duration(seconds: 10),
      content: Text('Pembayaran tersimpan, tapi nota gagal dicetak: $e'),
      action: SnackBarAction(
        label: 'Cetak ulang',
        textColor: Colors.white,
        onPressed: () => cetakNota(nota, _toko, salinan: true, logo: ref.read(logoProvider).valueOrNull)
            .catchError((Object e) => _gagalCetak(nota, e)),
      ),
    ));
  }

  Future<void> _batal(Map<String, dynamic> nota) async {
    final alasan = await showDialog<String>(context: context, builder: (_) => const _DialogAlasan());
    if (alasan == null || !mounted) return;
    try {
      await _api.post('/kasir/${nota['id']}/batal', {'alasan': alasan});
      if (mounted) tampilkanInfo(context, 'Nota ${nota['no_nota']} dibatalkan, stok dikembalikan');
      _muat();
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    }
  }

  /// Enter pada retur = ACC: retur dijalankan (stok kembali, uang dikembalikan / potong bon).
  Future<void> _setujuiRetur(Map<String, dynamic> r) async {
    final total = (r['total'] as num).toInt();
    final ket = switch (r['metode']) {
      'bon' => 'Memotong hutang customer',
      'transfer' => 'Uang dikembalikan lewat transfer',
      _ => 'Uang dikembalikan cash ke customer',
    };
    if (!await konfirmasi(context,
        judul: 'Apakah Sudah Benar?',
        ya: 'Ya, Retur',
        pesan: 'Retur ${rupiah(total)} dari ${r['customer']}\n$ket. Stok barang kembali ke toko.')) {
      return;
    }
    try {
      await _api.post('/kasir/retur/${r['id']}/setujui', {});
      if (r['metode'] == 'cash') _lacia();
      if (mounted) tampilkanInfo(context, 'Retur ${rupiah(total)} di-ACC · $ket');
      _muat();
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    }
  }

  /// Cancel pada retur = ditolak; tidak ada stok / uang yang berubah.
  Future<void> _tolakRetur(Map<String, dynamic> r) async {
    final alasan = await showDialog<String>(context: context, builder: (_) => const _DialogAlasan(retur: true));
    if (alasan == null || !mounted) return;
    try {
      await _api.post('/kasir/retur/${r['id']}/tolak', {'alasan': alasan});
      if (mounted) tampilkanInfo(context, 'Retur ditolak');
      _muat();
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    }
  }

  /// Buka laci otomatis kalau diaktifkan di Setting Print komputer ini. Gagal membuka laci tidak membatalkan
  /// pembayaran; kasir cukup diberi tahu.
  Future<void> _lacia() async {
    try {
      if (!(await Perangkat.setelanNota()).bukaLaci) return;
      await bukaLaci();
    } catch (e) {
      if (mounted) tampilkanError(context, 'Laci tidak terbuka: $e');
    }
  }

  Future<void> _bukaLaciManual() async {
    try {
      await bukaLaci();
    } catch (e) {
      if (mounted) tampilkanError(context, 'Laci tidak terbuka: $e');
    }
  }

  Future<void> _pengeluaran() async {
    final ok = await showDialog<bool>(context: context, builder: (_) => _DialogPengeluaran(api: _api));
    if (ok == true && mounted) tampilkanInfo(context, 'Pengeluaran dicatat');
  }

  /// Setelan printer nota komputer kasir ini (printer, lebar kertas, geser, cetak otomatis, ...).
  Future<void> _pilihPrinter() => dialogSettingNota(context);

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(authProvider).user;
    final perKomputer = <String, List<Map<String, dynamic>>>{};
    for (final n in _antrian) {
      perKomputer.putIfAbsent(n['terminal'] as String? ?? '-', () => []).add(n);
    }
    final slot = [for (var i = 1; i <= _jumlahKomputer; i++) '$i'];
    final lainnya = _antrian.where((n) => !slot.contains(n['terminal'])).toList();

    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text('Nama Kasir: ${user?.nama ?? '-'}',
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              const SizedBox(width: 16),
              if (_offline)
                const Chip(
                  avatar: Icon(Icons.cloud_off, size: 16, color: _merah),
                  label: Text('Server terputus — antrian tidak diperbarui'),
                ),
              const Spacer(),
              IconButton(
                  tooltip: 'Setting printer nota', onPressed: _pilihPrinter, icon: const Icon(Icons.print_outlined)),
              IconButton(tooltip: 'Buka laci kasir', onPressed: _bukaLaciManual, icon: const Icon(Icons.point_of_sale)),
              const SizedBox(width: 8),
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: const Color(0xFF475569)),
                onPressed: _pengeluaran,
                icon: const Icon(Icons.outbox_outlined, size: 18),
                label: const Text('Pengeluaran'),
              ),
            ],
          ),
          // Nota sales jatuh tempo & bon customer lewat tempo (PDF hal. 4-5); bayar sales cash → laci dibuka.
          StripNotifKasir(onBayarCash: _lacia),
          const SizedBox(height: 14),
          Expanded(
            child: LayoutBuilder(builder: (context, c) {
              final n = slot.length;
              final kolom = n <= 2
                  ? 1
                  : n <= 4
                      ? 2
                      : 3;
              final baris = (n / kolom).ceil();
              const jarak = 14.0;
              final lebarKartu = (c.maxWidth - jarak * (kolom - 1)) / kolom;
              // Kartu dibagi rata setinggi layar; kalau komputernya banyak, tinggi minimum 300 dan grid bisa di-scroll.
              final tinggiKartu = ((c.maxHeight - jarak * (baris - 1)) / baris).clamp(300.0, double.infinity);
              return GridView.count(
                crossAxisCount: kolom,
                mainAxisSpacing: jarak,
                crossAxisSpacing: jarak,
                childAspectRatio: lebarKartu / tinggiKartu,
                children: [
                  for (final t in slot)
                    _KartuKomputer(
                      key: ValueKey('kom-$t-${perKomputer[t]?.first['id']}'),
                      terminal: t,
                      antrian: perKomputer[t] ?? const [],
                      lebar: kolom == 1,
                      onBayar: _bayar,
                      onBatal: _batal,
                      onAccRetur: _setujuiRetur,
                      onTolakRetur: _tolakRetur,
                      onBayarBon: _selesaiBayarBon,
                    ),
                ],
              );
            }),
          ),
          if (lainnya.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(
                'Antrian dari komputer di luar daftar: ${lainnya.map((n) => '${n['no_nota']} (Komputer ${n['terminal'] ?? '-'})').join(', ')}'
                ' — tambah jumlah komputer untuk melihatnya',
                style: const TextStyle(color: _merah, fontWeight: FontWeight.w600),
              ),
            ),
        ],
      ),
    );
  }
}

class _KartuKomputer extends StatefulWidget {
  final String terminal;
  final List<Map<String, dynamic>> antrian;
  final bool lebar;
  final Future<void> Function(Map<String, dynamic> nota, String metode, int uang) onBayar;
  final Future<void> Function(Map<String, dynamic> nota) onBatal;
  final Future<void> Function(Map<String, dynamic> retur) onAccRetur;
  final Future<void> Function(Map<String, dynamic> retur) onTolakRetur;
  final Future<void> Function(Map<String, dynamic> bayarBon) onBayarBon;

  const _KartuKomputer({
    super.key,
    required this.terminal,
    required this.antrian,
    required this.lebar,
    required this.onBayar,
    required this.onBatal,
    required this.onAccRetur,
    required this.onTolakRetur,
    required this.onBayarBon,
  });

  @override
  State<_KartuKomputer> createState() => _KartuKomputerState();
}

class _KartuKomputerState extends State<_KartuKomputer> {
  final _uang = TextEditingController();
  final _kembali = TextEditingController();
  final _fokus = FocusNode();
  final _fokusKembali = FocusNode();
  late String _metode = widget.antrian.isEmpty ? 'cash' : widget.antrian.first['metode'] as String;
  bool _proses = false;

  Map<String, dynamic>? get _nota => widget.antrian.isEmpty ? null : widget.antrian.first;

  @override
  void initState() {
    super.initState();
    final nota = _nota;
    // Uang yang sudah diisi di layar penjualan jadi isian awal; kasir tetap bisa mengubah.
    final usulan = (nota?['bayar'] as num?)?.toInt() ?? 0;
    // Bon: DP dari layar penjualan (kosong = bon utuh).
    if (nota != null && usulan > 0) {
      _uang.text = angka(usulan);
    } else if (_metode == 'transfer' && nota != null) {
      _uang.text = angka((nota['total'] as num).toInt());
    }
  }

  @override
  void dispose() {
    _uang.dispose();
    _kembali.dispose();
    _fokus.dispose();
    _fokusKembali.dispose();
    super.dispose();
  }

  bool get _retur => _nota?['jenis'] == 'retur';
  bool get _bayarBon => _nota?['jenis'] == 'bayar_bon';

  Future<void> _enter() async {
    final nota = _nota;
    if (nota == null || _proses) return;
    setState(() => _proses = true);
    if (_retur) {
      await widget.onAccRetur(nota);
    } else if (_bayarBon) {
      await widget.onBayarBon(nota);
    } else {
      await widget.onBayar(nota, _metode, parseRupiah(_uang.text));
    }
    if (mounted) setState(() => _proses = false);
  }

  Future<void> _tolak() async {
    final nota = _nota;
    if (nota == null || _proses) return;
    setState(() => _proses = true);
    await widget.onTolakRetur(nota);
    if (mounted) setState(() => _proses = false);
  }

  /// Kartu bayar bon dari layar penjualan: Enter = disahkan. Belum lunas → struk dicetak di kasir;
  /// lunas → hanya bukti bayar (nota putih sudah dicetak di penjualan).
  Widget _kartuBayarBon(Map<String, dynamic> d) {
    const putih = TextStyle(color: Colors.white, fontSize: 15);
    const redup = TextStyle(color: Color(0xFF94A3B8), fontSize: 13);
    int n(String k) => (d[k] as num?)?.toInt() ?? 0;
    final lunas = n('sisa_hutang') <= 0;
    final warna = lunas ? const Color(0xFF34D399) : const Color(0xFFF87171);
    final items = (d['items'] as List? ?? const []).cast<Map<String, dynamic>>();
    Widget baris(String label, String nilai, {Color? c, double ukuran = 15}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(children: [
            SizedBox(width: 130, child: Text(label, style: putih)),
            const Text(':  ', style: putih),
            Text(nilai, style: putih.copyWith(fontSize: ukuran, fontWeight: FontWeight.w800, color: c)),
          ]),
        );
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: _kartu,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: warna, width: 2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text('Komputer ${widget.terminal}', style: putih.copyWith(fontSize: 18, fontWeight: FontWeight.w700)),
              if (widget.antrian.length > 1) ...[
                const SizedBox(width: 10),
                Text('+${widget.antrian.length - 1} antrian',
                    style: const TextStyle(color: Color(0xFFF59E0B), fontWeight: FontWeight.w700)),
              ],
              const Spacer(),
              Text('Karyawan : ${d['karyawan']}', style: putih),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Text('${lunas ? 'PELUNASAN BON' : 'BAYAR BON'}  ${jam(d['waktu'])}',
                  style: putih.copyWith(color: warna, fontWeight: FontWeight.w800, fontSize: 17)),
              const SizedBox(width: 10),
              Expanded(
                  child: Text('${d['no_nota']} · ${d['customer']} · bon ${tanggal(d['tanggal_bon'])}',
                      style: redup, overflow: TextOverflow.ellipsis)),
            ],
          ),
          const SizedBox(height: 8),
          Expanded(child: _DaftarBarang(items: items)),
          const SizedBox(height: 10),
          baris('Total bon', rupiah(n('total'))),
          if (n('dp') > 0) baris('DP', rupiah(n('dp'))),
          baris('Dibayar', '${rupiah(n('jumlah'))}  (${d['metode'] == 'transfer' ? 'Transfer' : 'Cash'})',
              c: warna, ukuran: 20),
          baris('Sisa bon', lunas ? 'LUNAS' : rupiah(n('sisa_hutang')), c: warna),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: Text(
                    lunas
                        ? 'Nota putih sudah dicetak di penjualan · Enter = bukti bayar'
                        : 'Enter = cetak struk bayar bon',
                    style: redup),
              ),
              SizedBox(
                width: 160,
                height: 42,
                child: FilledButton(
                  style: FilledButton.styleFrom(backgroundColor: _hijau),
                  onPressed: _proses ? null : _enter,
                  child: _proses
                      ? const SizedBox(
                          width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : const Text('Enter', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// Kartu permintaan retur (PDF hal. 4, "RETUR BARANG"): uang yang dikembalikan, Enter = ACC, Cancel = tolak.
  Widget _kartuRetur(Map<String, dynamic> r) {
    const putih = TextStyle(color: Colors.white, fontSize: 15);
    const redup = TextStyle(color: Color(0xFF94A3B8), fontSize: 13);
    const oranye = Color(0xFFFB923C);
    final total = (r['total'] as num).toInt();
    final items = (r['items'] as List).cast<Map<String, dynamic>>();
    final metode = switch (r['metode']) { 'bon' => 'Potong bon', 'transfer' => 'Transfer', _ => 'Cash' };
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: _kartu,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: oranye, width: 2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text('Komputer ${widget.terminal}', style: putih.copyWith(fontSize: 18, fontWeight: FontWeight.w700)),
              if (widget.antrian.length > 1) ...[
                const SizedBox(width: 10),
                Text('+${widget.antrian.length - 1} antrian',
                    style: const TextStyle(color: Color(0xFFF59E0B), fontWeight: FontWeight.w700)),
              ],
              const Spacer(),
              Text('Karyawan : ${r['karyawan']}', style: putih),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Text('RETUR BARANG  ${jam(r['waktu'])}',
                  style: putih.copyWith(color: oranye, fontWeight: FontWeight.w800, fontSize: 17)),
              const SizedBox(width: 10),
              Expanded(
                  child: Text('${r['no_nota']} · ${r['customer']}', style: redup, overflow: TextOverflow.ellipsis)),
            ],
          ),
          const SizedBox(height: 8),
          Expanded(child: _DaftarBarang(items: items)),
          const SizedBox(height: 10),
          Row(
            children: [
              Text(r['metode'] == 'bon' ? 'Potong hutang' : 'Uang dikembalikan', style: putih),
              const Text(' :  ', style: putih),
              Text(rupiah(total), style: putih.copyWith(fontSize: 22, fontWeight: FontWeight.w800, color: oranye)),
              const SizedBox(width: 10),
              Text('($metode)', style: redup),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              const Spacer(),
              SizedBox(
                height: 42,
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFFFCA5A5), side: const BorderSide(color: Color(0xFFFCA5A5))),
                  onPressed: _proses ? null : _tolak,
                  child: const Text('Cancel', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                width: 160,
                height: 42,
                child: FilledButton(
                  style: FilledButton.styleFrom(backgroundColor: _hijau),
                  onPressed: _proses ? null : _enter,
                  child: _proses
                      ? const SizedBox(
                          width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : const Text('Enter', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final nota = _nota;
    if (nota != null && _retur) {
      return CallbackShortcuts(
        bindings: {const SingleActivator(LogicalKeyboardKey.enter): _enter},
        child: Focus(autofocus: widget.terminal == '1', child: _kartuRetur(nota)),
      );
    }
    if (nota != null && _bayarBon) {
      return CallbackShortcuts(
        bindings: {const SingleActivator(LogicalKeyboardKey.enter): _enter},
        child: Focus(autofocus: widget.terminal == '1', child: _kartuBayarBon(nota)),
      );
    }
    const putih = TextStyle(color: Colors.white, fontSize: 15);
    const redup = TextStyle(color: Color(0xFF94A3B8), fontSize: 13);
    final total = nota == null ? 0 : (nota['total'] as num).toInt();
    final uang = parseRupiah(_uang.text);
    final bon = _metode == 'bon';
    final selisih = bon ? total - uang : uang - total;

    Widget baris(String label, Widget nilai) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(children: [
            SizedBox(width: 130, child: Text(label, style: putih)),
            const Text(':  ', style: putih),
            nilai
          ]),
        );

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: _kartu,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: nota == null ? _kartuIsi : AppColors.accent, width: nota == null ? 1 : 2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text('Komputer ${widget.terminal}', style: putih.copyWith(fontSize: 18, fontWeight: FontWeight.w700)),
              if (widget.antrian.length > 1) ...[
                const SizedBox(width: 10),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(color: const Color(0xFFF59E0B), borderRadius: BorderRadius.circular(10)),
                  child: Text('+${widget.antrian.length - 1} antrian',
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Colors.black)),
                ),
              ],
              const Spacer(),
              Text('Karyawan : ${nota?['karyawan'] ?? '-'}', style: putih),
            ],
          ),
          if (nota == null)
            const Expanded(child: Center(child: Text('Belum ada pesanan', style: redup)))
          else ...[
            const SizedBox(height: 4),
            Row(
              children: [
                Text(waktu(nota['waktu']), style: putih.copyWith(fontWeight: FontWeight.w600)),
                const SizedBox(width: 10),
                Text('${nota['no_nota']} · ${nota['customer']}', style: redup),
                const Spacer(),
                Text('${(nota['items'] as List).length} barang', style: redup),
              ],
            ),
            // Kartu sempit tidak memuat daftar barang; nama barang tetap terlihat ringkas.
            if (!widget.lebar)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  [for (final it in (nota['items'] as List)) '${it['qty']}x ${it['nama']} ${it['merk']}'].join(' · '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: putih.copyWith(fontSize: 13),
                ),
              ),
            const SizedBox(height: 6),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        baris('Total',
                            Text(rupiah(total), style: putih.copyWith(fontSize: 22, fontWeight: FontWeight.w800))),
                        Row(
                          children: [
                            for (final m in const ['cash', 'transfer', 'bon'])
                              Padding(
                                padding: const EdgeInsets.only(right: 6, top: 2, bottom: 4),
                                child: ChoiceChip(
                                  label: Text(m == 'cash'
                                      ? 'Cash'
                                      : m == 'transfer'
                                          ? 'Transfer'
                                          : 'Bon'),
                                  selected: _metode == m,
                                  visualDensity: VisualDensity.compact,
                                  onSelected: (_) => setState(() {
                                    _metode = m;
                                    _uang.text = m == 'transfer' ? angka(total) : '';
                                    _fokus.requestFocus();
                                  }),
                                ),
                              ),
                          ],
                        ),
                        baris(
                          bon ? 'DP (Bon)' : (_metode == 'transfer' ? 'Transfer' : 'Cash'),
                          SizedBox(
                            width: 170,
                            child: TextField(
                              controller: _uang,
                              focusNode: _fokus,
                              autofocus: widget.terminal == '1',
                              inputFormatters: [RibuanFormatter()],
                              textAlign: TextAlign.right,
                              onChanged: (_) => setState(() {}),
                              onSubmitted: (_) => _enter(),
                              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                              decoration: const InputDecoration(prefixText: 'Rp ', hintText: '0'),
                            ),
                          ),
                        ),
                        baris(
                          bon ? 'Sisa hutang' : 'Kembalian',
                          bon || selisih < 0 || uang == 0
                              ? Text(
                                  bon
                                      ? rupiah(selisih.clamp(0, total))
                                      : (selisih >= 0 ? rupiah(selisih) : 'Kurang ${rupiah(-selisih)}'),
                                  style: putih.copyWith(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w700,
                                    color: bon || selisih < 0 ? const Color(0xFFFCA5A5) : const Color(0xFF86EFAC),
                                  ),
                                )
                              : SizedBox(
                                  width: 170,
                                  // Kembalian bisa dikoreksi; uang dibayar ikut menyesuaikan (total + kembalian).
                                  child: Builder(builder: (_) {
                                    if (!_fokusKembali.hasFocus) _kembali.text = angka(selisih);
                                    return TextField(
                                      controller: _kembali,
                                      focusNode: _fokusKembali,
                                      inputFormatters: [RibuanFormatter()],
                                      textAlign: TextAlign.right,
                                      onChanged: (v) => setState(() => _uang.text = angka(total + parseRupiah(v))),
                                      onSubmitted: (_) => _enter(),
                                      style: const TextStyle(
                                          fontSize: 17, fontWeight: FontWeight.w700, color: Color(0xFF86EFAC)),
                                      decoration: const InputDecoration(prefixText: 'Rp ', hintText: '0'),
                                    );
                                  }),
                                ),
                        ),
                      ],
                    ),
                  ),
                  if (widget.lebar) ...[
                    const SizedBox(width: 16),
                    Expanded(child: _DaftarBarang(items: (nota['items'] as List).cast<Map<String, dynamic>>())),
                  ],
                ],
              ),
            ),
            Row(
              children: [
                TextButton.icon(
                  onPressed: _proses ? null : () => widget.onBatal(nota),
                  icon: const Icon(Icons.close, size: 16, color: Color(0xFFFCA5A5)),
                  label: const Text('Batal', style: TextStyle(color: Color(0xFFFCA5A5))),
                ),
                if (!widget.lebar)
                  TextButton(
                    onPressed: () => showDialog<void>(
                      context: context,
                      builder: (_) => AlertDialog(
                        title: Text('Nota ${nota['no_nota']}'),
                        content: SizedBox(
                          width: 520,
                          child:
                              _DaftarBarang(items: (nota['items'] as List).cast<Map<String, dynamic>>(), terang: true),
                        ),
                      ),
                    ),
                    child: const Text('Lihat barang', style: TextStyle(color: Color(0xFF93C5FD))),
                  ),
                const Spacer(),
                SizedBox(
                  width: 160,
                  height: 42,
                  child: FilledButton(
                    style: FilledButton.styleFrom(backgroundColor: _hijau),
                    onPressed: _proses ? null : _enter,
                    child: _proses
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : const Text('Enter', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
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

class _DaftarBarang extends StatelessWidget {
  final List<Map<String, dynamic>> items;
  final bool terang;

  const _DaftarBarang({required this.items, this.terang = false});

  @override
  Widget build(BuildContext context) {
    final warna = terang ? AppColors.textPrimary : Colors.white;
    final redup = terang ? AppColors.textSecondary : const Color(0xFF94A3B8);
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: terang ? AppColors.surfaceAlt : _kartuIsi,
        borderRadius: BorderRadius.circular(8),
      ),
      child: ListView.separated(
        shrinkWrap: terang,
        itemCount: items.length,
        separatorBuilder: (_, __) => Divider(height: 10, color: redup.withValues(alpha: 0.3)),
        itemBuilder: (_, i) {
          final it = items[i];
          return Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('${it['nama']} ${it['merk']}',
                        style: TextStyle(color: warna, fontWeight: FontWeight.w600, fontSize: 13)),
                    Text('${it['qty']} x ${angka((it['harga_satuan'] as num).toInt())}',
                        style: TextStyle(color: redup, fontSize: 12)),
                  ],
                ),
              ),
              Text(angka((it['total'] as num).toInt()), style: TextStyle(color: warna, fontWeight: FontWeight.w600)),
            ],
          );
        },
      ),
    );
  }
}

class _DialogAlasan extends StatefulWidget {
  /// true = menolak permintaan retur (alasan boleh kosong).
  final bool retur;

  const _DialogAlasan({this.retur = false});

  @override
  State<_DialogAlasan> createState() => _DialogAlasanState();
}

class _DialogAlasanState extends State<_DialogAlasan> {
  final _c = TextEditingController();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _ok() {
    if (_c.text.trim().isEmpty && !widget.retur) return;
    Navigator.pop(context, _c.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    return FormDialog(
      judul: widget.retur ? 'Tolak retur?' : 'Batalkan nota?',
      labelAksi: widget.retur ? 'Ya, Tolak' : 'Ya, Batalkan',
      onAksi: _ok,
      lebar: 420,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.retur ? 'Barang tidak diretur, stok dan uang tidak berubah.' : 'Stok barang akan dikembalikan.',
              style: const TextStyle(color: AppColors.textSecondary)),
          const SizedBox(height: 12),
          TextField(
            controller: _c,
            autofocus: true,
            onSubmitted: (_) => _ok(),
            decoration: InputDecoration(labelText: widget.retur ? 'Alasan ditolak (opsional)' : 'Alasan pembatalan'),
          ),
        ],
      ),
    );
  }
}

/// Tambah Pengeluaran Harian (PDF hal. 3) dengan konfirmasi "Apakah Sudah Benar?".
class _DialogPengeluaran extends StatefulWidget {
  final ApiService api;

  const _DialogPengeluaran({required this.api});

  @override
  State<_DialogPengeluaran> createState() => _DialogPengeluaranState();
}

class _DialogPengeluaranState extends State<_DialogPengeluaran> {
  final _ket = TextEditingController();
  final _jumlah = TextEditingController();
  String _metode = 'cash';
  bool _loading = false;

  @override
  void dispose() {
    _ket.dispose();
    _jumlah.dispose();
    super.dispose();
  }

  Future<void> _tambah() async {
    final jumlah = parseRupiah(_jumlah.text);
    if (_ket.text.trim().isEmpty || jumlah <= 0) {
      tampilkanError(context, 'Isi pengeluaran dan jumlahnya');
      return;
    }
    if (!await konfirmasi(context,
        judul: 'Apakah Sudah Benar?',
        ya: 'Ya, Tambah',
        pesan: '${_ket.text.trim()}\n${rupiah(jumlah)} · ${_metode == 'cash' ? 'Cash' : 'Transfer'}')) {
      return;
    }
    setState(() => _loading = true);
    try {
      await widget.api.post('/pengeluaran', {'keterangan': _ket.text.trim(), 'jumlah': jumlah, 'metode': _metode});
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        tampilkanError(context, e);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return FormDialog(
      judul: 'Tambah Pengeluaran Harian',
      labelAksi: 'Tambah',
      loading: _loading,
      onAksi: _tambah,
      child: Column(
        children: [
          FieldBaris(label: 'Pengeluaran', child: TextField(controller: _ket, autofocus: true)),
          FieldBaris(
            label: 'Jumlah',
            child: TextField(
              controller: _jumlah,
              inputFormatters: [RibuanFormatter()],
              textAlign: TextAlign.right,
              decoration: const InputDecoration(prefixText: 'Rp '),
              onSubmitted: (_) => _tambah(),
            ),
          ),
          FieldBaris(
            label: 'Metode',
            child: SegmentedButton<String>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: 'cash', label: Text('Cash')),
                ButtonSegment(value: 'transfer', label: Text('Transfer'))
              ],
              selected: {_metode},
              onSelectionChanged: (s) => setState(() => _metode = s.first),
            ),
          ),
        ],
      ),
    );
  }
}
