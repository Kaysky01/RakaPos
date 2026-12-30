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

  /// DP bon (kosong = bon utuh).
  final _dp = TextEditingController();
  final _fokusUang = FocusNode();

  // Diatur dari Pengaturan Umum > Mode Tampilan (Admin), bukan tombol di layar ini.
  bool get _blurModal => ref.read(tokoProvider).valueOrNull?.sembunyikanModal ?? true;

  /// Setting Penjualan: pcs tidak bisa diketik, tambah jumlah harus scan barcode lagi.
  bool get _kunciPcs => ref.read(tokoProvider).valueOrNull?.kunciPcs ?? false;
  Timer? _tokoTimer;
  bool _prosesCheckout = false;
  Map<int, String> _errorBaris = {};
  final Map<int, FocusNode> _hargaFocus = {};

  /// Harga yang pernah dibayar customer untuk barang yang sama: kunci "customerId|produkMerkId" →
  /// (harga satuan, pcs, tanggal), terbaru dulu. Dipakai popup kotak Harga Satuan.
  final Map<String, List<(int, int, String)>> _hargaLalu = {};
  final Set<String> _hargaLaluDiminta = {};

  /// Muat harga lalu customer untuk barang di keranjang yang belum pernah dimuat.
  void _muatHargaLalu(Keranjang k) {
    final c = k.customer;
    if (c == null) return;
    final ids = <String>{
      for (final b in k.baris)
        if (_hargaLaluDiminta.add('${c.id}|${b.item.produkMerkId}')) b.item.produkMerkId,
    };
    if (ids.isEmpty) return;
    () async {
      try {
        final data = await _api.get('/customer/${c.id}/harga-terakhir', query: {'pm': ids.join(',')});
        if (!mounted) return;
        setState(() {
          (data as Map<String, dynamic>).forEach((pm, list) {
            _hargaLalu['${c.id}|$pm'] = [
              for (final e in list as List)
                (
                  (e['harga'] as num).toInt(),
                  (e['qty'] as num).toInt(),
                  e['tanggal'] as String? ?? '',
                ),
            ];
          });
        });
      } catch (_) {
        // Gagal memuat: coba lagi saat keranjang berubah.
        for (final id in ids) {
          _hargaLaluDiminta.remove('${c.id}|$id');
        }
      }
    }();
  }

  /// Kotak-kotak tiap baris keranjang (uid → urutan kotak), untuk panah atas / bawah pindah baris.
  final Map<int, List<FocusNode> Function()> _kotakBaris = {};

  /// Panah atas / bawah: ke kotak yang sama di baris sebelumnya / berikutnya (berputar atas ↔ bawah).
  void _pindahBaris(int uid, int arah, int kolom) {
    final baris = ref.read(keranjangProvider).sekarang.baris;
    final i = baris.indexWhere((b) => b.uid == uid);
    if (i < 0 || baris.length < 2) return;
    final tujuan = _kotakBaris[baris[(i + arah + baris.length) % baris.length].uid]?.call();
    if (tujuan != null && kolom < tujuan.length) tujuan[kolom].requestFocus();
  }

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
    for (final c in [_ket, _bonHari, _uang, _dp]) {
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
              'qty': j.qty,
              'harga_satuan': j.harga,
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
    _uang.text = k.uang > 0 ? angka(k.uang) : (k.total > 0 ? angka(k.total) : '');
    _dp.text = k.dp > 0 ? angka(k.dp) : '';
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

  /// Barang dengan beberapa barcode (beda kode sales / acak): barcode dipilih lewat popup.
  /// Hasil scan barcode batch langsung memakai barcode itu; barang dari Cari Item selalu ditanya jumlahnya.
  Future<void> _tambahKeKeranjang(ItemJual item, {bool tanyaJumlah = false}) async {
    final pilih = await pilihJumlahBarang(context, item, blurModal: _blurModal, tanyaJumlah: tanyaJumlah);
    if (pilih == null || !mounted) return;
    final pesan = _notifier.tambahItem(pilih.$1, jumlah: pilih.$2);
    if (pesan != null) tampilkanError(context, pesan);
  }

  Future<void> _onScan(String kode) async {
    kode = kode.trim();
    if (kode.isEmpty) return _fokusScan();
    try {
      final data = await _api.get('/penjualan/barcode/${Uri.encodeComponent(kode)}');
      if (!mounted) return;
      await _tambahKeKeranjang(ItemJual.fromJson(data as Map<String, dynamic>));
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
      await _tambahKeKeranjang(item, tanyaJumlah: true);
      if (!mounted) return;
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
    if (await konfirmasiHapus(context, judul: 'Apakah yakin menghapus semua barang di keranjang ini?')) {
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
      if (k.dp > k.total) return 'DP melebihi total';
    } else if (k.bayar < k.total) {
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
    // Bon dengan DP: pilih DP dibayar cash atau transfer.
    String? metodeDp;
    if (bon && k.dp > 0) {
      metodeDp = await _pilihMetodeDp(k.dp);
      if (metodeDp == null || !mounted) return;
    }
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
        if (!bon) ...['Pembayaran: ${rupiah(k.bayar)}', 'Kembalian: ${rupiah(k.bayar - k.total)}'],
        if (bon && k.dp > 0) ...[
          'DP: ${rupiah(k.dp)} (${metodeDp == 'transfer' ? 'Transfer' : 'Cash'})',
          'Sisa bon: ${rupiah(k.sisaBon)}',
        ],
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
        // Bon: DP (uang muka) ikut dikirim, kasir yang mengesahkan; kosong = bon utuh.
        'bayar': bon ? k.dp : k.bayar,
        'metode_dp': metodeDp,
        'jasa': k.totalJasa,
        'jasa_keterangan': k.jasa.isEmpty ? null : k.jasa.map((j) => j.keteranganNota).join(', '),
        'keterangan': k.keterangan.trim().isEmpty ? null : k.keterangan.trim(),
        'items': [
          for (final b in k.baris)
            {
              'produk_merk_id': b.item.produkMerkId,
              'qty': b.qty,
              'harga_satuan': b.harga,
              'total': b.total,
              if (b.qtyBarcode.isNotEmpty)
                'barcode_qty': [
                  for (final e in b.qtyBarcode.entries) {'barcode': e.key, 'qty': e.value},
                ]
              else if (b.item.barcodeDipilih.isNotEmpty)
                'barcode_batch_list': b.item.barcodeDipilih,
            },
        ],
      }) as Map<String, dynamic>;
      _kunciKirim = null;
      // Riwayat harga customer dimuat ulang (nota ini masuk riwayat setelah dibayar di kasir).
      _hargaLaluDiminta.clear();
      _hargaLalu.clear();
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
      'jasa_keterangan': k.jasa.isEmpty ? null : k.jasa.map((j) => j.keteranganNota).join(', '),
      'total': k.total,
      'bayar': k.bayar,
      'kembalian': k.bayar > k.total ? k.bayar - k.total : 0,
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
                        // Setiap hapus wajib dikonfirmasi, walau keranjangnya kosong.
                        final nama = t.customer?.nama ?? (t.no == 1 ? 'Customer' : 'Customer ${t.no}');
                        if (!await konfirmasiHapus(context,
                            judul: 'Apakah yakin menghapus tab $nama?',
                            pesan: t.baris.isEmpty && t.jasa.isEmpty ? null : 'Isi keranjang akan dibuang.')) {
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
    _muatHargaLalu(k);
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
                        key: ValueKey('jasa-$j-${k.jasa[j].keterangan}'),
                        nomor: i + 1,
                        jasa: k.jasa[j],
                        onQty: (q) => _notifier.ubahJasa(j, qty: q),
                        onHarga: (h) => _notifier.ubahJasa(j, harga: h),
                        onTotal: (t) => _notifier.ubahJasa(j, total: t),
                        onHapus: () async {
                          if (await konfirmasiHapus(context,
                              judul: 'Apakah yakin menghapus jasa ini?', pesan: k.jasa[j].keterangan)) {
                            _notifier.hapusJasa(j);
                          }
                          _fokusScan();
                        },
                      );
                    }
                    final b = k.baris[i];
                    return _BarisKeranjangWidget(
                      key: ValueKey(b.uid),
                      nomor: i + 1,
                      hargaLalu: k.customer == null
                          ? const []
                          : _hargaLalu['${k.customer!.id}|${b.item.produkMerkId}'] ?? const [],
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
                      onTotal: (t) {
                        _notifier.ubahTotal(b.uid, t);
                        if (_errorBaris.containsKey(b.uid)) setState(() => _errorBaris.remove(b.uid));
                      },
                      hargaFocus: _fokusHarga(b.uid),
                      onHargaSelesai: () => _setelahHarga(k, i),
                      daftarKotak: (urutan) => urutan == null ? _kotakBaris.remove(b.uid) : _kotakBaris[b.uid] = urutan,
                      onPindahBaris: (arah, kolom) => _pindahBaris(b.uid, arah, kolom),
                      onHapus: () async {
                        if (await konfirmasiHapus(context,
                            judul: 'Apakah yakin menghapus barang ini?', pesan: '${b.item.nama} ${b.item.merk}')) {
                          _notifier.hapusBaris(b.uid);
                        }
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
                // Customer nota: gradasi biru → toska, nama customer di kiri, kategori (pil) di kanan.
                // Klik untuk memilih customer; tombol "Umum" di popup = kembali tanpa customer.
                Material(
                  color: Colors.transparent,
                  child: Ink(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(6),
                      gradient: const LinearGradient(
                        begin: Alignment.centerLeft,
                        end: Alignment.centerRight,
                        stops: [0, 0.45, 0.75, 1],
                        colors: [Color(0xFF1D4F7C), Color(0xFF2A6F8F), Color(0xFF6CC7B5), Color(0xFFA8E6D4)],
                      ),
                    ),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(6),
                      onTap: _pilihCustomer,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 6, 8, 6),
                        child: Row(
                          children: [
                            const Text('Customer',
                                style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 15)),
                            const SizedBox(width: 12),
                            // Kategori · nama · no telp dalam satu kotak terang di pojok kanan.
                            Expanded(
                              child: Align(
                                alignment: Alignment.centerRight,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: _tealTerang,
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(color: _teal.withValues(alpha: 0.35)),
                                  ),
                                  child: Text.rich(
                                    TextSpan(children: [
                                      TextSpan(
                                          text: labelKategoriCustomer(k.customer?.kategori),
                                          style: const TextStyle(color: _teal, fontWeight: FontWeight.w700)),
                                      if (k.customer != null) ...[
                                        const TextSpan(text: '  ·  ', style: TextStyle(color: _abuTombol)),
                                        TextSpan(
                                            text: k.customer!.nama,
                                            style:
                                                const TextStyle(color: Color(0xFF0F172A), fontWeight: FontWeight.w700)),
                                      ],
                                      if ((k.customer?.telp ?? '').trim().isNotEmpty) ...[
                                        const TextSpan(text: '  ·  ', style: TextStyle(color: _abuTombol)),
                                        TextSpan(
                                            text: k.customer!.telp!.trim(),
                                            style: const TextStyle(
                                                color: Color(0xFF0F172A),
                                                fontWeight: FontWeight.w500,
                                                fontFeatures: [FontFeature.tabularFigures()])),
                                      ],
                                    ]),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 14),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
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

  /// Popup cara bayar DP bon: Cash / Transfer. null = batal.
  Future<String?> _pilihMetodeDp(int dp) => showDialog<String>(
        context: context,
        builder: (c) => SimpleDialog(
          title: Text('DP ${rupiah(dp)} dibayar dengan?',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          contentPadding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          children: [
            Row(
              children: [
                for (final (m, label, ikon) in const [
                  ('cash', 'Cash', Icons.payments_outlined),
                  ('transfer', 'Transfer', Icons.account_balance_outlined),
                ]) ...[
                  if (m == 'transfer') const SizedBox(width: 12),
                  SizedBox(
                    width: 170,
                    height: 64,
                    child: FilledButton.icon(
                      autofocus: m == 'cash',
                      style: FilledButton.styleFrom(backgroundColor: m == 'cash' ? _hijauCheckout : _teal),
                      onPressed: () => Navigator.pop(c, m),
                      icon: Icon(ikon),
                      label: Text(label, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      );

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
    final kembalian = k.bayar - k.total;
    // Kolom Uang bawaan mengikuti total (selama belum diisi sendiri); diperbarui di luar build.
    final isiUang = k.uang > 0 ? angka(k.uang) : (k.total > 0 ? angka(k.total) : '');
    if (!_fokusUang.hasFocus && _uang.text != isiUang) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_fokusUang.hasFocus) _uang.text = isiUang;
      });
    }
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
          if (bon) ...[
            // DP opsional: kosong = bon utuh, diisi = bon sebesar sisanya.
            Row(
              children: [
                Text('DP', style: label),
                const Spacer(),
                SizedBox(
                  width: 170,
                  height: 32,
                  child: TextField(
                    controller: _dp,
                    textAlign: TextAlign.right,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly, RibuanFormatter()],
                    style: mono,
                    decoration: const InputDecoration(
                        prefixText: 'Rp ',
                        hintText: '0',
                        isDense: true,
                        contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8)),
                    onChanged: (s) => _notifier.setDp(parseRupiah(s)),
                    onSubmitted: (_) => _kirim(),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Row(children: [
              Text('Sisa bon ${k.bonHari} hari',
                  style:
                      TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: k.sisaBon < 0 ? _merah : _tealTeks)),
              const Spacer(),
              Text(k.sisaBon < 0 ? 'DP lebih ${rupiah(-k.sisaBon)}' : rupiah(k.sisaBon),
                  style: mono.copyWith(color: k.sisaBon < 0 ? _merah : _tealTeks)),
            ]),
          ] else ...[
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
                    // Sama dengan total (atau dikosongkan) = kembali mengikuti total.
                    onChanged: (s) {
                      final v = parseRupiah(s);
                      _notifier.setUang(v == ref.read(keranjangProvider).sekarang.total ? 0 : v);
                    },
                    onSubmitted: (_) => _kirim(),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                Text(kembalian < 0 ? 'Kurang' : 'Kembalian',
                    style: TextStyle(
                        fontSize: 15, fontWeight: FontWeight.w700, color: kembalian < 0 ? _merah : _tealTeks)),
                const Spacer(),
                Text(k.total > 0 ? rupiah(kembalian.abs()) : '-',
                    style: mono.copyWith(color: kembalian < 0 ? _merah : _tealTeks)),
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
          // Kolom modal & pasaran tanpa judul (nilainya tetap tampil di baris).
          const Spacer(flex: _flexModal),
          const Spacer(flex: _flexPasaran),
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

  /// Total Harga diketik (harga satuan dihitung ulang, total dipakai apa adanya).
  final ValueChanged<int> onTotal;
  final FocusNode hargaFocus;

  /// Harga yang pernah dibayar customer ini untuk barang yang sama (harga, pcs, tanggal), terbaru dulu.
  final List<(int, int, String)> hargaLalu;
  final VoidCallback onHargaSelesai;
  final VoidCallback onHapus;

  /// Mendaftarkan urutan kotak baris ini ke layar (null = baris dibuang).
  final void Function(List<FocusNode> Function()? urutan) daftarKotak;

  /// Panah atas (-1) / bawah (+1) di kotak ke-kolom.
  final void Function(int arah, int kolom) onPindahBaris;

  const _BarisKeranjangWidget({
    required this.daftarKotak,
    required this.onPindahBaris,
    super.key,
    required this.nomor,
    required this.baris,
    required this.blurModal,
    this.kunciPcs = false,
    required this.error,
    required this.onQty,
    required this.onHarga,
    required this.onTotal,
    required this.hargaFocus,
    this.hargaLalu = const [],
    required this.onHargaSelesai,
    required this.onHapus,
  });

  @override
  State<_BarisKeranjangWidget> createState() => _BarisKeranjangWidgetState();
}

class _BarisKeranjangWidgetState extends State<_BarisKeranjangWidget> {
  late final _qty = TextEditingController(text: '${widget.baris.qty}');
  late final _harga = TextEditingController(text: widget.baris.harga == 0 ? '' : angka(widget.baris.harga));
  late final _total = TextEditingController(text: widget.baris.total == 0 ? '' : angka(widget.baris.total));
  final _qtyFocus = FocusNode();
  final _totalFocus = FocusNode();
  final _namaFocus = FocusNode();
  final _modalFocus = FocusNode();
  final _pasaranFocus = FocusNode();
  final _hapusFocus = FocusNode();

  /// Urutan kotak untuk panah kiri / kanan (berputar: ujung kiri ↔ ujung kanan). Pcs dilewati kalau dikunci.
  List<FocusNode> get _urutanFokus => [
        _namaFocus,
        _modalFocus,
        _pasaranFocus,
        // Pcs dikunci tetap bisa dituju panah (hanya tidak bisa diketik).
        _qtyFocus,
        widget.hargaFocus,
        _totalFocus,
        _hapusFocus,
      ];

  KeyEventResult _panah(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    final urutan = _urutanFokus;
    final i = urutan.indexOf(node);
    if (i < 0) return KeyEventResult.ignored;
    if (e.logicalKey == LogicalKeyboardKey.arrowUp || e.logicalKey == LogicalKeyboardKey.arrowDown) {
      widget.onPindahBaris(e.logicalKey == LogicalKeyboardKey.arrowUp ? -1 : 1, i);
      return KeyEventResult.handled;
    }
    final kiri = e.logicalKey == LogicalKeyboardKey.arrowLeft;
    if (!kiri && e.logicalKey != LogicalKeyboardKey.arrowRight) return KeyEventResult.ignored;
    urutan[(i + (kiri ? -1 : 1) + urutan.length) % urutan.length].requestFocus();
    return KeyEventResult.handled;
  }

  /// Kotak yang bukan isian (nama / modal / pasaran) tetap bisa dituju panah; diberi garis saat terpilih.
  /// Enter = onEnter (mis. buka detail barang).
  /// Saat terpilih, popup info muncul di bawah kotak.
  Widget _kotakFokus(FocusNode f, Widget child, {VoidCallback? onEnter, required Widget popup}) => _KotakFokus(
        focusNode: f,
        popup: popup,
        onKeyEvent: (n, e) {
          if (onEnter != null &&
              e is KeyDownEvent &&
              (e.logicalKey == LogicalKeyboardKey.enter || e.logicalKey == LogicalKeyboardKey.numpadEnter)) {
            onEnter();
            return KeyEventResult.handled;
          }
          return _panah(n, e);
        },
        child: child,
      );

  /// rapat = label tanpa lebar tetap (popup harga pasaran).
  Widget _barisInfo(String label, String nilai, {bool tebal = false, bool rapat = false}) => Padding(
        padding: EdgeInsets.symmetric(vertical: rapat ? 2 : 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (rapat) ...[
              Text(label, style: TextStyle(fontSize: 14, color: _teksAbu)),
              const SizedBox(width: 10),
            ] else
              SizedBox(width: 110, child: Text(label, style: TextStyle(fontSize: 14, color: _teksAbu))),
            Text(nilai,
                style: TextStyle(fontSize: 14, fontWeight: tebal ? FontWeight.w700 : FontWeight.w600, color: _teksTua)),
          ],
        ),
      );

  /// Popup nama produk: merk, mobil, barcode, rak.
  Widget _popupNama(ItemJual it) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          _barisInfo('Merk', it.merk),
          // Popup: nama mobil asli lengkap + tahun penuh (baris keranjang tetap singkatan).
          _barisInfo('Mobil', it.mobilLengkap.isNotEmpty ? it.mobilLengkap : (it.mobil.isEmpty ? '-' : it.mobil)),
          _barisInfo('Barcode', it.barcodeGabung),
          _barisInfo('Rak', (it.rak ?? '').isEmpty ? '-' : it.rak!),
        ],
      );

  /// Popup modal: kode modal asli barcode yang dijual (kotaknya = modal acuan merk); tetap tertutup kalau modal
  /// disembunyikan.
  Widget _popupModal(ItemJual it) => ModalTertutup(
        tutup: widget.blurModal,
        // Beberapa barcode dipilih: per barcode "barcode  kode modal · tanggal"; satu barcode: kode modal · tanggal.
        child: it.modalPerBarcode.isNotEmpty
            // Tabel supaya kolom kode, modal, tanggal sejajar.
            ? Table(
                defaultColumnWidth: const IntrinsicColumnWidth(),
                defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                children: [
                  for (final (bc, modal, tgl) in it.modalPerBarcode)
                    TableRow(children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(0, 2, 12, 2),
                        child: Text(bc, style: TextStyle(fontFamily: _mono, fontSize: 13.5, color: _teksAbu)),
                      ),
                      Text(modal ?? '-',
                          textAlign: TextAlign.right,
                          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: _teksTua)),
                      Text('  ·  ${tanggal(tgl)}', style: TextStyle(fontSize: 14, color: _teksAbu)),
                    ]),
                ],
              )
            : Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(it.modalAsli.$1 ?? '-',
                        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: _teksTua)),
                    Text('  ·  ${tanggal(it.modalAsli.$2)}', style: TextStyle(fontSize: 14, color: _teksAbu)),
                  ],
                ),
              ),
      );

  /// Popup Pcs: berapa Pcs dari tiap barcode (4 kode belakang).
  Widget _popupPcs(BarisKeranjang b) => Table(
        defaultColumnWidth: const IntrinsicColumnWidth(),
        children: [
          for (final e in b.qtyBarcode.entries)
            TableRow(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(0, 2, 12, 2),
                child: Text(e.key.length > 4 ? e.key.substring(e.key.length - 4) : e.key,
                    style: TextStyle(fontFamily: _mono, fontSize: 13.5, color: _teksAbu)),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text('${e.value} pcs',
                    textAlign: TextAlign.right,
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: _teksTua)),
              ),
            ]),
        ],
      );

  /// Popup Harga Satuan: harga yang pernah dibayar customer ini untuk barang yang sama + tanggalnya.
  Widget _popupHargaLalu() => Table(
        defaultColumnWidth: const IntrinsicColumnWidth(),
        defaultVerticalAlignment: TableCellVerticalAlignment.middle,
        children: [
          for (final (harga, _, tgl) in widget.hargaLalu)
            TableRow(children: [
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text(rupiah(harga),
                    textAlign: TextAlign.right,
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: _teksTua)),
              ),
              Text('  ·  ${tanggal(tgl)}', style: TextStyle(fontSize: 14, color: _teksAbu)),
            ]),
        ],
      );

  /// Popup harga pasaran (berbentuk kode): kiri harga pasaran per mobil, kanan harga pasaran lainnya.
  Widget _popupPasaran(ItemJual it) {
    Widget kolom(List<(String, int)> isi) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [for (final h in isi) _barisInfo(h.$1, it.teksPasaran(h.$2), tebal: true, rapat: true)],
        );
    // Kolom yang kosong (tidak ada harga per mobil / harga lainnya) tidak ditampilkan sama sekali.
    final bagian = [
      if (it.hargaMobil.isNotEmpty) kolom(it.hargaMobil),
      if (it.hargaTambahan.isNotEmpty) kolom(it.hargaTambahan),
    ];
    final umum = _barisInfo('Umum', it.teksPasaran(it.hargaPasaran), tebal: true, rapat: true);
    if (bagian.isEmpty) return umum;
    // Ada harga per mobil: harga pasaran umum pindah ke popup (di bawah, rata tengah); angkanya tidak tampil di kotak.
    // IntrinsicWidth: garis pemisah selebar isi popup saja.
    return IntrinsicWidth(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final (i, b) in bagian.indexed) ...[
                  if (i > 0) Container(width: 1, margin: const EdgeInsets.symmetric(horizontal: 10), color: _garis),
                  b,
                ],
              ],
            ),
          ),
          if (it.hargaMobil.isNotEmpty) ...[Divider(height: 8, color: _garis), umum],
        ],
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    widget.hargaFocus.addListener(_pilihSemuaHarga);
    _qtyFocus.addListener(_qtyFokusBerubah);
    _totalFocus.addListener(_totalFokusBerubah);
    for (final f in [_qtyFocus, _totalFocus, _hapusFocus, widget.hargaFocus]) {
      f.onKeyEvent = _panah;
    }
    widget.daftarKotak(() => _urutanFokus);
  }

  /// Total Harga diketik: harga satuan = total ÷ pcs (dibulatkan; total menyesuaikan pcs × harga).
  void _simpanTotal() {
    final t = parseRupiah(_total.text);
    if (t == widget.baris.total || widget.baris.qty <= 0) return;
    final h = (t / widget.baris.qty).round();
    _harga.text = h == 0 ? '' : angka(h);
    // Total tetap persis seperti diketik (tidak bergeser karena pembulatan harga satuan).
    widget.onTotal(t);
  }

  void _totalFokusBerubah() {
    if (_totalFocus.hasFocus) {
      _total.selection = TextSelection(baseOffset: 0, extentOffset: _total.text.length);
    } else {
      _simpanTotal();
    }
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
      old.hargaFocus.onKeyEvent = null;
      widget.hargaFocus.addListener(_pilihSemuaHarga);
      widget.hargaFocus.onKeyEvent = _panah;
    }
    // Jangan timpa isian yang sedang diketik (belum di-Enter).
    if (!_qtyFocus.hasFocus && (int.tryParse(_qty.text) ?? 0) != widget.baris.qty) _qty.text = '${widget.baris.qty}';
    if (!widget.hargaFocus.hasFocus && parseRupiah(_harga.text) != widget.baris.harga) {
      _harga.text = widget.baris.harga == 0 ? '' : angka(widget.baris.harga);
    }
    if (!_totalFocus.hasFocus && parseRupiah(_total.text) != widget.baris.total) {
      _total.text = widget.baris.total == 0 ? '' : angka(widget.baris.total);
    }
  }

  @override
  void dispose() {
    widget.hargaFocus.removeListener(_pilihSemuaHarga);
    widget.hargaFocus.onKeyEvent = null;
    widget.daftarKotak(null);
    _qtyFocus.dispose();
    _totalFocus.dispose();
    _namaFocus.dispose();
    _modalFocus.dispose();
    _pasaranFocus.dispose();
    _hapusFocus.dispose();
    _qty.dispose();
    _harga.dispose();
    _total.dispose();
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
            _kotakFokus(
              _namaFocus,
              popup: _popupNama(it),
              // Enter di kotak mana pun pada baris = lompat ke Harga Satuan (detail barang tetap lewat klik).
              onEnter: widget.hargaFocus.requestFocus,
              InkWell(
                onTap: () => detailItemDialog(context, it, blurModal: widget.blurModal),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text.rich(
                      TextSpan(children: [
                        TextSpan(
                            text: it.nama,
                            style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: _teksTua)),
                        TextSpan(
                            text: ' | ', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: _teksTua)),
                        TextSpan(
                            text: it.barcodeGabung,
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
                    if (adaError)
                      Text(widget.error!,
                          style: const TextStyle(fontSize: 14, color: _merah, fontWeight: FontWeight.w700)),
                  ],
                ),
              ),
            ),
          ),
          sel(
            _flexModal,
            _kotakFokus(_modalFocus, ModalTertutup(tutup: widget.blurModal, child: modal),
                popup: _popupModal(it), onEnter: widget.hargaFocus.requestFocus),
          ),
          sel(
            _flexPasaran,
            _kotakFokus(
              _pasaranFocus,
              popup: _popupPasaran(it),
              onEnter: widget.hargaFocus.requestFocus,
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                // Ada harga per mobil: angka harga pasaran umum selalu disembunyikan (ukuran tetap, ada di popup);
                // tanggal tetap tampil.
                children: [
                  Visibility(
                    visible: it.hargaMobil.isEmpty,
                    maintainSize: true,
                    maintainAnimation: true,
                    maintainState: true,
                    child: Text(it.teksPasaran(it.hargaPasaran),
                        style:
                            TextStyle(fontFamily: _mono, fontSize: 16, fontWeight: FontWeight.w700, color: _teksTua)),
                  ),
                  const SizedBox(height: 2),
                  Text(tanggal(it.hargaPasaranTanggal), style: TextStyle(fontSize: 13, color: _teksAbu)),
                ],
              ),
            ),
          ),
          sel(
            _flexPcs,
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Beberapa barcode: popup Pcs per barcode saat kotak Pcs dipilih.
                _KotakFokus(
                  focusNode: _qtyFocus,
                  onKeyEvent: _panah,
                  bungkusFocus: false,
                  popup: b.qtyBarcode.length > 1 ? _popupPcs(b) : null,
                  child: SizedBox(
                    width: 64,
                    child: TextField(
                      controller: _qty,
                      focusNode: _qtyFocus,
                      // Pcs dikunci (Setting Penjualan): tidak bisa diketik, tambah jumlah dengan scan barcode lagi.
                      readOnly: widget.kunciPcs,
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
                ),
                // Tulisan stok di bawah Pcs dihapus; stok tetap ada di popup nama produk, angka Pcs merah kalau lebih.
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
                  // Customer pernah beli barang yang sama: popup harga lalu + tanggal saat kotak dipilih.
                  child: _KotakFokus(
                    focusNode: widget.hargaFocus,
                    onKeyEvent: _panah,
                    bungkusFocus: false,
                    popup: widget.hargaLalu.isEmpty ? null : _popupHargaLalu(),
                    child: TextField(
                      controller: _harga,
                      focusNode: widget.hargaFocus,
                      style: TextStyle(fontFamily: _mono, fontSize: 16, fontWeight: FontWeight.w700, color: _teksTua),
                      inputFormatters: [RibuanFormatter()],
                      // Enter: harga sudah diisi → lompat ke Harga Satuan baris di bawahnya;
                      // masih kosong / 0 → tetap di sini.
                      onSubmitted: (_) {
                        _simpanHarga();
                        if (parseRupiah(_harga.text) <= 0) {
                          widget.hargaFocus.requestFocus();
                          return;
                        }
                        widget.onHargaSelesai();
                      },
                      decoration: InputDecoration(
                        hintText: '0',
                        isDense: true,
                        filled: true,
                        fillColor: _p.isian,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                        // Garis merah = customer ini pernah membeli barang yang sama (lihat popup harga lalu).
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(4),
                          borderSide: widget.hargaLalu.isNotEmpty
                              ? const BorderSide(color: _merah, width: 1.5)
                              : BorderSide(color: b.harga <= 0 && adaError ? _merah : _p.garisIsian),
                        ),
                        focusedBorder: widget.hargaLalu.isEmpty
                            ? null
                            : OutlineInputBorder(
                                borderRadius: BorderRadius.circular(4),
                                borderSide: const BorderSide(color: _merah, width: 2),
                              ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          sel(
            _flexTotal,
            // Total Harga bisa diketik: harga satuan dihitung ulang (total ÷ pcs).
            Row(
              children: [
                Text('Rp', style: TextStyle(fontSize: 15, color: _teksAbu)),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _total,
                    focusNode: _totalFocus,
                    style: TextStyle(fontFamily: _mono, fontSize: 16, fontWeight: FontWeight.w700, color: _teksTua),
                    inputFormatters: [RibuanFormatter()],
                    // Enter di Total = kembali ke Harga Satuan baris ini.
                    onSubmitted: (_) {
                      _simpanTotal();
                      widget.hargaFocus.requestFocus();
                    },
                    decoration: InputDecoration(
                      hintText: '0',
                      isDense: true,
                      filled: true,
                      fillColor: _p.isian,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(4),
                        borderSide: BorderSide(color: _p.garisIsian),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          SizedBox(
            width: _lebarAksi,
            child: IconButton(
              tooltip: 'Hapus baris',
              focusNode: _hapusFocus,
              onPressed: widget.onHapus,
              icon: const Icon(Icons.delete_outline, size: 20, color: AppColors.textMuted),
            ),
          ),
        ],
      ),
    );
  }
}

class _BarisJasa extends StatefulWidget {
  final int nomor;
  final Jasa jasa;
  final ValueChanged<int> onQty;
  final ValueChanged<int> onHarga;
  final ValueChanged<int> onTotal;
  final VoidCallback onHapus;

  const _BarisJasa(
      {super.key,
      required this.nomor,
      required this.jasa,
      required this.onQty,
      required this.onHarga,
      required this.onTotal,
      required this.onHapus});

  @override
  State<_BarisJasa> createState() => _BarisJasaState();
}

/// Baris jasa di keranjang: Pcs, Harga Satuan, dan Total bisa diedit langsung (seperti baris barang).
class _BarisJasaState extends State<_BarisJasa> {
  late final _qty = TextEditingController(text: '${widget.jasa.qty}');
  late final _harga = TextEditingController(text: _teks(widget.jasa.harga));
  late final _total = TextEditingController(text: _teks(widget.jasa.nominal));
  final _qtyFocus = FocusNode();
  final _hargaFocus = FocusNode();
  final _totalFocus = FocusNode();

  static String _teks(int n) => n == 0 ? '' : angka(n);

  @override
  void initState() {
    super.initState();
    void pasang(FocusNode f, TextEditingController c, VoidCallback simpan) => f.addListener(() {
          if (f.hasFocus) {
            c.selection = TextSelection(baseOffset: 0, extentOffset: c.text.length);
          } else {
            simpan();
          }
        });
    pasang(_qtyFocus, _qty, _simpanQty);
    pasang(_hargaFocus, _harga, _simpanHarga);
    pasang(_totalFocus, _total, _simpanTotal);
  }

  @override
  void didUpdateWidget(_BarisJasa old) {
    super.didUpdateWidget(old);
    final j = widget.jasa;
    if (!_qtyFocus.hasFocus) _qty.text = '${j.qty}';
    if (!_hargaFocus.hasFocus) _harga.text = _teks(j.harga);
    if (!_totalFocus.hasFocus) _total.text = _teks(j.nominal);
  }

  @override
  void dispose() {
    for (final c in [_qty, _harga, _total]) {
      c.dispose();
    }
    for (final f in [_qtyFocus, _hargaFocus, _totalFocus]) {
      f.dispose();
    }
    super.dispose();
  }

  // Kosong / 0 = kembali ke nilai lama.
  void _simpanQty() {
    final q = int.tryParse(_qty.text) ?? 0;
    if (q <= 0) {
      _qty.text = '${widget.jasa.qty}';
    } else if (q != widget.jasa.qty) {
      widget.onQty(q);
    }
  }

  void _simpanHarga() {
    final h = parseRupiah(_harga.text);
    if (h <= 0) {
      _harga.text = _teks(widget.jasa.harga);
    } else if (h != widget.jasa.harga) {
      widget.onHarga(h);
    }
  }

  /// Total diketik: harga satuan = total ÷ pcs (dibulatkan).
  void _simpanTotal() {
    final t = parseRupiah(_total.text);
    if (t <= 0) {
      _total.text = _teks(widget.jasa.nominal);
      return;
    }
    if (t == widget.jasa.nominal) return;
    widget.onTotal(t);
  }

  Widget _isianRp(TextEditingController c, FocusNode f, VoidCallback simpan) => Row(
        children: [
          Text('Rp', style: TextStyle(fontSize: 15, color: _teksAbu)),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: c,
              focusNode: f,
              style: TextStyle(fontFamily: _mono, fontSize: 16, fontWeight: FontWeight.w700, color: _teksTua),
              inputFormatters: [RibuanFormatter()],
              onSubmitted: (_) => simpan(),
              decoration: InputDecoration(
                hintText: '0',
                isDense: true,
                filled: true,
                fillColor: _p.isian,
                contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(4),
                  borderSide: BorderSide(color: _p.garisIsian),
                ),
              ),
            ),
          ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    Widget sel(int flex, Widget child, {Alignment align = Alignment.centerLeft}) => Expanded(
          flex: flex,
          child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10), child: Align(alignment: align, child: child)),
        );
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
                child: Text('${widget.nomor}',
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.textSecondary))),
          ),
          Expanded(
            flex: _flexNama + _flexModal + _flexPasaran,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
              child: Row(
                children: [
                  const Icon(Icons.build_outlined, size: 16, color: AppColors.accent),
                  const SizedBox(width: 8),
                  const Text('Jasa', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800)),
                  const Text('  |  ', style: TextStyle(fontSize: 16.5, color: AppColors.textMuted)),
                  Expanded(
                    child: Text(widget.jasa.keterangan,
                        style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700),
                        overflow: TextOverflow.ellipsis),
                  ),
                ],
              ),
            ),
          ),
          sel(
            _flexPcs,
            SizedBox(
              width: 64,
              child: TextField(
                controller: _qty,
                focusNode: _qtyFocus,
                textAlign: TextAlign.center,
                style: _angkaBaris.copyWith(color: _teksTua, fontSize: 16),
                inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(5)],
                onSubmitted: (_) => _simpanQty(),
                decoration: InputDecoration(
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 9),
                  filled: true,
                  fillColor: _p.isian,
                  enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(4), borderSide: BorderSide(color: _p.garisIsian)),
                ),
              ),
            ),
            align: Alignment.center,
          ),
          sel(_flexHarga, _isianRp(_harga, _hargaFocus, _simpanHarga)),
          sel(_flexTotal, _isianRp(_total, _totalFocus, _simpanTotal)),
          SizedBox(
            width: _lebarAksi,
            child: IconButton(
              tooltip: 'Hapus jasa',
              onPressed: widget.onHapus,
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

/// Untuk tes: kotak dengan popup.
@visibleForTesting
Widget kotakPopupUji({required FocusNode focusNode, required Widget popup, required Widget child}) =>
    _KotakFokus(focusNode: focusNode, onKeyEvent: (_, __) => KeyEventResult.ignored, popup: popup, child: child);

/// Kotak (bukan isian) yang bisa dituju panah: bergaris saat terpilih. Popup info muncul di atasnya saat terpilih
/// atau saat kursor mouse diarahkan ke kotak.
class _KotakFokus extends StatefulWidget {
  final FocusNode focusNode;
  final FocusOnKeyEventCallback onKeyEvent;

  /// null = tidak ada popup.
  final Widget? popup;
  final Widget child;

  /// false: child sudah memakai focusNode sendiri (mis. TextField) → tanpa Focus & tanpa garis tambahan.
  final bool bungkusFocus;

  const _KotakFokus(
      {required this.focusNode,
      required this.onKeyEvent,
      required this.popup,
      required this.child,
      this.bungkusFocus = true});

  @override
  State<_KotakFokus> createState() => _KotakFokusState();
}

class _KotakFokusState extends State<_KotakFokus> {
  final _popup = OverlayPortalController();
  final _link = LayerLink();
  bool _kursor = false;

  void _arahkan(bool v) {
    _kursor = v;
    _fokusBerubah();
  }

  @override
  void initState() {
    super.initState();
    widget.focusNode.addListener(_fokusBerubah);
  }

  void _fokusBerubah() {
    if (!mounted) return;
    (widget.focusNode.hasFocus || _kursor) && widget.popup != null ? _popup.show() : _popup.hide();
    setState(() {});
  }

  @override
  void didUpdateWidget(_KotakFokus old) {
    super.didUpdateWidget(old);
    if (old.focusNode != widget.focusNode) {
      old.focusNode.removeListener(_fokusBerubah);
      widget.focusNode.addListener(_fokusBerubah);
    }
    if ((old.popup == null) != (widget.popup == null)) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _fokusBerubah());
    }
  }

  @override
  void dispose() {
    widget.focusNode.removeListener(_fokusBerubah);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final fokus = widget.focusNode.hasFocus;
    final isi = CompositedTransformTarget(
      link: _link,
      child: MouseRegion(
        opaque: false,
        onEnter: (_) => _arahkan(true),
        onExit: (_) => _arahkan(false),
        child: OverlayPortal(
          controller: _popup,
          overlayChildBuilder: (_) => CompositedTransformFollower(
            link: _link,
            // Popup di atas kotak, rata tengah terhadap kotaknya.
            targetAnchor: Alignment.topCenter,
            followerAnchor: Alignment.bottomCenter,
            offset: const Offset(0, -6),
            showWhenUnlinked: false,
            // Popup karena kursor (kotak tidak terpilih) tidak menghalangi klik ke baris di atasnya.
            child: IgnorePointer(
              ignoring: !widget.focusNode.hasFocus,
              child: Align(
                alignment: Alignment.bottomCenter,
                child: Material(
                  elevation: 8,
                  color: _p.kartu,
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: _tealTeks.withValues(alpha: 0.4)),
                    ),
                    child: widget.popup ?? const SizedBox(),
                  ),
                ),
              ),
            ),
          ),
          child: widget.bungkusFocus
              ? Container(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(color: fokus ? _tealTeks : Colors.transparent, width: 1.5),
                  ),
                  child: widget.child,
                )
              : widget.child,
        ),
      ),
    );
    if (!widget.bungkusFocus) return isi;
    return Focus(focusNode: widget.focusNode, onKeyEvent: widget.onKeyEvent, child: isi);
  }
}
