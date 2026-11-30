import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/auth_provider.dart';
import '../theme/app_theme.dart';
import '../util/format.dart';
import '../widgets/app_table.dart';
import '../widgets/dialogs.dart';

const _angkaStyle = TextStyle(fontSize: 13, fontFeatures: [FontFeature.tabularFigures()]);

const _labelPeran = {'admin': 'Admin', 'kasir': 'Kasir', 'penjualan': 'Penjualan'};

class PoinKaryawan {
  final String id;
  final String nama;
  final String username;
  final String role;
  final bool aktif;
  final int jumlahNota;
  final int total;
  final int poin;
  final int gajiBulanan;
  final int uangHarian;

  const PoinKaryawan({
    required this.id,
    required this.nama,
    required this.username,
    required this.role,
    required this.aktif,
    required this.jumlahNota,
    required this.total,
    required this.poin,
    this.gajiBulanan = 0,
    this.uangHarian = 0,
  });

  factory PoinKaryawan.fromJson(Map<String, dynamic> j) => PoinKaryawan(
        id: j['id'] as String,
        nama: j['nama'] as String,
        username: j['username'] as String,
        role: j['role'] as String,
        aktif: j['aktif'] as bool? ?? true,
        jumlahNota: (j['jumlah_nota'] as num?)?.toInt() ?? 0,
        total: (j['total'] as num?)?.toInt() ?? 0,
        poin: (j['poin'] as num?)?.toInt() ?? 0,
        gajiBulanan: (j['gaji_bulanan'] as num?)?.toInt() ?? 0,
        uangHarian: (j['uang_harian'] as num?)?.toInt() ?? 0,
      );
}

/// Daftar Karyawan: total penjualan tiap akun (pembuat nota) dan poinnya, plus gaji bulanan & uang harian
/// (dipakai Pembukuan untuk sisa gaji dan uang harian). Klik baris untuk mengatur gaji.
/// Poin = total penjualan periode ÷ nominal per poin (dibulatkan ke bawah), diatur di layar ini.
class KaryawanScreen extends ConsumerStatefulWidget {
  const KaryawanScreen({super.key});

  @override
  ConsumerState<KaryawanScreen> createState() => _KaryawanScreenState();
}

class _KaryawanScreenState extends ConsumerState<KaryawanScreen> {
  late DateTimeRange _rentang = _bulanIni();
  bool _loading = false;
  String? _error;
  List<PoinKaryawan> _list = [];
  int _nominal = 0;
  int _totalSemua = 0;
  int _poinSemua = 0;

  static DateTime _hari(DateTime d) => DateTime(d.year, d.month, d.day);

  static DateTimeRange _bulanIni() {
    final now = DateTime.now();
    return DateTimeRange(start: DateTime(now.year, now.month), end: _hari(now));
  }

  static DateTimeRange _bulanLalu() {
    final now = DateTime.now();
    return DateTimeRange(start: DateTime(now.year, now.month - 1), end: DateTime(now.year, now.month, 0));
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
      final data = await ref.read(apiServiceProvider).get('/karyawan/poin', query: {
        'dari': isoTanggal(_rentang.start),
        'sampai': isoTanggal(_rentang.end),
      }) as Map<String, dynamic>;
      if (!mounted) return;
      final r = data['ringkasan'] as Map<String, dynamic>? ?? const {};
      setState(() {
        _nominal = (data['poin_per_nominal'] as num?)?.toInt() ?? 0;
        _list = [for (final k in (data['karyawan'] as List? ?? const [])) PoinKaryawan.fromJson(k as Map<String, dynamic>)];
        _totalSemua = (r['total'] as num?)?.toInt() ?? 0;
        _poinSemua = (r['poin'] as num?)?.toInt() ?? 0;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _setRentang(DateTimeRange r) {
    setState(() => _rentang = r);
    _muat();
  }

  Future<void> _pilihTanggal() async {
    final r = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 1)),
      initialDateRange: _rentang,
      helpText: 'Pilih periode poin',
    );
    if (r != null) _setRentang(r);
  }

  Future<void> _ubahNominal() async {
    final baru = await showDialog<int>(context: context, builder: (_) => _DialogNominal(awal: _nominal));
    if (baru == null || baru == _nominal) return;
    try {
      await ref.read(apiServiceProvider).put('/karyawan/poin', {'poin_per_nominal': baru});
      if (!mounted) return;
      tampilkanInfo(context, 'Poin dihitung ulang: 1 poin tiap ${rupiah(baru)}');
      _muat();
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    }
  }

  Future<void> _aturGaji(PoinKaryawan k) async {
    final hasil = await showDialog<(int, int)>(context: context, builder: (_) => _DialogGaji(karyawan: k));
    if (hasil == null) return;
    try {
      await ref.read(apiServiceProvider).put('/karyawan/${k.id}/gaji', {'gaji_bulanan': hasil.$1, 'uang_harian': hasil.$2});
      if (!mounted) return;
      tampilkanInfo(context, 'Gaji ${k.nama} disimpan');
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
          _barFilter(),
          const SizedBox(height: 16),
          Expanded(child: Panel(child: _isi())),
          const SizedBox(height: 12),
          _footer(),
        ],
      ),
    );
  }

  Widget _barFilter() {
    final label =
        _rentang.start == _rentang.end ? tanggal(_rentang.start) : '${tanggal(_rentang.start)}  –  ${tanggal(_rentang.end)}';
    Widget preset(String teks, DateTimeRange r) {
      final aktif = r.start == _rentang.start && r.end == _rentang.end;
      return TextButton(
        onPressed: aktif ? null : () => _setRentang(r),
        style: TextButton.styleFrom(
          disabledForegroundColor: AppColors.accent,
          textStyle: TextStyle(fontSize: 13, fontWeight: aktif ? FontWeight.w600 : FontWeight.w400),
        ),
        child: Text(teks),
      );
    }

    return Row(
      children: [
        const Text('Periode', style: TextStyle(fontSize: 13, color: AppColors.textSecondary)),
        const SizedBox(width: 8),
        SizedBox(
          height: 40,
          child: OutlinedButton.icon(
            onPressed: _pilihTanggal,
            icon: const Icon(Icons.calendar_today_outlined, size: 16),
            label: Text(label),
          ),
        ),
        const SizedBox(width: 8),
        preset('Bulan ini', _bulanIni()),
        preset('Bulan lalu', _bulanLalu()),
        const Spacer(),
        Text(
          _nominal > 0 ? '1 poin tiap ${rupiah(_nominal)} penjualan' : '',
          style: const TextStyle(fontSize: 13, color: AppColors.textSecondary),
        ),
        const SizedBox(width: 8),
        SizedBox(
          height: 40,
          child: OutlinedButton.icon(
            onPressed: _nominal > 0 ? _ubahNominal : null,
            icon: const Icon(Icons.tune_outlined, size: 16),
            label: const Text('Atur poin'),
          ),
        ),
      ],
    );
  }

  Widget _isi() {
    if (_error != null) {
      return Center(child: TextButton(onPressed: _muat, child: Text('$_error  ·  Coba lagi')));
    }
    if (_loading && _list.isEmpty) return const Center(child: CircularProgressIndicator());
    return AppTable<PoinKaryawan>(
      kolom: const [
        Kolom('Nama', flex: 4),
        Kolom('Username', flex: 3),
        Kolom('Peran', flex: 2),
        Kolom('Gaji bulanan', flex: 3, align: TextAlign.right),
        Kolom('Uang harian', flex: 2, align: TextAlign.right),
        Kolom('Jumlah nota', flex: 2, align: TextAlign.right),
        Kolom('Total penjualan', flex: 3, align: TextAlign.right),
        Kolom('Poin', flex: 2, align: TextAlign.right),
      ],
      rows: _list,
      kosong: 'Belum ada akun karyawan.',
      onTapRow: (k, _) => _aturGaji(k),
      sel: (k, _) {
        final redup = !k.aktif;
        final warna = redup ? AppColors.textMuted : AppColors.textPrimary;
        return [
          Text.rich(
            TextSpan(children: [
              TextSpan(text: k.nama, style: TextStyle(fontWeight: FontWeight.w500, color: warna)),
              if (redup) const TextSpan(text: '  nonaktif', style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
            ]),
            overflow: TextOverflow.ellipsis,
          ),
          Text(k.username, style: TextStyle(fontSize: 13, color: redup ? AppColors.textMuted : AppColors.textSecondary)),
          Text(_labelPeran[k.role] ?? k.role, style: TextStyle(fontSize: 13, color: warna)),
          Text(k.gajiBulanan > 0 ? rupiah(k.gajiBulanan) : 'Atur',
              textAlign: TextAlign.right,
              style: _angkaStyle.copyWith(color: k.gajiBulanan > 0 ? warna : AppColors.textMuted)),
          Text(k.uangHarian > 0 ? rupiah(k.uangHarian) : '-',
              textAlign: TextAlign.right, style: _angkaStyle.copyWith(color: k.uangHarian > 0 ? warna : AppColors.textMuted)),
          Text(angka(k.jumlahNota), textAlign: TextAlign.right, style: _angkaStyle.copyWith(color: warna)),
          Text(rupiah(k.total), textAlign: TextAlign.right, style: _angkaStyle.copyWith(color: warna)),
          Text(
            angka(k.poin),
            textAlign: TextAlign.right,
            style: _angkaStyle.copyWith(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: k.poin > 0 && !redup ? AppColors.accent : AppColors.textMuted,
            ),
          ),
        ];
      },
    );
  }

  Widget _footer() {
    Widget stat(String label, String nilai, {Color? warna}) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(label, style: const TextStyle(fontSize: 12.5, color: AppColors.textMuted)),
            const SizedBox(width: 8),
            Text(nilai, style: _angkaStyle.copyWith(fontSize: 15, fontWeight: FontWeight.w600, color: warna ?? AppColors.textPrimary)),
          ],
        );
    return Panel(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          stat('Total penjualan', rupiah(_totalSemua)),
          const SizedBox(width: 32),
          stat('Total poin', angka(_poinSemua), warna: AppColors.accent),
          const SizedBox(width: 32),
          const Expanded(
            child: Text(
              'Dihitung dari nota lunas dan bon atas nama pembuat nota. Nota menunggu, batal, dan terhapus tidak dihitung',
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: AppColors.textMuted),
            ),
          ),
          if (_loading) const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
        ],
      ),
    );
  }
}

class _DialogNominal extends StatefulWidget {
  final int awal;

  const _DialogNominal({required this.awal});

  @override
  State<_DialogNominal> createState() => _DialogNominalState();
}

class _DialogNominalState extends State<_DialogNominal> {
  late final _ctrl = TextEditingController(text: angka(widget.awal));
  String? _error;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _simpan() {
    final n = parseRupiah(_ctrl.text);
    if (n < 1000) {
      setState(() => _error = 'Minimal Rp 1.000');
      return;
    }
    Navigator.pop(context, n);
  }

  @override
  Widget build(BuildContext context) {
    return FormDialog(
      judul: 'Atur poin karyawan',
      onAksi: _simpan,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FieldBaris(
            label: '1 poin tiap',
            child: TextField(
              controller: _ctrl,
              autofocus: true,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly, RibuanFormatter()],
              onSubmitted: (_) => _simpan(),
              decoration: InputDecoration(prefixText: 'Rp ', isDense: true, errorText: _error),
            ),
          ),
          const Text(
            'Berlaku untuk semua periode, termasuk penjualan lama.',
            style: TextStyle(fontSize: 12.5, color: AppColors.textMuted),
          ),
        ],
      ),
    );
  }
}

class _DialogGaji extends StatefulWidget {
  final PoinKaryawan karyawan;

  const _DialogGaji({required this.karyawan});

  @override
  State<_DialogGaji> createState() => _DialogGajiState();
}

class _DialogGajiState extends State<_DialogGaji> {
  late final _gaji = TextEditingController(text: widget.karyawan.gajiBulanan > 0 ? angka(widget.karyawan.gajiBulanan) : '');
  late final _harian = TextEditingController(text: widget.karyawan.uangHarian > 0 ? angka(widget.karyawan.uangHarian) : '');

  @override
  void dispose() {
    _gaji.dispose();
    _harian.dispose();
    super.dispose();
  }

  void _simpan() => Navigator.pop(context, (parseRupiah(_gaji.text), parseRupiah(_harian.text)));

  @override
  Widget build(BuildContext context) {
    final fmt = [FilteringTextInputFormatter.digitsOnly, RibuanFormatter()];
    return FormDialog(
      judul: 'Gaji ${widget.karyawan.nama}',
      onAksi: _simpan,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FieldBaris(
            label: 'Gaji bulanan',
            child: TextField(
              controller: _gaji,
              autofocus: true,
              inputFormatters: fmt,
              decoration: const InputDecoration(prefixText: 'Rp ', isDense: true),
            ),
          ),
          FieldBaris(
            label: 'Uang harian',
            child: TextField(
              controller: _harian,
              inputFormatters: fmt,
              onSubmitted: (_) => _simpan(),
              decoration: const InputDecoration(prefixText: 'Rp ', isDense: true),
            ),
          ),
          const Text(
            'Gaji bulanan jadi batas Bon dan Ambil Gaji di Pembukuan. Uang harian jadi isian awal saat absen harian.',
            style: TextStyle(fontSize: 12.5, color: AppColors.textMuted),
          ),
        ],
      ),
    );
  }
}
