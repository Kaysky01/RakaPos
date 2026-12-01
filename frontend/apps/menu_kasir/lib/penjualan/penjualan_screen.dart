import 'dart:async';
import 'dart:io';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/auth_provider.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../pelanggan/layar_pelanggan.dart' show layarPelangganTerbuka;
import '../tampilan/logo.dart';
import '../util/cetak.dart' show Toko, cetakNota;
import '../util/format.dart';
import '../util/perangkat.dart';
import '../widgets/app_table.dart';
import '../widgets/dialogs.dart';
import '../hutang/hutang_customer_screen.dart' show dialogBayarBon;
import '../pembukuan/dialog_retur_customer.dart' show dialogReturCustomer;
import 'keranjang_provider.dart';
import 'models.dart';
import 'penjualan_dialogs.dart';

const _merah = Color(0xFFDC2626);
const _hijau = Color(0xFF16A34A);
const _angkaStyle = TextStyle(fontSize: 13, fontFeatures: [FontFeature.tabularFigures()]);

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
  bool _scannerOn = true;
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
      if (mounted) setState(() => _poin = p);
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

  Map<String, dynamic>? _poin;

  Future<void> _bukaOtomatisLayarPelanggan() async {
    final terminal = await Perangkat.terminal();
    if (mounted && !layarPelangganTerbuka(terminal)) _bukaLayarPelanggan(terminal: terminal);
  }

  @override
  void dispose() {
    _tampilanTimer?.cancel();
    _tokoTimer?.cancel();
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
            {'nama': b.item.nama, 'merk': b.item.merk, 'barcode': b.item.barcodeNota, 'qty': b.qty, 'harga_satuan': b.harga, 'total': b.total},
          for (final j in k.jasa)
            {'nama': 'Jasa', 'merk': j.keterangan, 'barcode': '', 'qty': 1, 'harga_satuan': j.nominal, 'total': j.nominal},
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
    setState(() => _scannerOn = !_scannerOn);
    _bufScan.clear();
    if (_scannerOn) _fokusScan();
  }

  bool _tangkapScanner(KeyEvent e) {
    if (!_scannerOn || !mounted || e is KeyUpEvent) return false;
    // Ada dialog terbuka di atas layar ini.
    if (ModalRoute.of(context)?.isCurrent == false) return false;
    // Sedang mengetik di kolom harga / keterangan: biarkan normal.
    if (FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<EditableText>() != null) return false;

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
    final k = state.sekarang;
    ref.listen(keranjangProvider, (_, s) => _jadwalkanTampilan(s.sekarang));

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.f2): _toggleScanner,
        const SingleActivator(LogicalKeyboardKey.f4): () => _bukaCari(),
        const SingleActivator(LogicalKeyboardKey.f12): _kirim,
      },
      child: Focus(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _barAtas(state),
              const SizedBox(height: 12),
              Expanded(child: Panel(child: _tabelKeranjang(k))),
              const SizedBox(height: 12),
              SizedBox(height: 244, child: _bagianBawah(k)),
            ],
          ),
        ),
      ),
    );
  }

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
                    padding: const EdgeInsets.only(right: 6),
                    child: _TabKeranjang(
                      keranjang: state.tabs[i],
                      aktif: i == state.aktif,
                      onTap: () => _gantiTab(() => _notifier.pilihTab(i)),
                      onTutup: () async {
                        final t = state.tabs[i];
                        if (t.baris.isNotEmpty &&
                            !await konfirmasiHapus(context, judul: 'Tutup tab Customer ${t.no}?', pesan: 'Isi keranjang akan dibuang.')) {
                          return;
                        }
                        _gantiTab(() => _notifier.tutupTab(i));
                      },
                    ),
                  ),
                IconButton.filledTonal(
                  tooltip: 'Pembeli baru',
                  onPressed: () => _gantiTab(_notifier.tambahTab),
                  icon: const Icon(Icons.add, size: 18),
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
        const SizedBox(width: 8),
        _PoinSaya(data: _poin),
        const SizedBox(width: 8),
        Tooltip(
          message: _scannerOn ? 'Scanner aktif, klik untuk mematikan (F2)' : 'Scanner mati, klik untuk menyalakan (F2)',
          child: _scannerOn
              ? FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: AppColors.success),
                  onPressed: _toggleScanner,
                  icon: const Icon(Icons.qr_code_scanner, size: 18),
                  label: const Text('Scanner ON'),
                )
              : OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(foregroundColor: AppColors.textSecondary),
                  onPressed: _toggleScanner,
                  icon: const Icon(Icons.qr_code_scanner, size: 18),
                  label: const Text('Scanner OFF'),
                ),
        ),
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
        Expanded(flex: 3, child: _kotakCustomer(k)),
        const SizedBox(width: 12),
        Expanded(flex: 3, child: _kotakMetode(k)),
        const SizedBox(width: 12),
        SizedBox(
          width: 128,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: _TombolBesar(ikon: Icons.search, label: 'Cari Item', sub: 'F4', onTap: () => _bukaCari()),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: _TombolBesar(ikon: Icons.delete_sweep_outlined, label: 'Delete all', onTap: _hapusSemua, bahaya: true),
              ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        SizedBox(width: 380, child: _ringkasan(k)),
      ],
    );
  }

  Widget _kotakCustomer(Keranjang k) {
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _JudulKotak(
            'Customer',
            aksi: OutlinedButton.icon(
              onPressed: _pilihCustomer,
              icon: const Icon(Icons.person_search_outlined, size: 16),
              label: Text(k.customer?.nama ?? 'Reguler', overflow: TextOverflow.ellipsis),
              style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact),
            ),
          ),
          if (k.customer != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
              child: Text(
                [k.customer!.noMember, if ((k.customer!.telp ?? '').isNotEmpty) k.customer!.telp!].join(' · '),
                style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
              ),
            ),
          const _JudulKotak('Keterangan'),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: TextField(
              controller: _ket,
              minLines: 2,
              maxLines: 2,
              onChanged: _notifier.setKeterangan,
              decoration: const InputDecoration(hintText: 'mis. Barang sudah dicoba', isDense: true),
            ),
          ),
        ],
      ),
    );
  }

  Widget _kotakMetode(Keranjang k) {
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _JudulKotak('Metode Pembayaran'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                Expanded(
                  child: SegmentedButton<Metode>(
                    showSelectedIcon: false,
                    segments: [for (final m in Metode.values) ButtonSegment(value: m, label: Text(m.label))],
                    selected: {k.metode},
                    onSelectionChanged: (s) {
                      _notifier.setMetode(s.first);
                      _fokusScan();
                    },
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 92,
                  child: TextField(
                    controller: _bonHari,
                    enabled: k.metode == Metode.bon,
                    textAlign: TextAlign.right,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    onChanged: (s) => _notifier.setBonHari(int.tryParse(s) ?? 0),
                    decoration: const InputDecoration(suffixText: 'hari'),
                  ),
                ),
              ],
            ),
          ),
          if (k.metode == Metode.bon && k.customer == null)
            const Padding(
              padding: EdgeInsets.fromLTRB(12, 6, 12, 0),
              child: Text('Bon wajib memilih customer', style: TextStyle(fontSize: 12, color: _merah)),
            ),
          const SizedBox(height: 10),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                Expanded(child: _tombolKecil('Tambah Jasa', Icons.build_outlined, _tambahJasa)),
                const SizedBox(width: 6),
                Expanded(child: _tombolKecil('Bayar Bon', Icons.account_balance_wallet_outlined, _bayarBon)),
                const SizedBox(width: 6),
                Expanded(child: _tombolKecil('Retur Barang', Icons.assignment_return_outlined, _returBarang)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _tombolKecil(String label, IconData ikon, VoidCallback onTap) => OutlinedButton.icon(
        onPressed: onTap,
        style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 6)),
        icon: Icon(ikon, size: 15),
        label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5)),
      );

  Future<void> _bayarBon() async {
    if (await dialogBayarBon(context) && mounted) tampilkanInfo(context, 'Pembayaran bon dicatat');
    _fokusScan();
  }

  Future<void> _returBarang() async {
    if (await dialogReturCustomer(context, _api) && mounted) tampilkanInfo(context, 'Retur disimpan, stok barang kembali');
    _fokusScan();
  }

  Widget _ringkasan(Keranjang k) {
    final bon = k.metode == Metode.bon;
    final kembalian = k.uang - k.total;
    return Panel(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Langsung Total (tanpa Subtotal); jasa sudah termasuk di dalamnya.
          Row(
            children: [
              const Text('Total', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
              const Spacer(),
              Text(
                rupiah(k.total),
                style: const TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w700,
                  color: AppColors.accent,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          if (k.totalJasa > 0)
            Text('Termasuk jasa ${rupiah(k.totalJasa)}',
                textAlign: TextAlign.right, style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
          const Divider(height: 18),
          if (bon)
            _BarisRingkas('Bon (${k.bonHari} hari)', rupiah(k.total))
          else ...[
            Row(
              children: [
                Text('Pembayaran ${k.metode.label}', style: const TextStyle(fontSize: 13, color: AppColors.textSecondary)),
                const Spacer(),
                SizedBox(
                  width: 150,
                  height: 34,
                  child: TextField(
                    controller: _uang,
                    focusNode: _fokusUang,
                    textAlign: TextAlign.right,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly, RibuanFormatter()],
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                    decoration: const InputDecoration(prefixText: 'Rp ', isDense: true, contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8)),
                    onChanged: (s) => _notifier.setUang(parseRupiah(s)),
                    onSubmitted: (_) => _kirim(),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            if (k.uang > 0)
              Row(
                children: [
                  Text(kembalian < 0 ? 'Kurang' : 'Kembalian',
                      style: TextStyle(fontSize: 13, color: kembalian < 0 ? _merah : AppColors.textSecondary)),
                  const Spacer(),
                  Text(rupiah(kembalian.abs()),
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: kembalian < 0 ? _merah : _hijau)),
                ],
              ),
          ],
          const SizedBox(height: 6),
          const Text('Uang disahkan di komputer kasir',
              style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
          const Spacer(),
          SizedBox(
            height: 46,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: _hijau, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8))),
              onPressed: _prosesCheckout ? null : _kirim,
              icon: _prosesCheckout
                  ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.send_rounded, size: 20),
              label: const Text('Kirim ke Kasir  (F12)', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            ),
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
          color: AppColors.accentLight,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: const Color(0xFFBFD3FB)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.computer, size: 18, color: AppColors.accent),
            const SizedBox(width: 6),
            Text('Komputer $terminal', style: const TextStyle(fontWeight: FontWeight.w600, color: AppColors.accent)),
            const Icon(Icons.arrow_drop_down, color: AppColors.accent),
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
    final fg = aktif ? Colors.white : AppColors.textSecondary;
    final jumlah = keranjang.baris.length;
    return Material(
      color: aktif ? AppColors.accent : AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: aktif ? AppColors.accent : AppColors.border),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.shopping_cart_outlined, size: 16, color: fg),
              const SizedBox(width: 6),
              Text(
                keranjang.customer?.nama ?? 'Customer ${keranjang.no}',
                style: TextStyle(fontSize: 13, color: fg, fontWeight: aktif ? FontWeight.w600 : FontWeight.w400),
              ),
              if (jumlah > 0) ...[
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                  decoration: BoxDecoration(
                    color: aktif ? Colors.white.withValues(alpha: 0.25) : AppColors.accentSurface,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text('$jumlah', style: TextStyle(fontSize: 11, color: aktif ? Colors.white : AppColors.accent)),
                ),
              ],
              InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: onTutup,
                child: Padding(padding: const EdgeInsets.all(4), child: Icon(Icons.close, size: 14, color: fg)),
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
    const s = TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: Colors.white);
    Widget sel(String t, int flex, {TextAlign align = TextAlign.left}) => Expanded(
          flex: flex,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Text(t, style: s, textAlign: align),
          ),
        );
    return Container(
      height: 42,
      color: const Color(0xFF1E293B),
      child: Row(
        children: [
          const SizedBox(width: _lebarNo, child: Center(child: Text('#', style: s))),
          sel('Nama Produk', _flexNama),
          const Expanded(
            flex: _flexModal,
            child: Padding(
              padding: EdgeInsets.only(left: 10),
              child: Row(
                children: [
                  Text('Modal', style: s),
                ],
              ),
            ),
          ),
          sel('Pasaran', _flexPasaran, align: TextAlign.right),
          sel('Pcs', _flexPcs, align: TextAlign.center),
          sel('Harga Satuan', _flexHarga, align: TextAlign.right),
          sel('Total Harga', _flexTotal, align: TextAlign.right),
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
          child: Padding(padding: const EdgeInsets.symmetric(horizontal: 10), child: Align(alignment: align, child: child)),
        );

    final modal = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(it.modalKode ?? '-', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, letterSpacing: 0.5)),
        Text(tanggal(it.modalTanggal),
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textSecondary)),
      ],
    );

    return Container(
      decoration: BoxDecoration(
        color: adaError ? const Color(0xFFFEF2F2) : (widget.nomor.isEven ? AppColors.surfaceAlt : AppColors.surface),
        border: const Border(bottom: BorderSide(color: AppColors.border, width: 0.6)),
      ),
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          SizedBox(
            width: _lebarNo,
            child: Center(
                child: Text('${widget.nomor}',
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.textSecondary))),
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
                    TextSpan(text: it.nama, style: const TextStyle(fontWeight: FontWeight.w800)),
                    TextSpan(
                        text: '  |  ${it.barcode}',
                        style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.textSecondary)),
                  ]),
                  style: const TextStyle(fontSize: 16.5),
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  '${it.merk}  |  ${it.mobil}',
                  style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: AppColors.textSecondary),
                  overflow: TextOverflow.ellipsis,
                ),
                if (it.hargaMobil.isNotEmpty)
                  Text(
                    'Harga per mobil: ${it.hargaMobil.map((h) => '${h.$1} ${angka(h.$2)}').join('  ·  ')}',
                    style: const TextStyle(fontSize: 14, color: AppColors.accent, fontWeight: FontWeight.w700),
                    overflow: TextOverflow.ellipsis,
                  ),
                if (adaError)
                  Text(widget.error!, style: const TextStyle(fontSize: 14, color: _merah, fontWeight: FontWeight.w700)),
              ],
            ),
            ),
          ),
          sel(
            _flexModal,
            widget.blurModal
                ? ImageFiltered(imageFilter: ImageFilter.blur(sigmaX: 4, sigmaY: 4), child: modal)
                : modal,
          ),
          sel(
            _flexPasaran,
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(angka(it.hargaPasaran), style: _angkaBaris),
                Text(tanggal(it.hargaPasaranTanggal),
                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.textSecondary)),
              ],
            ),
            align: Alignment.centerRight,
          ),
          sel(
            _flexPcs,
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 80,
                  child: TextField(
                    controller: _qty,
                    focusNode: _qtyFocus,
                    // Pcs dikunci (Setting Penjualan): tidak bisa diketik, tambah jumlah dengan scan barcode lagi.
                    readOnly: widget.kunciPcs,
                    canRequestFocus: !widget.kunciPcs,
                    textAlign: TextAlign.center,
                    style: _angkaBaris.copyWith(color: lebihStok ? _merah : null),
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(5)],
                    onSubmitted: (_) {
                      _simpanQty();
                      widget.hargaFocus.requestFocus();
                    },
                    decoration: InputDecoration(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                      filled: widget.kunciPcs,
                      fillColor: AppColors.surfaceAlt,
                    ),
                  ),
                ),
                Text(
                  'stok ${it.stok}',
                  style: TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w600, color: lebihStok ? _merah : AppColors.textSecondary),
                ),
              ],
            ),
            align: Alignment.center,
          ),
          sel(
            _flexHarga,
            TextField(
              controller: _harga,
              focusNode: widget.hargaFocus,
              textAlign: TextAlign.right,
              style: _angkaBaris,
              inputFormatters: [RibuanFormatter()],
              onSubmitted: (_) {
                _simpanHarga();
                widget.onHargaSelesai();
              },
              decoration: InputDecoration(
                prefixText: 'Rp ',
                prefixStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.textSecondary),
                hintText: '0',
                contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                enabledBorder: b.harga <= 0 && adaError
                    ? OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: _merah))
                    : null,
              ),
            ),
            align: Alignment.centerRight,
          ),
          sel(
            _flexTotal,
            Text(rupiah(b.total), style: _angkaBaris),
            align: Alignment.centerRight,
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
        color: nomor.isEven ? AppColors.surfaceAlt : AppColors.surface,
        border: const Border(bottom: BorderSide(color: AppColors.border, width: 0.6)),
      ),
      padding: const EdgeInsets.symmetric(vertical: 6),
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
                        style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700), overflow: TextOverflow.ellipsis),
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
                textAlign: TextAlign.right,
                style: _angkaBaris,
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

class _JudulKotak extends StatelessWidget {
  final String judul;
  final Widget? aksi;

  const _JudulKotak(this.judul, {this.aksi});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
      child: Row(
        children: [
          Text(judul, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textPrimary)),
          const Spacer(),
          if (aksi != null) Flexible(child: aksi!),
        ],
      ),
    );
  }
}

class _BarisRingkas extends StatelessWidget {
  final String label;
  final String nilai;

  const _BarisRingkas(this.label, this.nilai);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          Text(label, style: const TextStyle(fontSize: 13, color: AppColors.textSecondary)),
          const Spacer(),
          Text(nilai, style: _angkaStyle),
        ],
      ),
    );
  }
}

class _TombolBesar extends StatelessWidget {
  final IconData ikon;
  final String label;
  final String? sub;
  final VoidCallback onTap;
  final bool bahaya;

  const _TombolBesar({required this.ikon, required this.label, required this.onTap, this.sub, this.bahaya = false});

  @override
  Widget build(BuildContext context) {
    final warna = bahaya ? _merah : AppColors.accent;
    return Material(
      color: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: const BorderSide(color: AppColors.border),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(ikon, color: warna, size: 26),
            const SizedBox(height: 6),
            Text(label, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: warna)),
            if (sub != null) Text(sub!, style: const TextStyle(fontSize: 11, color: AppColors.textMuted)),
          ],
        ),
      ),
    );
  }
}

/// Poin karyawan bulan berjalan: angka poin + total penjualan; tooltip berisi sisa penjualan ke poin berikutnya.
class _PoinSaya extends StatelessWidget {
  final Map<String, dynamic>? data;

  const _PoinSaya({required this.data});

  @override
  Widget build(BuildContext context) {
    final d = data;
    int n(String k) => (d?[k] as num?)?.toInt() ?? 0;
    final pesan = d == null
        ? 'Poin belum termuat'
        : 'Poin bulan ini dari ${angka(n('jumlah_nota'))} nota lunas/bon\n'
            '1 poin tiap ${rupiah(n('poin_per_nominal'))}\n'
            'Kurang ${rupiah(n('kurang'))} lagi untuk poin berikutnya\n'
            'Nota terhitung setelah dibayar di kasir';
    return Tooltip(
      message: pesan,
      child: Container(
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: AppColors.surface,
          border: Border.all(color: AppColors.border),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.stars_outlined, size: 18, color: AppColors.accent),
            const SizedBox(width: 8),
            Text(
              d == null ? '–' : angka(n('poin')),
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: AppColors.textPrimary,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(width: 4),
            const Text('poin', style: TextStyle(fontSize: 13, color: AppColors.textSecondary)),
            if (d != null) ...[
              const SizedBox(width: 10),
              Container(width: 1, height: 18, color: AppColors.border),
              const SizedBox(width: 10),
              Text(
                rupiah(n('total')),
                style: const TextStyle(fontSize: 13, color: AppColors.textSecondary, fontFeatures: [FontFeature.tabularFigures()]),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
