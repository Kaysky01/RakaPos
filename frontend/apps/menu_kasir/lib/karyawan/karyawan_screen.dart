import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/auth_provider.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../util/format.dart';
import '../widgets/app_table.dart';
import '../widgets/dialogs.dart';
import 'dialog_karyawan.dart';
import 'setting_poin.dart';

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
  final String? pekerjaan;
  final String? tanggalMasuk;
  final bool punyaAkun;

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
    this.pekerjaan,
    this.tanggalMasuk,
    this.punyaAkun = true,
  });

  String get pekerjaanLabel => (pekerjaan ?? '').trim().isNotEmpty ? pekerjaan! : (_labelPeran[role] ?? role);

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
        pekerjaan: j['pekerjaan'] as String?,
        tanggalMasuk: j['tanggal_masuk'] as String?,
        punyaAkun: j['punya_akun'] as bool? ?? true,
      );
}

/// Daftar Karyawan (PDF hal. 57–59): karyawan toko (dengan atau tanpa akun login), pekerjaan, tanggal masuk, gaji,
/// total penjualan & point periode. Klik baris → Buka / Edit / Hapus. Point menurut Setting sistem point.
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
  String _keterangan = '';
  bool _poinAktif = true;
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
        _keterangan = data['keterangan'] as String? ?? '';
        _poinAktif = data['poin_aktif'] as bool? ?? true;
        _list = [
          for (final k in (data['karyawan'] as List? ?? const [])) PoinKaryawan.fromJson(k as Map<String, dynamic>)
        ];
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

  Future<void> _settingPoin() async {
    if (await dialogSettingPoin(context, ref.read(apiServiceProvider)) && mounted) {
      tampilkanInfo(context, 'Setting sistem point disimpan');
      _muat();
    }
  }

  ApiService get _api => ref.read(apiServiceProvider);

  Future<void> _tambah() async {
    if (await dialogFormKaryawan(context, _api) && mounted) {
      tampilkanInfo(context, 'Karyawan ditambahkan');
      _muat();
    }
  }

  Future<void> _menu(PoinKaryawan k, Offset posisi) async {
    final aksi = await menuAksi(context, posisi, [('buka', 'Buka'), ('edit', 'Edit'), ('hapus', 'Hapus')]);
    if (!mounted || aksi == null) return;
    switch (aksi) {
      case 'buka':
        if (await dialogBukaKaryawan(context, _api, k.id) && mounted) _muat();
      case 'edit':
        try {
          final d = await _api.get('/karyawan/${k.id}') as Map<String, dynamic>;
          if (!mounted) return;
          if (await dialogFormKaryawan(context, _api, data: d) && mounted) {
            tampilkanInfo(context, 'Data ${k.nama} disimpan');
            _muat();
          }
        } catch (e) {
          if (mounted) tampilkanError(context, e);
        }
      case 'hapus':
        if (k.punyaAkun) {
          tampilkanError(context, '${k.nama} punya akun login: hapus akunnya di Setting Daftar Akun');
          return;
        }
        if (!await konfirmasiHapus(context, judul: 'Hapus karyawan ${k.nama}?') || !mounted) return;
        try {
          await _api.delete('/karyawan/${k.id}');
          if (!mounted) return;
          tampilkanInfo(context, '${k.nama} dihapus');
          _muat();
        } catch (e) {
          if (mounted) tampilkanError(context, e);
        }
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
    final label = _rentang.start == _rentang.end
        ? tanggal(_rentang.start)
        : '${tanggal(_rentang.start)}  –  ${tanggal(_rentang.end)}';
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
        SizedBox(
          height: 40,
          child: FilledButton.icon(
            onPressed: _tambah,
            icon: const Icon(Icons.person_add_alt_1, size: 18),
            label: const Text('Tambah Karyawan'),
          ),
        ),
        const SizedBox(width: 20),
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
          _poinAktif ? _keterangan : 'Sistem point dimatikan',
          style: const TextStyle(fontSize: 13, color: AppColors.textSecondary),
        ),
        const SizedBox(width: 8),
        SizedBox(
          height: 40,
          child: OutlinedButton.icon(
            onPressed: _settingPoin,
            icon: const Icon(Icons.tune_outlined, size: 16),
            label: const Text('Setting sistem point'),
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
        Kolom('Pekerjaan', flex: 3),
        Kolom('Tanggal Masuk Kerja', flex: 3),
        Kolom('Akun login', flex: 3),
        Kolom('Gaji bulanan', flex: 3, align: TextAlign.right),
        Kolom('Jumlah nota', flex: 2, align: TextAlign.right),
        Kolom('Total penjualan', flex: 3, align: TextAlign.right),
        Kolom('Poin', flex: 2, align: TextAlign.right),
      ],
      rows: _list,
      kosong: 'Belum ada karyawan. Klik Tambah Karyawan.',
      onTapRow: _menu,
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
          Text(k.pekerjaanLabel, style: TextStyle(fontSize: 13, color: warna)),
          Text(k.tanggalMasuk == null ? '-' : tanggal(k.tanggalMasuk), style: _angkaStyle.copyWith(color: warna)),
          Text(
            k.punyaAkun ? '${k.username} · ${_labelPeran[k.role] ?? k.role}' : 'Belum ada',
            overflow: TextOverflow.ellipsis,
            style:
                TextStyle(fontSize: 13, color: k.punyaAkun && !redup ? AppColors.textSecondary : AppColors.textMuted),
          ),
          Text(k.gajiBulanan > 0 ? rupiah(k.gajiBulanan) : '-',
              textAlign: TextAlign.right,
              style: _angkaStyle.copyWith(color: k.gajiBulanan > 0 ? warna : AppColors.textMuted)),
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
            Text(nilai,
                style: _angkaStyle.copyWith(
                    fontSize: 15, fontWeight: FontWeight.w600, color: warna ?? AppColors.textPrimary)),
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
