import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/auth_provider.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../pelanggan/layar_pelanggan.dart' show layarPelangganTerbuka;
import '../tampilan/logo.dart';
import '../tampilan/mode_gelap.dart';
import '../shell/pemilih_toko.dart';
import 'modal_tertutup.dart';
import '../pelanggan/iklan_media.dart';
import '../util/cetak.dart' show Toko, cetakNota;
import '../util/format.dart';
import '../util/perangkat.dart';
import '../util/suara.dart';
import '../widgets/dialogs.dart';
import '../hutang/hutang_customer_screen.dart' show dialogBayarBon;
import '../pembukuan/dialog_retur_customer.dart' show dialogMintaRetur;
import 'keranjang_provider.dart';
import 'models.dart';
import 'penjualan_dialogs.dart';

const _merah = Color(0xFFDC2626);

// Tema layar penjualan (hijau toska): header kotak, total, tombol checkout.
const _teal = Color(0xFF0F766E);
const _tealTerang = Color(0xFFCCFBF1);
const _tealTeks = Color(0xFF0D9488);
const _hijauCheckout = Color(0xFF059669);
const _abuTombol = Color(0xFF64748B);

/// Warna netral layar penjualan untuk Mode Terang / Mode Gelap.
class PaletPenjualan {
  final Color latar, kartu, kepala, garis, teks, teksAbu, teksSedang, teksKode, isian, garisIsian;

  const PaletPenjualan({
    required this.latar,
    required this.kartu,
    required this.kepala,
    required this.garis,
    required this.teks,
    required this.teksAbu,
    required this.teksSedang,
    required this.teksKode,
    required this.isian,
    required this.garisIsian,
  });

  static const terang = PaletPenjualan(
    latar: Color(0xFFF1F5F9),
    kartu: Colors.white,
    kepala: Color(0xFFF8FAFC),
    garis: Color(0xFFE2E8F0),
    teks: Color(0xFF0F172A),
    teksAbu: Color(0xFF64748B),
    teksSedang: Color(0xFF334155),
    teksKode: Color(0xFF475569),
    isian: Colors.white,
    garisIsian: Color(0xFF334155),
  );

  static const gelap = PaletPenjualan(
    latar: Color(0xFF0B1220),
    kartu: Color(0xFF162032),
    kepala: Color(0xFF1E293B),
    garis: Color(0xFF2B3A52),
    teks: Color(0xFFF1F5F9),
    teksAbu: Color(0xFF94A3B8),
    teksSedang: Color(0xFFCBD5E1),
    teksKode: Color(0xFFA5B4C8),
    isian: Color(0xFF0F172A),
    garisIsian: Color(0xFF64748B),
  );
}

/// Palet yang sedang dipakai; diatur ulang setiap layar penjualan / bar atasnya dibangun.
PaletPenjualan _p = PaletPenjualan.terang;
Color get _garis => _p.garis;
Color get _teksTua => _p.teks;
Color get _teksAbu => _p.teksAbu;
bool get _gelap => identical(_p, PaletPenjualan.gelap);

/// Huruf mono untuk kode & angka (seperti di desain): tiap digit sama lebar sehingga rapi sejajar.
const _mono = 'Consolas';

/// Scanner barcode ON/OFF dan poin karyawan: dipakai layar penjualan dan bar atas aplikasi Penjualan.
final scannerOnProvider = StateProvider<bool>((ref) => true);
final poinSayaProvider = StateProvider<Map<String, dynamic>?>((ref) {
  ref.watch(tokoAktifProvider);
  return null;
});

/// Angka di tabel keranjang: besar dan tebal supaya mudah dibaca dari jarak layar kasir.
const _angkaBaris = TextStyle(fontSize: 16, fontWeight: FontWeight.w700, fontFeatures: [FontFeature.tabularFigures()]);

class PenjualanScreen extends ConsumerStatefulWidget {
  const PenjualanScreen({super.key});

  @override
  ConsumerState<PenjualanScreen> createState() => _PenjualanScreenState();
}

class _PenjualanScreenState extends ConsumerState<PenjualanScreen> {
  // Scanner barcode bekerja seperti keyboard: karakter cepat lalu Enter.
  // Selama ON dan tidak sedang mengetik di kolom isian, ketikan itu ditangkap sebagai barcode.
  bool get _scannerOn => ref.read(scannerOnProvider);
  final _bufScan = StringBuffer();
  DateTime _ketikTerakhir = DateTime(0);
  final _ket = TextEditingController();
  final _bonHari = TextEditingController();

  /// Uang yang dibayar customer (Cash/Transfer); kembalian langsung terlihat. Kasir tetap yang mengesahkan.
  final _uang = TextEditingController();
  final _fokusUang = FocusNode();

  // Diatur dari Pengaturan Umum > Mode Tampilan (Admin), bukan tombol di layar ini.
  bool get _blurModal => ref.read(tokoProvider).valueOrNull?.sembunyikanModal ?? true;

  /// Setting Penjualan: pcs tidak bisa diketik, tambah jumlah harus scan barcode lagi.
  bool get _kunciPcs => ref.read(tokoProvider).valueOrNull?.kunciPcs ?? false;
  Timer? _tokoTimer;
  bool _prosesCheckout = false;
  Map<int, String> _errorBaris = {};
  final Map<int, FocusNode> _hargaFocus = {};
  Timer? _tampilanTimer;

  /// Permintaan retur yang menunggu ACC kasir: dicek berkala sampai disetujui / ditolak.
  final Map<String, Timer> _tungguRetur = {};
  String? _kunciKirim;

  ApiService get _api => ref.read(apiServiceProvider);
  KeranjangNotifier get _notifier => ref.read(keranjangProvider.notifier);

  @override
  void initState() {
    super.initState();
    _isiDariKeranjang(ref.read(keranjangProvider).sekarang);
    HardwareKeyboard.instance.addHandler(_tangkapScanner);
    _fokusScan();
    // Layar pelanggan dibuka otomatis bila belum terbuka (hanya di app Penjualan).
    if (ApiService.aplikasi == Aplikasi.penjualan) _bukaOtomatisLayarPelanggan();
    _muatPoin();
    _tokoTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      _cekToko();
      _muatPoin();
    });
  }

  /// Poin karyawan bulan ini. Nota baru terhitung setelah dibayar di kasir, jadi ikut diperbarui berkala.
  Future<void> _muatPoin() async {
    try {
      final p = await _api.get('/karyawan/poin/saya') as Map<String, dynamic>;
      if (mounted) ref.read(poinSayaProvider.notifier).state = p;
    } catch (_) {}
  }

  /// Perubahan nama/logo/mode modal dari Admin ikut terbawa tanpa membuka ulang aplikasi.
  Future<void> _cekToko() async {
    try {
      final baru = Toko.fromJson(await _api.get('/toko') as Map<String, dynamic>);
      final lama = ref.read(tokoProvider).valueOrNull;
      if (lama == null ||
          lama.nama != baru.nama ||
          lama.logoVersi != baru.logoVersi ||
          lama.sembunyikanModal != baru.sembunyikanModal ||
          lama.kunciPcs != baru.kunciPcs) {
        ref.invalidate(tokoProvider);
      }
    } catch (_) {}
  }

  Future<void> _bukaOtomatisLayarPelanggan() async {
    final terminal = await Perangkat.terminal();
    if (mounted && !layarPelangganTerbuka(terminal)) _bukaLayarPelanggan(terminal: terminal);
  }

  @override
  void dispose() {
    _tampilanTimer?.cancel();
    _tokoTimer?.cancel();
    for (final t in _tungguRetur.values) {
      t.cancel();
    }
    HardwareKeyboard.instance.removeHandler(_tangkapScanner);
    for (final c in [_ket, _bonHari, _uang]) {
      c.dispose();
    }
    _fokusUang.dispose();
    for (final f in _hargaFocus.values) {
      f.dispose();
    }
    super.dispose();
  }

  FocusNode _fokusHarga(int uid) => _hargaFocus.putIfAbsent(uid, FocusNode.new);

  /// Enter di Harga Satuan: turun ke harga baris berikutnya; dari baris terakhir langsung Kirim ke Kasir.
  void _setelahHarga(Keranjang k, int index) {
    if (index + 1 < k.baris.length) {
      _fokusHarga(k.baris[index + 1].uid).requestFocus();
      return;
    }
    // Harga terakhir → isi uang pembayaran (Cash/Transfer); Bon tidak punya isian uang, langsung kirim.
    if (k.metode != Metode.bon) {
      _fokusUang.requestFocus();
      _uang.selection = TextSelection(baseOffset: 0, extentOffset: _uang.text.length);
      return;
    }
    _kirim();
  }

  /// Isi keranjang dikirim ke server supaya Layar Pelanggan komputer ini ikut menampilkan.
  /// Keranjang kosong tidak dikirim, agar layar hasil pembayaran dari kasir tetap terlihat.
  void _jadwalkanTampilan(Keranjang k) {
    _tampilanTimer?.cancel();
    if (k.baris.isEmpty && k.jasa.isEmpty) return;
    _tampilanTimer = Timer(const Duration(milliseconds: 400), () => _kirimTampilan(k, 'belanja'));
  }

  Future<void> _kirimTampilan(Keranjang k, String status, {String? noNota}) async {
    try {
      await _api.put('/tampilan/${ref.read(terminalProvider)}', {
        'status': status,
        'no_nota': noNota,
        'customer': k.customer?.nama ?? 'Reguler',
        'metode': k.metode.name,
        'keterangan': k.keterangan.trim().isEmpty ? null : k.keterangan.trim(),
        'items': [
          for (final b in k.baris)
            {
              'nama': b.item.nama,
              'merk': b.item.merk,
              'barcode': b.item.barcodeNota,
              'qty': b.qty,
              'harga_satuan': b.harga,
              'total': b.total
            },
          for (final j in k.jasa)
            {
              'nama': 'Jasa',
              'merk': j.keterangan,
              'barcode': '',
              'qty': 1,
              'harga_satuan': j.nominal,
              'total': j.nominal
            },
        ],
        'subtotal': k.subtotal,
        'jasa': k.totalJasa,
        'total': k.total,
      });
    } catch (_) {
      // Layar pelanggan hanya tampilan; gagal kirim tidak boleh mengganggu penjualan.
    }
  }

  Future<void> _bukaLayarPelanggan({String? terminal}) async {
    try {
      await Process.start(Platform.resolvedExecutable, ['--pelanggan', terminal ?? ref.read(terminalProvider)],
          mode: ProcessStartMode.detached);
    } catch (e) {
      if (mounted) tampilkanError(context, 'Gagal membuka layar pelanggan: $e');
    }
  }

  void _buangFocusLama(Keranjang k) {
    final aktif = {for (final b in k.baris) b.uid};
    final lama = _hargaFocus.keys.where((uid) => !aktif.contains(uid)).toList();
    if (lama.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final uid in lama) {
        if (!aktif.contains(uid)) _hargaFocus.remove(uid)?.dispose();
      }
    });
  }

  void _isiDariKeranjang(Keranjang k) {
    _ket.text = k.keterangan;
    _bonHari.text = '${k.bonHari}';
    _uang.text = k.uang == 0 ? '' : angka(k.uang);
    _errorBaris = {};
  }

  /// Lepas fokus dari kolom isian supaya ketikan scanner langsung tertangkap.
  void _fokusScan() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) FocusManager.instance.primaryFocus?.unfocus();
      });

  void _toggleScanner() {
    ref.read(scannerOnProvider.notifier).state = !_scannerOn;
    _bufScan.clear();
    if (_scannerOn) _fokusScan();
  }

  bool _tangkapScanner(KeyEvent e) {
    if (!_scannerOn || !mounted || e is KeyUpEvent) return false;
    // Ada dialog terbuka di atas layar ini.
    if (ModalRoute.of(context)?.isCurrent == false) return false;
    // Sedang mengetik di kolom harga / keterangan: biarkan normal.
    if (FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<EditableText>() != null) {
      return false;
    }

    final now = DateTime.now();
    if (now.difference(_ketikTerakhir).inMilliseconds > 2000) _bufScan.clear();
    _ketikTerakhir = now;

    if (e.logicalKey == LogicalKeyboardKey.enter || e.logicalKey == LogicalKeyboardKey.numpadEnter) {
      final kode = _bufScan.toString();
      _bufScan.clear();
      if (kode.isEmpty) return false;
      _onScan(kode);
      return true;
    }
    final ch = e.character;
    if (ch != null && ch.length == 1 && ch.codeUnitAt(0) >= 32) {
      _bufScan.write(ch);
      return true;
    }
    return false;
  }

  void _tambahKeKeranjang(ItemJual item) {
    final pesan = _notifier.tambahItem(item);
    if (pesan != null) tampilkanError(context, pesan);
  }

  Future<void> _onScan(String kode) async {
    kode = kode.trim();
    if (kode.isEmpty) return _fokusScan();
    try {
      final data = await _api.get('/penjualan/barcode/${Uri.encodeComponent(kode)}');
      if (!mounted) return;
      _tambahKeKeranjang(ItemJual.fromJson(data as Map<String, dynamic>));
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.status == 404) {
        await _bukaCari(kode);
        return;
      }
      tampilkanError(context, e);
    }
    _fokusScan();
  }

  Future<void> _bukaCari([String query = '']) async {
    final items = await cariItemDialog(context, _api, query: query, blurModal: _blurModal);
    if (!mounted) return;
    for (final item in items) {
      _tambahKeKeranjang(item);
    }
    _fokusScan();
  }

  Future<void> _pilihCustomer() async {
    final hasil = await pilihCustomerDialog(context, _api);
    if (hasil != null) _notifier.setCustomer(hasil.customer);
    _fokusScan();
  }

  Future<void> _tambahJasa() async {
    final j = await tambahJasaDialog(context);
    if (j != null) _notifier.tambahJasa(j);
    _fokusScan();
  }

  Future<void> _hapusSemua() async {
    final k = ref.read(keranjangProvider).sekarang;
    if (k.baris.isEmpty && k.jasa.isEmpty) return;
    if (await konfirmasiHapus(context, judul: 'Hapus semua barang di keranjang ini?')) {
      _notifier.hapusSemuaBarang();
      setState(() => _errorBaris = {});
    }
    _fokusScan();
  }

  void _gantiTab(void Function() aksi) {
    aksi();
    setState(() => _isiDariKeranjang(ref.read(keranjangProvider).sekarang));
    _fokusScan();
  }

  String? _validasi(Keranjang k) {
    final err = <int, String>{};
    for (final b in k.baris) {
      if (b.qty < 1) {
        err[b.uid] = 'Pcs minimal 1';
      } else if (b.qty > b.item.stok) {
        err[b.uid] = 'Melebihi stok (${b.item.stok})';
      } else if (b.harga <= 0) {
        err[b.uid] = 'Harga satuan belum diisi';
      }
    }
    setState(() => _errorBaris = err);
    if (k.baris.isEmpty) return 'Keranjang masih kosong';
    if (err.isNotEmpty) return 'Periksa baris yang ditandai merah';
    if (k.metode == Metode.bon) {
      if (k.customer == null) return 'Penjualan bon wajib memilih customer';
      if (k.bonHari < 1) return 'Isi jumlah hari bon';
    } else if (k.uang > 0 && k.uang < k.total) {
      return 'Uang pembayaran kurang dari total';
    }
    return null;
  }

  Future<void> _kirim() async {
    if (_prosesCheckout) return;
    // Isian qty/harga baru masuk ke total saat Enter atau pindah fokus; lepas fokus dulu supaya ikut terhitung.
    FocusManager.instance.primaryFocus?.unfocus();
    await Future<void>.delayed(Duration.zero);
    if (!mounted) return;
    final k = ref.read(keranjangProvider).sekarang;
    final salah = _validasi(k);
    if (salah != null) {
      tampilkanError(context, salah);
      return;
    }

    final bon = k.metode == Metode.bon;
    final terminal = ref.read(terminalProvider);
    final ok = await konfirmasi(
      context,
      judul: 'Kirim ke Kasir?',
      ya: 'Ya, Kirim',
      pesan: [
        'Komputer $terminal',
        'Customer: ${k.customer?.nama ?? 'Reguler'}',
        'Metode: ${k.metode.label}${bon ? ' ${k.bonHari} hari' : ''}',
        'Total: ${rupiah(k.total)}',
        if (!bon && k.uang > 0) ...['Pembayaran: ${rupiah(k.uang)}', 'Kembalian: ${rupiah(k.uang - k.total)}'],
      ].join('\n'),
    );
    if (!ok || !mounted) return _fokusScan();

    // Kunci yang sama dipakai ulang kalau koneksi putus, supaya kasir tidak menerima nota dobel.
    _kunciKirim ??= kunciUnik();
    setState(() => _prosesCheckout = true);
    try {
      final data = await _api.post('/penjualan/kirim', {
        'terminal': terminal,
        'idem_key': _kunciKirim,
        'customer_id': k.customer?.id,
        'metode': k.metode.name,
        'bon_hari': bon ? k.bonHari : null,
        'bayar': bon ? 0 : k.uang,
        'jasa': k.totalJasa,
        'jasa_keterangan': k.jasa.isEmpty ? null : k.jasa.map((j) => j.keterangan).join(', '),
        'keterangan': k.keterangan.trim().isEmpty ? null : k.keterangan.trim(),
        'items': [
          for (final b in k.baris) {'produk_merk_id': b.item.produkMerkId, 'qty': b.qty, 'harga_satuan': b.harga},
        ],
      }) as Map<String, dynamic>;
      _kunciKirim = null;
      _tampilanTimer?.cancel();
      await _kirimTampilan(k, 'menunggu', noNota: data['no_nota'] as String?);
      if (!mounted) return;
      _notifier.selesai();
      setState(() => _isiDariKeranjang(ref.read(keranjangProvider).sekarang));
      tampilkanInfo(context, 'Nota ${data['no_nota']} dikirim ke kasir · ${rupiah(k.total)}');
      if (ref.read(tokoProvider).valueOrNull?.suaraTotal ?? false) unawaited(ucapkanTotal(k.total));
      // Cash/transfer: nota langsung keluar di komputer penjualan ini. Bon dicetak di komputer kasir.
      if (!bon) unawaited(_cetakNotaPenjualan(k, data));
    } on ApiException catch (e) {
      if (e.status != null) _kunciKirim = null;
      if (mounted) tampilkanError(context, e);
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    } finally {
      if (mounted) setState(() => _prosesCheckout = false);
      _fokusScan();
    }
  }

  /// Nota cash/transfer dicetak di komputer penjualan saat dikirim, memakai uang yang diisi di layar ini.
  Future<void> _cetakNotaPenjualan(Keranjang k, Map<String, dynamic> data) async {
    final setelan = await Perangkat.setelanNota();
    if (!setelan.cetakOtomatis) return;
    final nota = {
      'no_nota': data['no_nota'],
      'waktu': DateTime.now().toIso8601String(),
      'karyawan': ref.read(authProvider).user?.nama ?? '',
      'customer': k.customer?.nama ?? 'Reguler',
      'metode': k.metode.name,
      'status': 'lunas',
      'items': [
        for (final b in k.baris)
          {
            'nama': b.item.nama,
            'merk': b.item.merk,
            'barcode': b.item.barcodeNota,
            'qty': b.qty,
            'harga_satuan': b.harga,
            'total': b.total,
          },
      ],
      'subtotal': k.subtotal,
      'jasa': k.totalJasa,
      'jasa_keterangan': k.jasa.isEmpty ? null : k.jasa.map((j) => j.keterangan).join(', '),
      'total': k.total,
      'bayar': k.uang > 0 ? k.uang : k.total,
      'kembalian': k.uang > k.total ? k.uang - k.total : 0,
      'keterangan': k.keterangan.trim().isEmpty ? null : k.keterangan.trim(),
    };
    try {
      final toko = await ref.read(tokoProvider.future);
      Uint8List? logo;
      try {
        logo = await ref.read(logoProvider.future);
      } catch (_) {}
      await cetakNota(nota, toko, logo: logo, setelan: setelan);
    } catch (e) {
      if (mounted) tampilkanError(context, 'Nota ${data['no_nota']} sudah terkirim ke kasir, tapi gagal dicetak: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(keranjangProvider);
    ref.watch(tokoProvider); // mode sembunyikan modal
    ref.watch(scannerOnProvider);
    _p = ref.watch(modeGelapProvider) ? PaletPenjualan.gelap : PaletPenjualan.terang;
    final k = state.sekarang;
    ref.listen(keranjangProvider, (_, s) => _jadwalkanTampilan(s.sekarang));
    // Tombol Barcode di bar atas mengubah provider langsung: kosongkan sisa ketikan & kembalikan fokus scan.
    ref.listen(scannerOnProvider, (_, on) {
      _bufScan.clear();
      if (on) _fokusScan();
    });

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.f2): _toggleScanner,
        const SingleActivator(LogicalKeyboardKey.f4): () => _bukaCari(),
        const SingleActivator(LogicalKeyboardKey.f12): _kirim,
      },
      child: Focus(
        child: Theme(
          data: temaPenjualan(Theme.of(context)),
          child: Container(
            color: _p.latar,
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _barAtas(state),
                const SizedBox(height: 10),
                BannerPenjualan(detik: ref.watch(tokoProvider).valueOrNull?.iklanDetik ?? 30),
                Divider(height: 1, color: _garis),
                const SizedBox(height: 12),
                Expanded(child: _kartu(child: _tabelKeranjang(k))),
                const SizedBox(height: 10),
                SizedBox(height: 172, child: _bagianBawah(k)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _kartu({required Widget child, EdgeInsetsGeometry? padding}) => Container(
        padding: padding,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: _p.kartu,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: _garis),
        ),
        child: child,
      );

  /// Tab customer (pembeli yang sedang dilayani) + tombol tambah, lalu nomor komputer & tanggal-jam.
  Widget _barAtas(KeranjangState state) {
    return Row(
      children: [
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (var i = 0; i < state.tabs.length; i++)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: _TabKeranjang(
                      keranjang: state.tabs[i],
                      aktif: i == state.aktif,
                      onTap: () => _gantiTab(() => _notifier.pilihTab(i)),
                      onTutup: () async {
                        final t = state.tabs[i];
                        if (t.baris.isNotEmpty &&
                            !await konfirmasiHapus(context,
                                judul: 'Tutup tab Customer ${t.no}?', pesan: 'Isi keranjang akan dibuang.')) {
                          return;
                        }
                        _gantiTab(() => _notifier.tutupTab(i));
                      },
                    ),
                  ),
                Tooltip(
                  message: 'Pembeli baru',
                  child: Material(
                    color: _teal,
                    borderRadius: BorderRadius.circular(6),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(6),
                      onTap: () => _gantiTab(_notifier.tambahTab),
                      child:
                          const SizedBox(width: 32, height: 32, child: Icon(Icons.add, size: 20, color: Colors.white)),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 16),
        _PilihTerminal(
          terminal: ref.watch(terminalProvider),
          jumlah: ref.watch(jumlahKomputerProvider).valueOrNull ?? 4,
          onBuka: () => ref.invalidate(jumlahKomputerProvider),
          onPilih: (t) {
            ref.read(terminalProvider.notifier).set(t);
            _fokusScan();
          },
        ),
        const SizedBox(width: 16),
        // Tidak const: ikut dibangun ulang saat Mode Gelap/Terang diganti.
        // ignore: prefer_const_constructors
        _JamPenjualan(),
      ],
    );
  }

  Widget _tabelKeranjang(Keranjang k) {
    _buangFocusLama(k);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _HeaderKeranjang(
          blurModal: _blurModal,
        ),
        Expanded(
          child: k.baris.isEmpty && k.jasa.isEmpty
              ? const Center(
                  child: Text(
                    'Scan barcode (Scanner ON) atau tekan F4 untuk mencari barang',
                    style: TextStyle(color: AppColors.textMuted),
                  ),
                )
              : ListView.builder(
                  itemCount: k.baris.length + k.jasa.length,
                  itemBuilder: (_, i) {
                    if (i >= k.baris.length) {
                      final j = i - k.baris.length;
                      return _BarisJasa(
                        nomor: i + 1,
                        jasa: k.jasa[j],
                        onHapus: () {
                          _notifier.hapusJasa(j);
                          _fokusScan();
                        },
                      );
                    }
                    final b = k.baris[i];
                    return _BarisKeranjangWidget(
                      key: ValueKey(b.uid),
                      nomor: i + 1,
                      baris: b,
                      blurModal: _blurModal,
                      kunciPcs: _kunciPcs,
                      error: _errorBaris[b.uid],
                      onQty: (q) {
                        _notifier.ubahQty(b.uid, q);
                        if (_errorBaris.containsKey(b.uid)) setState(() => _errorBaris.remove(b.uid));
                      },
                      onHarga: (h) {
                        _notifier.ubahHarga(b.uid, h);
                        if (_errorBaris.containsKey(b.uid)) setState(() => _errorBaris.remove(b.uid));
                      },
                      hargaFocus: _fokusHarga(b.uid),
                      onHargaSelesai: () => _setelahHarga(k, i),
                      onHapus: () {
                        _notifier.hapusBaris(b.uid);
                        _fokusScan();
                      },
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _bagianBawah(Keranjang k) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(flex: 4, child: _kolomKiri(k)),
        const SizedBox(width: 16),
        Expanded(flex: 5, child: _kotakMetode(k)),
        const SizedBox(width: 16),
        SizedBox(
          width: 104,
          child: Column(
            children: [
              // FittedBox: mengecil sendiri kalau tingginya tidak cukup (zoom besar), tidak meluap.
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: _TombolBulat(ikon: Icons.search, label: 'Cari Item', sub: 'F4', onTap: () => _bukaCari()),
                ),
              ),
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: _TombolBulat(ikon: Icons.delete_outline, label: 'Kosongkan Nota', onTap: _hapusSemua),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 16),
        Expanded(flex: 5, child: _ringkasan(k)),
      ],
    );
  }

  /// Tombol Tambah Jasa / Retur Barang / Bayar Bon, lalu Keterangan Nota.
  Widget _kolomKiri(Keranjang k) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 44,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: _TombolAksi(
                  label: 'Tambah Jasa',
                  ikon: Icons.build,
                  latar: _abuTombol,
                  warna: Colors.white,
                  onTap: _tambahJasa,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _TombolAksi(
                  label: 'Retur Barang',
                  ikon: Icons.undo,
                  latar: _gelap ? const Color(0xFF3A2312) : const Color(0xFFFFF7ED),
                  warna: _gelap ? const Color(0xFFFB923C) : const Color(0xFFEA580C),
                  garis: _gelap ? const Color(0xFF7C3A12) : const Color(0xFFFED7AA),
                  onTap: _returBarang,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _TombolAksi(
                  label: 'Bayar Bon',
                  ikon: Icons.check_circle,
                  latar: _gelap ? const Color(0xFF0F2F2C) : const Color(0xFFE6F6F4),
                  warna: _gelap ? const Color(0xFF5EEAD4) : _teal,
                  garis: _gelap ? const Color(0xFF115E59) : const Color(0xFF99D5CE),
                  onTap: _bayarBon,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        const _JudulHijau('Keterangan Nota'),
        Expanded(
          child: _kartu(
            child: TextField(
              controller: _ket,
              expands: true,
              maxLines: null,
              textAlignVertical: TextAlignVertical.top,
              onChanged: _notifier.setKeterangan,
              decoration: const InputDecoration(
                hintText: 'Catatan transaksi opsional...',
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                filled: false,
                contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _infoCustomer(Customer? c) {
    final redup = TextStyle(fontSize: 13, color: _teksAbu);
    if (c == null) return Text('Customer Reguler  ·  pilih customer untuk Bon', style: redup);
    final telp = (c.telp ?? '').trim();
    Widget chip(IconData ikon, String teks, {bool tebal = false}) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(ikon, size: 15, color: _teksAbu),
            const SizedBox(width: 4),
            Text(teks,
                style:
                    TextStyle(fontSize: 13.5, color: _teksTua, fontWeight: tebal ? FontWeight.w700 : FontWeight.w500)),
          ],
        );
    final ikonKategori = switch (c.kategori) {
      'bengkel' => Icons.build_outlined,
      'toko' => Icons.storefront_outlined,
      _ => Icons.person_outline,
    };
    return Wrap(
      spacing: 16,
      runSpacing: 2,
      children: [
        chip(Icons.phone_outlined, telp.isEmpty ? 'No HP belum diisi' : telp),
        chip(ikonKategori, labelKategoriCustomer(c.kategori), tebal: true),
      ],
    );
  }

  Widget _kotakMetode(Keranjang k) {
    Widget pilihan(Metode m) {
      final dipilih = k.metode == m;
      return InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: () {
          _notifier.setMetode(m);
          _fokusScan();
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(dipilih ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                  size: 20, color: dipilih ? _teal : _teksAbu),
              const SizedBox(width: 6),
              if (dipilih && m == Metode.cash) ...[
                const Icon(Icons.check_circle_outline, size: 16, color: _tealTeks),
                const SizedBox(width: 4),
              ],
              Text(m.label,
                  style: TextStyle(
                      fontSize: 15,
                      fontWeight: dipilih ? FontWeight.w700 : FontWeight.w500,
                      color: dipilih ? _tealTeks : _teksTua)),
            ],
          ),
        ),
      );
    }

    final bon = k.metode == Metode.bon;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _JudulHijau('Metode Pembayaran', kanan: k.metode.label),
        Expanded(
          child: _kartu(
            padding: const EdgeInsets.fromLTRB(10, 4, 10, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    // FittedBox: layar sempit / zoom besar mengecilkan pilihan, bukan meluap.
                    Expanded(
                        child: FittedBox(
                            fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: pilihan(Metode.cash))),
                    Expanded(
                        child: FittedBox(
                            fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: pilihan(Metode.transfer))),
                    pilihan(Metode.bon),
                    const SizedBox(width: 6),
                    SizedBox(
                      width: 54,
                      height: 34,
                      child: TextField(
                        controller: _bonHari,
                        enabled: bon,
                        textAlign: TextAlign.center,
                        style: TextStyle(fontFamily: _mono, fontSize: 15, color: _teksTua),
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                        onChanged: (s) => _notifier.setBonHari(int.tryParse(s) ?? 0),
                        decoration:
                            const InputDecoration(isDense: true, contentPadding: EdgeInsets.symmetric(vertical: 8)),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text('Hari', style: TextStyle(color: _teksAbu)),
                  ],
                ),
                if (bon && k.customer == null)
                  const Padding(
                    padding: EdgeInsets.only(top: 2),
                    child: Text('Bon wajib memilih customer',
                        style: TextStyle(fontSize: 12.5, color: _merah, fontWeight: FontWeight.w600)),
                  ),
                // No HP & kategori customer (Umum / Bengkel / Toko) tepat di atas bar customer.
                _infoCustomer(k.customer),
                // Customer nota: klik / + untuk memilih, − untuk kembali ke Reguler.
                Material(
                  color: _teal,
                  borderRadius: BorderRadius.circular(8),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: _pilihCustomer,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 4, 5, 4),
                      child: Row(
                        children: [
                          const Icon(Icons.person, size: 18, color: Colors.white),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              k.customer == null
                                  ? 'Customer'
                                  : '${k.customer!.nama}${k.customer!.noMember.isEmpty ? '' : '  ·  ${k.customer!.noMember}'}',
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 15),
                            ),
                          ),
                          _KotakKecil(
                            ikon: Icons.remove,
                            latar: const Color(0xFF134E4A),
                            tooltip: 'Kembali ke Reguler',
                            onTap: k.customer == null
                                ? null
                                : () {
                                    _notifier.setCustomer(null);
                                    _fokusScan();
                                  },
                          ),
                          const SizedBox(width: 6),
                          _KotakKecil(
                              ikon: Icons.add, latar: _hijauCheckout, tooltip: 'Pilih customer', onTap: _pilihCustomer),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _bayarBon() async {
    if (await dialogBayarBon(context) && mounted) tampilkanInfo(context, 'Pembayaran bon dicatat');
    _fokusScan();
  }

  /// Retur dari layar penjualan dikirim ke kasir; kasir yang meng-ACC (PDF hal. 3).
  Future<void> _returBarang() async {
    final minta = await dialogMintaRetur(context, _api, terminal: ref.read(terminalProvider));
    _fokusScan();
    if (minta == null || !mounted) return;
    tampilkanInfo(context, 'Retur ${rupiah((minta['total'] as num).toInt())} dikirim ke kasir, menunggu ACC');
    if (ref.read(tokoProvider).valueOrNull?.suaraRetur ?? false) {
      unawaited(ucapkanRetur((minta['total'] as num).toInt()));
    }
    final id = minta['id'] as String;
    _tungguRetur[id] = Timer.periodic(const Duration(seconds: 3), (_) => _cekRetur(id));
  }

  Future<void> _cekRetur(String id) async {
    try {
      final r = await _api.get('/retur-customer/minta/$id') as Map<String, dynamic>;
      if (r['status'] == 'menunggu' || !mounted) return;
      _tungguRetur.remove(id)?.cancel();
      if (r['status'] == 'disetujui') {
        tampilkanInfo(context, 'Retur ${rupiah((r['total'] as num).toInt())} sudah di-ACC kasir, stok barang kembali');
      } else {
        final alasan = (r['alasan'] as String?) ?? '';
        tampilkanError(context, 'Retur ditolak kasir${alasan.isEmpty ? '' : ': $alasan'}');
      }
    } catch (_) {
      // Server tidak terjangkau: dicoba lagi di putaran berikutnya.
    }
  }

  Widget _ringkasan(Keranjang k) {
    final bon = k.metode == Metode.bon;
    final kembalian = k.uang - k.total;
    final label = TextStyle(fontSize: 15, color: _teksTua);
    final mono = TextStyle(fontFamily: _mono, fontSize: 15.5, fontWeight: FontWeight.w700, color: _teksTua);
    return _kartu(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Langsung Total (tanpa Subtotal); jasa sudah termasuk di dalamnya.
          Row(
            children: [
              const Text('Total', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: _tealTeks)),
              const Spacer(),
              Text(rupiah(k.total),
                  style:
                      const TextStyle(fontFamily: _mono, fontSize: 22, fontWeight: FontWeight.w700, color: _tealTeks)),
            ],
          ),
          if (k.totalJasa > 0)
            Text('Termasuk jasa ${rupiah(k.totalJasa)}',
                textAlign: TextAlign.right, style: TextStyle(fontSize: 12, color: _teksAbu)),
          Divider(height: 10, color: _garis),
          if (bon)
            Row(children: [
              Text('Bon ${k.bonHari} hari', style: label),
              const Spacer(),
              Text(rupiah(k.total), style: mono),
            ])
          else ...[
            Row(
              children: [
                Text(k.metode == Metode.transfer ? 'Transfer' : 'Uang', style: label),
                const Spacer(),
                SizedBox(
                  width: 170,
                  height: 32,
                  child: TextField(
                    controller: _uang,
                    focusNode: _fokusUang,
                    textAlign: TextAlign.right,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly, RibuanFormatter()],
                    style: mono,
                    decoration: const InputDecoration(
                        prefixText: 'Rp ',
                        hintText: '0',
                        isDense: true,
                        contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8)),
                    onChanged: (s) => _notifier.setUang(parseRupiah(s)),
                    onSubmitted: (_) => _kirim(),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                Text(kembalian < 0 && k.uang > 0 ? 'Kurang' : 'Kembalian',
                    style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: kembalian < 0 && k.uang > 0 ? _merah : _tealTeks)),
                const Spacer(),
                Text(k.uang > 0 ? rupiah(kembalian.abs()) : '-',
                    style: mono.copyWith(color: kembalian < 0 && k.uang > 0 ? _merah : _tealTeks)),
              ],
            ),
          ],
          const Spacer(),
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 44,
                  child: Material(
                    color: _prosesCheckout ? _hijauCheckout.withValues(alpha: 0.6) : _hijauCheckout,
                    borderRadius: BorderRadius.circular(8),
                    elevation: 2,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: _prosesCheckout ? null : _kirim,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          _prosesCheckout
                              ? const SizedBox(
                                  width: 22,
                                  height: 22,
                                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                              : const Text('Checkout',
                                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: Colors.white)),
                          const Positioned(
                            right: 14,
                            child: Text('F12',
                                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFFD1FAE5))),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              // Tombol Suara (PDF hal. 1): bacakan total belanja untuk customer.
              SizedBox(
                width: 52,
                height: 44,
                child: Tooltip(
                  message: 'Bacakan total belanja',
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      padding: EdgeInsets.zero,
                      foregroundColor: _hijauCheckout,
                      side: const BorderSide(color: _hijauCheckout, width: 1.5),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                    onPressed: k.total > 0 ? () => ucapkanTotal(k.total) : null,
                    child: const Icon(Icons.volume_up_rounded, size: 24),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PilihTerminal extends StatelessWidget {
  final String terminal;
  final ValueChanged<String> onPilih;

  final int jumlah;
  final VoidCallback onBuka;

  const _PilihTerminal({required this.terminal, required this.jumlah, required this.onBuka, required this.onPilih});

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      tooltip: 'Nomor komputer penjualan ini',
      onSelected: onPilih,
      onOpened: onBuka,
      itemBuilder: (_) => [
        for (final t in [for (var i = 1; i <= jumlah; i++) '$i'])
          CheckedPopupMenuItem(value: t, checked: t == terminal, child: Text('Komputer $t')),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: _p.kartu,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: _garis),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.computer, size: 18, color: _gelap ? const Color(0xFF5EEAD4) : _teal),
            const SizedBox(width: 6),
            Text('Komputer $terminal',
                style: TextStyle(fontWeight: FontWeight.w700, color: _gelap ? const Color(0xFF5EEAD4) : _teal)),
            Icon(Icons.arrow_drop_down, color: _gelap ? const Color(0xFF5EEAD4) : _teal),
          ],
        ),
      ),
    );
  }
}

class _TabKeranjang extends StatelessWidget {
  final Keranjang keranjang;
  final bool aktif;
  final VoidCallback onTap;
  final VoidCallback onTutup;

  const _TabKeranjang({required this.keranjang, required this.aktif, required this.onTap, required this.onTutup});

  @override
  Widget build(BuildContext context) {
    final fg = aktif ? Colors.white : _teal;
    final jumlah = keranjang.baris.length;
    return Material(
      color: aktif ? _teal : _p.kartu,
      elevation: aktif ? 2 : 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6), side: const BorderSide(color: _teal)),
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.person, size: 18, color: fg),
              const SizedBox(width: 8),
              Text(
                keranjang.customer?.nama ?? (keranjang.no == 1 ? 'Customer' : 'Customer ${keranjang.no}'),
                style: TextStyle(fontSize: 15, color: fg, fontWeight: FontWeight.w700),
              ),
              if (jumlah > 0) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                  decoration: BoxDecoration(
                    color: aktif ? Colors.white.withValues(alpha: 0.25) : _tealTerang,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text('$jumlah', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: fg)),
                ),
              ],
              const SizedBox(width: 4),
              InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: onTutup,
                child: Padding(padding: const EdgeInsets.all(4), child: Icon(Icons.close, size: 15, color: fg)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

const _lebarNo = 40.0;
const _lebarAksi = 48.0;
const _flexNama = 6, _flexModal = 2, _flexPasaran = 2, _flexPcs = 2, _flexHarga = 3, _flexTotal = 3;

class _HeaderKeranjang extends StatelessWidget {
  final bool blurModal;

  const _HeaderKeranjang({required this.blurModal});

  @override
  Widget build(BuildContext context) {
    final s = TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: _p.teksSedang);
    Widget sel(String t, int flex, {TextAlign align = TextAlign.left}) => Expanded(
          flex: flex,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Text(t, style: s, textAlign: align),
          ),
        );
    return Container(
      height: 46,
      decoration: BoxDecoration(
        color: _p.kepala,
        border: Border(bottom: BorderSide(color: _garis)),
      ),
      child: Row(
        children: [
          SizedBox(width: _lebarNo, child: Center(child: Text('#', style: s))),
          sel('Nama Produk', _flexNama),
          Expanded(
            flex: _flexModal,
            child: Padding(
              padding: const EdgeInsets.only(left: 10),
              child: Row(
                children: [
                  Text('Modal', style: s),
                ],
              ),
            ),
          ),
          sel('Pasaran', _flexPasaran),
          sel('Pcs', _flexPcs, align: TextAlign.center),
          sel('Harga Satuan', _flexHarga),
          sel('Total Harga', _flexTotal),
          const SizedBox(width: _lebarAksi),
        ],
      ),
    );
  }
}

class _BarisKeranjangWidget extends StatefulWidget {
  final int nomor;
  final BarisKeranjang baris;
  final bool blurModal;
  final bool kunciPcs;
  final String? error;
  final ValueChanged<int> onQty;
  final ValueChanged<int> onHarga;
  final FocusNode hargaFocus;
  final VoidCallback onHargaSelesai;
  final VoidCallback onHapus;

  const _BarisKeranjangWidget({
    super.key,
    required this.nomor,
    required this.baris,
    required this.blurModal,
    this.kunciPcs = false,
    required this.error,
    required this.onQty,
    required this.onHarga,
    required this.hargaFocus,
    required this.onHargaSelesai,
    required this.onHapus,
  });

  @override
  State<_BarisKeranjangWidget> createState() => _BarisKeranjangWidgetState();
}

class _BarisKeranjangWidgetState extends State<_BarisKeranjangWidget> {
  late final _qty = TextEditingController(text: '${widget.baris.qty}');
  late final _harga = TextEditingController(text: widget.baris.harga == 0 ? '' : angka(widget.baris.harga));
  final _qtyFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    widget.hargaFocus.addListener(_pilihSemuaHarga);
    _qtyFocus.addListener(_qtyFokusBerubah);
  }

  // Total baris & grand total baru dihitung saat Enter atau saat kolom ditinggalkan.
  void _simpanQty() {
    final q = int.tryParse(_qty.text) ?? 0;
    if (q != widget.baris.qty) widget.onQty(q);
  }

  void _simpanHarga() {
    final h = parseRupiah(_harga.text);
    if (h != widget.baris.harga) widget.onHarga(h);
  }

  void _qtyFokusBerubah() {
    if (!_qtyFocus.hasFocus) _simpanQty();
  }

  void _pilihSemuaHarga() {
    if (widget.hargaFocus.hasFocus) {
      _harga.selection = TextSelection(baseOffset: 0, extentOffset: _harga.text.length);
    } else {
      _simpanHarga();
    }
  }

  @override
  void didUpdateWidget(covariant _BarisKeranjangWidget old) {
    super.didUpdateWidget(old);
    if (old.hargaFocus != widget.hargaFocus) {
      old.hargaFocus.removeListener(_pilihSemuaHarga);
      widget.hargaFocus.addListener(_pilihSemuaHarga);
    }
    // Jangan timpa isian yang sedang diketik (belum di-Enter).
    if (!_qtyFocus.hasFocus && (int.tryParse(_qty.text) ?? 0) != widget.baris.qty) _qty.text = '${widget.baris.qty}';
    if (!widget.hargaFocus.hasFocus && parseRupiah(_harga.text) != widget.baris.harga) {
      _harga.text = widget.baris.harga == 0 ? '' : angka(widget.baris.harga);
    }
  }

  @override
  void dispose() {
    widget.hargaFocus.removeListener(_pilihSemuaHarga);
    _qtyFocus.dispose();
    _qty.dispose();
    _harga.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final b = widget.baris;
    final it = b.item;
    final lebihStok = b.qty > it.stok;
    final adaError = widget.error != null;

    Widget sel(int flex, Widget child, {Alignment align = Alignment.centerLeft}) => Expanded(
          flex: flex,
          child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10), child: Align(alignment: align, child: child)),
        );

    final modal = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(it.modalKode ?? '-',
            style: TextStyle(fontFamily: _mono, fontSize: 16, fontWeight: FontWeight.w700, color: _teksTua)),
        const SizedBox(height: 2),
        Text(tanggal(it.modalTanggal), style: TextStyle(fontSize: 13, color: _teksAbu)),
      ],
    );

    return Container(
      decoration: BoxDecoration(
        color: adaError ? (_gelap ? const Color(0xFF3B1A1A) : const Color(0xFFFEF2F2)) : _p.kartu,
        border: Border(bottom: BorderSide(color: _garis)),
      ),
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: _lebarNo,
            child: Center(child: Text('${widget.nomor}', style: TextStyle(fontSize: 15, color: _teksAbu))),
          ),
          sel(
            _flexNama,
            InkWell(
              onTap: () => detailItemDialog(context, it, blurModal: widget.blurModal),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text.rich(
                    TextSpan(children: [
                      TextSpan(
                          text: it.nama, style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: _teksTua)),
                      TextSpan(
                          text: ' | ', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: _teksTua)),
                      TextSpan(
                          text: it.barcode,
                          style: TextStyle(
                              fontFamily: _mono, fontSize: 16, fontWeight: FontWeight.w600, color: _p.teksKode)),
                    ]),
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${it.merk} | ${it.mobil}',
                    style: TextStyle(fontSize: 15, color: _teksAbu),
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (it.hargaMobil.isNotEmpty)
                    Text(
                      'Harga per mobil: ${it.hargaMobil.map((h) => '${h.$1} ${angka(h.$2)}').join('  ·  ')}',
                      style: const TextStyle(fontSize: 14, color: AppColors.accent, fontWeight: FontWeight.w700),
                      overflow: TextOverflow.ellipsis,
                    ),
                  if (adaError)
                    Text(widget.error!,
                        style: const TextStyle(fontSize: 14, color: _merah, fontWeight: FontWeight.w700)),
                ],
              ),
            ),
          ),
          sel(
            _flexModal,
            ModalTertutup(tutup: widget.blurModal, child: modal),
          ),
          sel(
            _flexPasaran,
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(angka(it.hargaPasaran),
                    style: TextStyle(fontFamily: _mono, fontSize: 16, fontWeight: FontWeight.w700, color: _teksTua)),
                const SizedBox(height: 2),
                Text(tanggal(it.hargaPasaranTanggal), style: TextStyle(fontSize: 13, color: _teksAbu)),
              ],
            ),
          ),
          sel(
            _flexPcs,
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 64,
                  child: TextField(
                    controller: _qty,
                    focusNode: _qtyFocus,
                    // Pcs dikunci (Setting Penjualan): tidak bisa diketik, tambah jumlah dengan scan barcode lagi.
                    readOnly: widget.kunciPcs,
                    canRequestFocus: !widget.kunciPcs,
                    textAlign: TextAlign.center,
                    style: _angkaBaris.copyWith(color: lebihStok ? _merah : _teksTua, fontSize: 16),
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(5)],
                    onSubmitted: (_) {
                      _simpanQty();
                      widget.hargaFocus.requestFocus();
                    },
                    decoration: InputDecoration(
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 9),
                      filled: true,
                      fillColor: widget.kunciPcs ? _p.latar : _p.isian,
                      enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(4), borderSide: BorderSide(color: _p.garisIsian)),
                    ),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'stok ${it.stok}',
                  style: TextStyle(fontSize: 12.5, color: lebihStok ? _merah : _teksAbu),
                ),
              ],
            ),
            align: Alignment.center,
          ),
          sel(
            _flexHarga,
            Row(
              children: [
                Text('Rp', style: TextStyle(fontSize: 15, color: _teksAbu)),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _harga,
                    focusNode: widget.hargaFocus,
                    style: TextStyle(fontFamily: _mono, fontSize: 16, fontWeight: FontWeight.w700, color: _teksTua),
                    inputFormatters: [RibuanFormatter()],
                    onSubmitted: (_) {
                      _simpanHarga();
                      widget.onHargaSelesai();
                    },
                    decoration: InputDecoration(
                      hintText: '0',
                      isDense: true,
                      filled: true,
                      fillColor: _p.isian,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(4),
                        borderSide: BorderSide(color: b.harga <= 0 && adaError ? _merah : _p.garisIsian),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          sel(
            _flexTotal,
            Text(rupiah(b.total),
                style: TextStyle(fontFamily: _mono, fontSize: 16.5, fontWeight: FontWeight.w700, color: _teksTua)),
          ),
          SizedBox(
            width: _lebarAksi,
            child: IconButton(
              tooltip: 'Hapus baris',
              onPressed: widget.onHapus,
              icon: const Icon(Icons.delete_outline, size: 20, color: AppColors.textMuted),
            ),
          ),
        ],
      ),
    );
  }
}

class _BarisJasa extends StatelessWidget {
  final int nomor;
  final Jasa jasa;
  final VoidCallback onHapus;

  const _BarisJasa({required this.nomor, required this.jasa, required this.onHapus});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: _p.kartu,
        border: Border(bottom: BorderSide(color: _garis)),
      ),
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          SizedBox(
            width: _lebarNo,
            child: Center(
                child: Text('$nomor',
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.textSecondary))),
          ),
          Expanded(
            flex: _flexNama + _flexModal + _flexPasaran + _flexPcs + _flexHarga,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
              child: Row(
                children: [
                  const Icon(Icons.build_outlined, size: 16, color: AppColors.accent),
                  const SizedBox(width: 8),
                  const Text('Jasa', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800)),
                  const Text('  |  ', style: TextStyle(fontSize: 16.5, color: AppColors.textMuted)),
                  Expanded(
                    child: Text(jasa.keterangan,
                        style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700),
                        overflow: TextOverflow.ellipsis),
                  ),
                ],
              ),
            ),
          ),
          Expanded(
            flex: _flexTotal,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Text(
                rupiah(jasa.nominal),
                style: TextStyle(fontFamily: _mono, fontSize: 16.5, fontWeight: FontWeight.w700, color: _teksTua),
              ),
            ),
          ),
          SizedBox(
            width: _lebarAksi,
            child: IconButton(
              tooltip: 'Hapus jasa',
              onPressed: onHapus,
              icon: const Icon(Icons.delete_outline, size: 20, color: AppColors.textMuted),
            ),
          ),
        ],
      ),
    );
  }
}

class _TombolBulat extends StatelessWidget {
  final IconData ikon;
  final String label;
  final String? sub;
  final VoidCallback onTap;

  const _TombolBulat({required this.ikon, required this.label, required this.onTap, this.sub});

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: sub == null ? label : '$label ($sub)',
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: _p.kartu,
                  shape: BoxShape.circle,
                  border: Border.all(color: _garis),
                  boxShadow: const [BoxShadow(color: Color(0x14000000), blurRadius: 4, offset: Offset(0, 2))],
                ),
                child: Icon(ikon, size: 21, color: _p.teksSedang),
              ),
              const SizedBox(height: 3),
              Text(label,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: _p.teksSedang)),
            ],
          ),
        ),
      ),
    );
  }
}

/// Tombol aksi berwarna (Tambah Jasa / Retur Barang / Bayar Bon).
class _TombolAksi extends StatelessWidget {
  final String label;
  final IconData ikon;
  final Color latar;
  final Color warna;
  final Color? garis;
  final VoidCallback onTap;

  const _TombolAksi({
    required this.label,
    required this.ikon,
    required this.latar,
    required this.warna,
    required this.onTap,
    this.garis,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: latar,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(6),
        side: garis == null ? BorderSide.none : BorderSide(color: garis!),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(ikon, size: 16, color: warna),
              const SizedBox(width: 6),
              Flexible(
                child: Text(label,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: warna)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Pita judul hijau toska di atas kotak (Keterangan Nota, Metode Pembayaran).
class _JudulHijau extends StatelessWidget {
  final String judul;
  final String? kanan;

  const _JudulHijau(this.judul, {this.kanan});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 30,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: const BoxDecoration(
        color: _teal,
        borderRadius: BorderRadius.vertical(top: Radius.circular(6)),
      ),
      child: Row(
        children: [
          Text(judul, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 14)),
          const Spacer(),
          if (kanan != null)
            Text(kanan!, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13)),
        ],
      ),
    );
  }
}

/// Tombol kotak kecil − / + di bar customer.
class _KotakKecil extends StatelessWidget {
  final IconData ikon;
  final Color latar;
  final String tooltip;
  final VoidCallback? onTap;

  const _KotakKecil({required this.ikon, required this.latar, required this.tooltip, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: onTap == null ? latar.withValues(alpha: 0.5) : latar,
        borderRadius: BorderRadius.circular(5),
        child: InkWell(
          borderRadius: BorderRadius.circular(5),
          onTap: onTap,
          child: SizedBox(width: 28, height: 26, child: Icon(ikon, size: 18, color: Colors.white)),
        ),
      ),
    );
  }
}

/// Tanggal & jam di kanan atas layar penjualan, mis. "Minggu, 20 Juli 2025 01.25".
class _JamPenjualan extends StatefulWidget {
  const _JamPenjualan();

  @override
  State<_JamPenjualan> createState() => _JamPenjualanState();
}

class _JamPenjualanState extends State<_JamPenjualan> {
  static const _hari = ['Senin', 'Selasa', 'Rabu', 'Kamis', 'Jumat', 'Sabtu', 'Minggu'];
  static const _bulan = [
    'Januari', 'Februari', 'Maret', 'April', 'Mei', 'Juni', //
    'Juli', 'Agustus', 'September', 'Oktober', 'November', 'Desember',
  ];
  late final Timer _timer;
  DateTime _now = DateTime.now();

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 10), (_) => setState(() => _now = DateTime.now()));
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    String two(int n) => n.toString().padLeft(2, '0');
    return Text.rich(TextSpan(children: [
      TextSpan(
          text: '${_hari[_now.weekday - 1]}, ${_now.day} ${_bulan[_now.month - 1]} ${_now.year}  ',
          style: TextStyle(fontSize: 14, color: _teksAbu)),
      TextSpan(
          text: '${two(_now.hour)}.${two(_now.minute)}',
          style: const TextStyle(fontFamily: _mono, fontSize: 15, fontWeight: FontWeight.w700, color: _tealTeks)),
    ]));
  }
}

/// Point bulan berjalan (bar atas aplikasi Penjualan, PDF hal. 1 & 62): "Point Saya" = point akun ini,
/// "Point Total" = point seluruh karyawan toko. Hanya point barang (jasa tidak). Masing-masing bisa
/// disembunyikan di Setting sistem point; kalau sistem point dimatikan, keduanya hilang.
class PoinSayaHeader extends ConsumerWidget {
  const PoinSayaHeader({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(modeGelapProvider);
    final d = ref.watch(poinSayaProvider);
    int n(String k) => (d?[k] as num?)?.toInt() ?? 0;
    final saya = d == null || d['tampil_karyawan'] != false;
    final toko = d == null || d['tampil_toko'] != false;
    if (!saya && !toko) return const SizedBox.shrink();
    final pesan = d == null
        ? 'Point belum termuat'
        : '${d['keterangan'] ?? ''}\n'
            'Point bulan ini dari ${angka(n('jumlah_nota'))} nota lunas/bon (${rupiah(n('total'))})\n'
            'Hanya point barang, jasa tidak dihitung di sini\n'
            'Nota terhitung setelah dibayar di kasir';
    final label = TextStyle(fontSize: 14, color: _p.teksSedang);
    const nilai = TextStyle(fontFamily: _mono, fontSize: 14, fontWeight: FontWeight.w700, color: _tealTeks);
    return Tooltip(
      message: pesan,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (saya)
            Text.rich(TextSpan(children: [
              TextSpan(text: 'Point Saya : ', style: label),
              TextSpan(text: d == null ? '-' : angka(n('poin')), style: nilai),
            ])),
          if (toko)
            Text.rich(TextSpan(children: [
              TextSpan(text: 'Point Total : ', style: label),
              TextSpan(text: d == null ? '-' : angka(n('poin_toko')), style: nilai),
            ])),
        ],
      ),
    );
  }
}

/// Tombol Barcode (scanner ON/OFF, F2) di bar atas aplikasi Penjualan.
class TombolBarcode extends ConsumerWidget {
  const TombolBarcode({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(modeGelapProvider);
    final on = ref.watch(scannerOnProvider);
    return Tooltip(
      message: on ? 'Scanner aktif, klik untuk mematikan (F2)' : 'Scanner mati, klik untuk menyalakan (F2)',
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => ref.read(scannerOnProvider.notifier).state = !on,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 34,
                height: 30,
                decoration: BoxDecoration(
                  color: on ? _tealTerang : _p.latar,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: on ? _tealTeks : const Color(0xFFCBD5E1), width: 2),
                ),
                child: Icon(Icons.qr_code_scanner, size: 18, color: on ? _teal : _teksAbu),
              ),
              const SizedBox(height: 3),
              Text(on ? 'Barcode' : 'Barcode OFF', style: TextStyle(fontSize: 11.5, color: on ? _teksAbu : _merah)),
            ],
          ),
        ),
      ),
    );
  }
}

/// Tema lokal layar penjualan: warna isian & teks bawaan mengikuti Mode Gelap / Terang.
ThemeData temaPenjualan(ThemeData t) => t.copyWith(
      textTheme: t.textTheme.apply(bodyColor: _p.teks, displayColor: _p.teks),
      inputDecorationTheme: t.inputDecorationTheme.copyWith(
        fillColor: _p.isian,
        hintStyle: TextStyle(color: _p.teksAbu),
        prefixStyle: TextStyle(color: _p.teksAbu),
      ),
      dividerColor: _p.garis,
      iconTheme: t.iconTheme.copyWith(color: _p.teksSedang),
    );

/// Bar atas aplikasi Penjualan: logo, status server, printer nota, zoom, Mode Terang/Gelap, Barcode, Point, akun.
class HeaderPenjualan extends ConsumerWidget {
  final String nama;
  final VoidCallback onKeluar;
  final VoidCallback onPrinter;
  final Widget logo;
  final Widget status;
  final Widget zoom;

  const HeaderPenjualan({
    super.key,
    required this.nama,
    required this.onKeluar,
    required this.onPrinter,
    required this.logo,
    required this.status,
    required this.zoom,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final gelap = ref.watch(modeGelapProvider);
    _p = gelap ? PaletPenjualan.gelap : PaletPenjualan.terang;
    return Container(
      height: 72,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      decoration: BoxDecoration(
        color: _p.kartu,
        border: Border(bottom: BorderSide(color: _p.garis)),
        boxShadow: const [BoxShadow(color: Color(0x0F000000), blurRadius: 6, offset: Offset(0, 2))],
      ),
      child: Row(
        children: [
          logo,
          const SizedBox(width: 10),
          Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('RAKA',
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 1, color: _tealTeks)),
              Text.rich(TextSpan(children: [
                TextSpan(
                    text: 'e', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w900, color: _p.teks, height: 1)),
                const TextSpan(
                    text: 'POS',
                    style: TextStyle(fontSize: 26, fontWeight: FontWeight.w900, color: _tealTeks, height: 1)),
              ])),
            ],
          ),
          const SizedBox(width: 16),
          status,
          const SizedBox(width: 14),
          PemilihToko(gelap: gelap, sebelumPindah: () => _bolehPindahToko(context, ref)),
          const Spacer(),
          IconButton(
            tooltip: 'Setting printer nota',
            onPressed: onPrinter,
            icon: Icon(Icons.print_outlined, color: _p.teksSedang),
          ),
          const SizedBox(width: 8),
          zoom,
          const SizedBox(width: 14),
          // Mode Terang / Gelap (per komputer).
          InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => ref.read(modeGelapProvider.notifier).ganti(),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: _p.kepala,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: _p.garis),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(gelap ? Icons.dark_mode : Icons.wb_sunny,
                      size: 18, color: gelap ? const Color(0xFF93C5FD) : const Color(0xFFF59E0B)),
                  const SizedBox(width: 8),
                  Text(gelap ? 'Mode Gelap' : 'Mode Terang',
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: _p.teks)),
                ],
              ),
            ),
          ),
          const SizedBox(width: 14),
          const TombolBarcode(),
          const SizedBox(width: 14),
          const PoinSayaHeader(),
          const SizedBox(width: 18),
          Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              CircleAvatar(
                radius: 15,
                backgroundColor: _tealTeks,
                child: Text(nama.isEmpty ? '?' : nama.characters.first.toUpperCase(),
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
              ),
              const SizedBox(height: 3),
              Text(nama, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: _p.teks)),
            ],
          ),
          const SizedBox(width: 6),
          IconButton(
            tooltip: 'Keluar',
            onPressed: onKeluar,
            icon: const Icon(Icons.logout, color: _merah),
          ),
        ],
      ),
    );
  }
}

/// Pindah toko mengosongkan semua keranjang (barang & harga milik toko lama): tanya dulu kalau masih ada isinya.
Future<bool> _bolehPindahToko(BuildContext context, WidgetRef ref) async {
  final isi = ref.read(keranjangProvider).tabs.any((k) => k.baris.isNotEmpty || k.jasa.isNotEmpty);
  if (!isi) return true;
  final ya = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text('Pindah toko?'),
      content: const Text('Semua keranjang yang belum dikirim ke kasir akan dikosongkan.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Batal')),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Pindah')),
      ],
    ),
  );
  return ya ?? false;
}
