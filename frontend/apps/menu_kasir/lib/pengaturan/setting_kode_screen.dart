import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../util/cetak.dart' show barcodeTerbaca;
import '../providers/auth_provider.dart';
import '../tampilan/barcode_strip.dart';
import '../theme/app_theme.dart';
import '../widgets/dialogs.dart';
import 'pengaturan_toko.dart' show KartuPengaturan;

const _mono = TextStyle(fontFamily: 'Consolas', fontFeatures: [FontFeature.tabularFigures()]);
const _tinta = Color(0xFF111827);
const _kertas = Color(0xFFFBFBF8);

/// Satu segmen barcode stok, berurutan seperti tercetak di label.
class _Segmen {
  final String kunci;
  final String label;
  final String singkat; // nama pendek di uraian label
  final String contoh; // kode contoh untuk pratinjau (data PDF: Kampas Rem, ALL NEW AVANZA, @555, Tiga Berlian)
  final bool diNota;
  final int min;
  final int maks;

  const _Segmen(this.kunci, this.label, this.singkat, this.contoh, {this.diNota = true, this.min = 1, this.maks = 5});
}

const _segmen = [
  _Segmen('produk', 'Nama produk', 'Produk', 'KRA'),
  _Segmen('mobil', 'Mobil', 'Mobil', 'AN'),
  _Segmen('merk', 'Merk', 'Merk', 'G5'),
  _Segmen('sales', 'Sales', 'Sales', 'TB', diNota: false),
  _Segmen('acak', 'Kode acak', 'Acak', 'X7', diNota: false, min: 0, maks: 4),
];

const _labelJenis = {'produk': 'nama produk', 'mobil': 'mobil', 'merk': 'merk', 'sales': 'sales'};

/// Sama dengan `pas` di backend: potong, atau tambah "0" di belakang.
String _pas(String kode, int n) => kode.length >= n ? kode.substring(0, n) : kode.padRight(n, '0');

/// Setting Kode: panjang tiap segmen barcode stok (produk + mobil + merk + sales + acak).
/// Nota customer hanya mencetak produk + mobil + merk.
/// Aturan barcode stok (panjang kode per bagian + kode lama + contoh label). Tampil di Pengaturan Umum.
class AturanBarcode extends ConsumerStatefulWidget {
  const AturanBarcode({super.key});

  @override
  ConsumerState<AturanBarcode> createState() => _AturanBarcodeState();
}

class _AturanBarcodeState extends ConsumerState<AturanBarcode> {
  Map<String, int> _tersimpan = {};
  Map<String, int> _panjang = {};
  Map<String, int> _tidakPas = {};
  // Kode awal merk asli/ori (default G), boleh lebih dari satu (mis. GA): dipilih acak. Hanya untuk merk.
  String _hurufTersimpan = 'G';
  final _huruf = TextEditingController(text: 'G');
  bool _loading = true;
  bool _menyimpan = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _muat();
  }

  @override
  void dispose() {
    _huruf.dispose();
    super.dispose();
  }

  void _terapkan(Map<String, dynamic> d) {
    final a = d['aturan'] as Map<String, dynamic>;
    final p = {for (final s in _segmen) s.kunci: (a[s.kunci] as num).toInt()};
    _tersimpan = Map.of(p);
    _panjang = p;
    _tidakPas = {
      for (final e in (d['kode_tidak_pas'] as Map<String, dynamic>? ?? const {}).entries)
        e.key: (e.value as num).toInt()
    };
    _hurufTersimpan = (a['huruf_asli'] as String?) ?? 'G';
    _huruf.text = _hurufTersimpan;
  }

  Future<void> _muat() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final d = await ref.read(apiServiceProvider).get('/setting/barcode') as Map<String, dynamic>;
      if (mounted) setState(() => _terapkan(d));
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String get _hurufIsi => _huruf.text.trim().toUpperCase();

  bool get _berubah => _segmen.any((s) => _panjang[s.kunci] != _tersimpan[s.kunci]) || _hurufIsi != _hurufTersimpan;

  int _jumlah(Iterable<_Segmen> seg) => seg.fold(0, (n, s) => n + (_panjang[s.kunci] ?? 0));

  Future<void> _simpan() async {
    if (_hurufIsi.isEmpty) return tampilkanError(context, 'Isi minimal 1 kode awal merk asli/ori');
    final hurufBerubah = _hurufIsi != _hurufTersimpan;
    setState(() => _menyimpan = true);
    try {
      final d = await ref.read(apiServiceProvider).put('/setting/barcode', {..._panjang, 'huruf_asli': _hurufIsi})
          as Map<String, dynamic>;
      if (!mounted) return;
      setState(() => _terapkan(d));
      tampilkanInfo(
          context,
          hurufBerubah
              ? 'Aturan disimpan. Kode merk lama bisa disesuaikan lewat "Samakan kode lama"'
              : 'Aturan disimpan, berlaku untuk stok yang masuk berikutnya');
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    } finally {
      if (mounted) setState(() => _menyimpan = false);
    }
  }

  Future<void> _samakan() async {
    final ok = await konfirmasi(
      context,
      judul: 'Samakan kode lama?',
      pesan: 'Kode nama yang panjangnya belum sesuai aturan dibuat ulang otomatis. '
          'Barcode yang sudah tercetak di label tidak berubah dan tetap bisa di-scan.',
      ya: 'Samakan',
    );
    if (!ok) return;
    try {
      final d = await ref.read(apiServiceProvider).post('/setting/barcode/samakan') as Map<String, dynamic>;
      final diubah = (d['diubah'] as Map<String, dynamic>).values.fold<int>(0, (n, v) => n + (v as num).toInt());
      if (!mounted) return;
      tampilkanInfo(context, diubah == 0 ? 'Semua kode sudah sesuai' : '$diubah kode diperbarui');
      _muat();
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading && _panjang.isEmpty) {
      return const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()));
    }
    if (_error != null) return Center(child: TextButton(onPressed: _muat, child: Text('$_error  ·  Coba lagi')));

    final pengaturan = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        KartuPengaturan(
          ikon: Icons.qr_code_2_outlined,
          judul: 'Aturan barcode stok',
          keterangan: 'Barcode tiap stok masuk disusun dari kode di Daftar Nama, dengan panjang tetap per bagian',
          child: _aturan(),
        ),
        const SizedBox(height: 16),
        KartuPengaturan(
          ikon: Icons.verified_outlined,
          judul: 'Kode merk asli/ori',
          keterangan: 'Merk yang namanya mengandung asli / original / ori / genuine, kodenya diawali huruf ini. '
              'Bisa lebih dari satu, mis. GA: kode otomatis diawali G atau A secara acak. '
              'Merk lain tidak boleh diawali huruf-huruf ini. Hanya berlaku untuk merk',
          child: _kodeAsli(),
        ),
        const SizedBox(height: 16),
        KartuPengaturan(
          ikon: Icons.history_outlined,
          judul: 'Kode lama',
          keterangan: 'Kode yang panjangnya beda dipotong atau ditambah 0 saat menyusun barcode',
          child: _kodeLama(),
        ),
      ],
    );
    final contoh = _Contoh(panjang: _panjang, huruf: (_hurufIsi.isEmpty ? _hurufTersimpan : _hurufIsi)[0]);

    // Tanpa scroll sendiri: ditaruh di dalam ListView Pengaturan Umum.
    return LayoutBuilder(
      builder: (context, c) => c.maxWidth >= 1040
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: pengaturan),
                const SizedBox(width: 24),
                SizedBox(width: 440, child: contoh),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [contoh, const SizedBox(height: 16), pengaturan],
            ),
    );
  }

  Widget _aturan() {
    final nota = _segmen.where((s) => s.diNota);
    final label = _segmen.where((s) => !s.diNota);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _KepalaKelompok(judul: 'Tercetak di nota', jumlah: _jumlah(nota)),
        for (final s in nota) _baris(s),
        const SizedBox(height: 16),
        _KepalaKelompok(judul: 'Hanya di label', jumlah: _jumlah(label)),
        for (final s in label) _baris(s),
        const SizedBox(height: 16),
        const Divider(height: 1, thickness: 1, color: AppColors.border),
        const SizedBox(height: 16),
        Row(
          children: [
            const Text('Total ', style: TextStyle(fontSize: 13.5, color: AppColors.textSecondary)),
            Text('${_jumlah(_segmen)}', style: _mono.copyWith(fontSize: 15, fontWeight: FontWeight.w600)),
            const Text(' karakter', style: TextStyle(fontSize: 13.5, color: AppColors.textSecondary)),
            const Spacer(),
            if (_berubah) ...[
              TextButton(
                onPressed: _menyimpan
                    ? null
                    : () => setState(() {
                          _panjang = Map.of(_tersimpan);
                          _huruf.text = _hurufTersimpan;
                        }),
                child: const Text('Batal'),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: _menyimpan ? null : _simpan,
                child: _menyimpan
                    ? const SizedBox(
                        width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Text('Simpan'),
              ),
            ] else
              const SizedBox(
                height: 40,
                child: Center(child: Text('Tersimpan', style: TextStyle(fontSize: 13, color: AppColors.textMuted))),
              ),
          ],
        ),
      ],
    );
  }

  Widget _baris(_Segmen s) {
    final n = _panjang[s.kunci] ?? 0;
    return SizedBox(
      height: 44,
      child: Row(
        children: [
          Expanded(child: Text(s.label, style: const TextStyle(fontSize: 14))),
          if (s.min == 0 && n == 0)
            const Padding(
              padding: EdgeInsets.only(right: 12),
              child: Text('tidak dipakai', style: TextStyle(fontSize: 12.5, color: AppColors.textMuted)),
            ),
          _Stepper(
            nilai: n,
            min: s.min,
            maks: s.maks,
            onUbah: (v) => setState(() => _panjang = {..._panjang, s.kunci: v}),
          ),
        ],
      ),
    );
  }

  Widget _kodeAsli() => Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Kode awal merk asli/ori', style: TextStyle(fontSize: 14)),
                if (_hurufIsi.length > 1)
                  Text('Dipilih acak: ${_hurufIsi.split('').join(' / ')}',
                      style: const TextStyle(fontSize: 12.5, color: AppColors.textMuted)),
              ],
            ),
          ),
          SizedBox(
            width: 150,
            child: TextField(
              controller: _huruf,
              textAlign: TextAlign.center,
              textCapitalization: TextCapitalization.characters,
              style: _mono.copyWith(fontSize: 15, fontWeight: FontWeight.w600),
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp('[A-Za-z0-9]')),
                // Huruf besar & tanpa huruf kembar (G, A, ... masing-masing sekali).
                TextInputFormatter.withFunction((lama, v) {
                  final unik = <String>{...v.text.toUpperCase().split('')}.join();
                  if (unik.length > 10) return lama;
                  return v.copyWith(
                      text: unik, selection: TextSelection.collapsed(offset: v.selection.end.clamp(0, unik.length)));
                }),
              ],
              decoration: const InputDecoration(isDense: true, hintText: 'mis. GA'),
              onChanged: (_) => setState(() {}),
            ),
          ),
        ],
      );

  Widget _kodeLama() {
    final ada = _tidakPas.entries.where((e) => e.value > 0).toList();
    return Row(
      children: [
        Expanded(
          child: ada.isEmpty
              ? const Text('Semua kode sudah sesuai', style: TextStyle(fontSize: 13.5, color: AppColors.textSecondary))
              : Text.rich(
                  TextSpan(children: [
                    const TextSpan(text: 'Belum sesuai  ', style: TextStyle(color: AppColors.textSecondary)),
                    for (final (i, e) in ada.indexed) ...[
                      if (i > 0) const TextSpan(text: ',  ', style: TextStyle(color: AppColors.textMuted)),
                      TextSpan(text: '${e.value}', style: _mono.copyWith(fontWeight: FontWeight.w600)),
                      TextSpan(text: ' ${_labelJenis[e.key] ?? e.key}'),
                    ],
                  ]),
                  style: const TextStyle(fontSize: 13.5, color: AppColors.textPrimary),
                ),
        ),
        const SizedBox(width: 12),
        Tooltip(
          message: _berubah ? 'Simpan aturan dulu' : '',
          child: OutlinedButton.icon(
            onPressed: ada.isEmpty || _berubah ? null : _samakan,
            icon: const Icon(Icons.sync, size: 18),
            label: const Text('Samakan kode lama'),
          ),
        ),
      ],
    );
  }
}

class _KepalaKelompok extends StatelessWidget {
  final String judul;
  final int jumlah;

  const _KepalaKelompok({required this.judul, required this.jumlah});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Row(
          children: [
            Text(judul,
                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: AppColors.textSecondary)),
            const Spacer(),
            Text('$jumlah karakter', style: _mono.copyWith(fontSize: 12, color: AppColors.textMuted)),
          ],
        ),
      );
}

/// Kontrol − angka + dalam satu bingkai, tinggi 32.
class _Stepper extends StatelessWidget {
  final int nilai;
  final int min;
  final int maks;
  final ValueChanged<int> onUbah;

  const _Stepper({required this.nilai, required this.min, required this.maks, required this.onUbah});

  @override
  Widget build(BuildContext context) {
    Widget tombol(IconData ikon, String tip, int? ke) => SizedBox(
          width: 32,
          height: 32,
          child: IconButton(
            tooltip: tip,
            padding: EdgeInsets.zero,
            iconSize: 16,
            color: AppColors.textSecondary,
            onPressed: ke == null ? null : () => onUbah(ke),
            icon: Icon(ikon),
          ),
        );
    return Container(
      height: 32,
      decoration: BoxDecoration(border: Border.all(color: AppColors.border), borderRadius: BorderRadius.circular(8)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          tombol(Icons.remove, 'Kurangi', nilai > min ? nilai - 1 : null),
          SizedBox(
            width: 28,
            child: Text('$nilai',
                textAlign: TextAlign.center, style: _mono.copyWith(fontSize: 14, fontWeight: FontWeight.w600)),
          ),
          tombol(Icons.add, 'Tambah', nilai < maks ? nilai + 1 : null),
        ],
      ),
    );
  }
}

/// Momen layar ini: label stok 60×30 mm dengan Code128 asli, uraian segmennya,
/// lalu potongan nota yang hanya mencetak bagian depan.
class _Contoh extends StatelessWidget {
  final Map<String, int> panjang;
  final String huruf; // kode awal merk asli/ori (contoh merk "@555 Asli")

  const _Contoh({required this.panjang, required this.huruf});

  @override
  Widget build(BuildContext context) {
    final aktif = [
      for (final s in _segmen)
        if ((panjang[s.kunci] ?? 0) > 0) s
    ];
    String kode(_Segmen s) => _pas(s.kunci == 'merk' ? '${huruf}5' : s.contoh, panjang[s.kunci]!);
    final penuh = aktif.map(kode).join();
    final depan = aktif.where((s) => s.diNota).map(kode).join();
    final belakang = aktif.where((s) => !s.diNota).map(kode).join();

    return Container(
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
      decoration: BoxDecoration(
        color: AppColors.surfaceAlt,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Label stok',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: AppColors.textSecondary)),
          const SizedBox(height: 12),
          Center(child: _Stiker(kode: penuh)),
          const SizedBox(height: 16),
          Center(child: _Uraian(segmen: aktif, kode: kode)),
          const SizedBox(height: 24),
          const Text('Nota customer',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: AppColors.textSecondary)),
          const SizedBox(height: 12),
          Center(child: _Nota(tercetak: depan, disembunyikan: belakang)),
        ],
      ),
    );
  }
}

/// Stiker label seperti hasil cetakLabel: nama produk, kode barcode, barcode, nama mobil (rak tidak dicetak).
class _Stiker extends StatelessWidget {
  final String kode;

  const _Stiker({required this.kode});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 320,
      height: 160,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
      decoration: BoxDecoration(
        color: _kertas,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: AppColors.border),
        boxShadow: const [BoxShadow(color: Color(0x0F000000), blurRadius: 8, offset: Offset(0, 2))],
      ),
      child: Column(
        children: [
          const Text('Kampas Rem @555', style: TextStyle(color: _tinta, fontSize: 13, fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          Text(barcodeTerbaca(kode), style: _mono.copyWith(color: _tinta, fontSize: 12, letterSpacing: 1.5)),
          const SizedBox(height: 4),
          Expanded(child: BarcodeStrip(kode, warna: _tinta)),
          const SizedBox(height: 4),
          const Text('AVZ 12', style: TextStyle(color: _tinta, fontSize: 11)),
        ],
      ),
    );
  }
}

/// Uraian kode di bawah stiker: tiap segmen dengan garis kurung dan namanya.
class _Uraian extends StatelessWidget {
  final List<_Segmen> segmen;
  final String Function(_Segmen) kode;

  const _Uraian({required this.segmen, required this.kode});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (i, s) in segmen.indexed) ...[
          if (i > 0) const SizedBox(width: 8),
          IntrinsicWidth(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  kode(s),
                  textAlign: TextAlign.center,
                  style: _mono.copyWith(
                    fontSize: 16,
                    letterSpacing: 1.5,
                    fontWeight: FontWeight.w600,
                    color: s.diNota ? AppColors.textPrimary : AppColors.textMuted,
                  ),
                ),
                const SizedBox(height: 4),
                Container(
                  height: 4,
                  decoration: BoxDecoration(
                    border: Border(
                      left: BorderSide(color: s.diNota ? AppColors.textSecondary : AppColors.textMuted),
                      right: BorderSide(color: s.diNota ? AppColors.textSecondary : AppColors.textMuted),
                      bottom: BorderSide(color: s.diNota ? AppColors.textSecondary : AppColors.textMuted),
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Text(s.singkat,
                    textAlign: TextAlign.center, style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted)),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

/// Potongan nota termal 80 mm: hanya bagian depan barcode yang tercetak.
class _Nota extends StatelessWidget {
  final String tercetak;
  final String disembunyikan;

  const _Nota({required this.tercetak, required this.disembunyikan});

  @override
  Widget build(BuildContext context) {
    final teks = _mono.copyWith(color: _tinta, fontSize: 12.5);
    return Container(
      width: 320,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Kampas Rem @555', style: teks.copyWith(fontWeight: FontWeight.w600)),
          const SizedBox(height: 2),
          Row(
            children: [
              Text(tercetak, style: teks.copyWith(fontSize: 11.5, letterSpacing: 1)),
              if (disembunyikan.isNotEmpty) ...[
                const SizedBox(width: 12),
                Text.rich(TextSpan(children: [
                  TextSpan(
                    text: disembunyikan,
                    style: _mono.copyWith(
                        fontSize: 11.5,
                        letterSpacing: 1,
                        color: AppColors.textMuted,
                        decoration: TextDecoration.lineThrough),
                  ),
                  const TextSpan(text: '  tidak dicetak', style: TextStyle(fontSize: 11.5, color: AppColors.textMuted)),
                ])),
              ],
            ],
          ),
          const SizedBox(height: 2),
          Row(
            children: [
              Expanded(child: Text('1 x 185.000', style: teks)),
              Text('185.000', style: teks),
            ],
          ),
        ],
      ),
    );
  }
}
