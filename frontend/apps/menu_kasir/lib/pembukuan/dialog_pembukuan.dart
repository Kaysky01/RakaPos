import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../laporan/ui.dart';
import '../providers/auth_provider.dart';
import '../theme/app_theme.dart';
import '../util/format.dart';
import '../widgets/dialogs.dart';

final _ribuan = [FilteringTextInputFormatter.digitsOnly, RibuanFormatter()];

/// Dasar dialog simpan: menjalankan [kirim], menampilkan error di dialog, menutup dengan true kalau berhasil.
mixin _Simpan<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  bool loading = false;

  Future<void> simpan(Future<void> Function() kirim, {String? konfirmasiJudul, String? konfirmasiPesan}) async {
    if (konfirmasiJudul != null) {
      final ok = await konfirmasi(context, judul: konfirmasiJudul, pesan: konfirmasiPesan);
      if (!ok || !mounted) return;
    }
    setState(() => loading = true);
    try {
      await kirim();
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }
}

// ---------------------------------------------------------------- Pengeluaran harian

class TambahPengeluaranDialog extends ConsumerStatefulWidget {
  const TambahPengeluaranDialog({super.key});

  @override
  ConsumerState<TambahPengeluaranDialog> createState() => _TambahPengeluaranDialogState();
}

class _TambahPengeluaranDialogState extends ConsumerState<TambahPengeluaranDialog> with _Simpan {
  final _ket = TextEditingController();
  final _jumlah = TextEditingController();
  String _metode = 'cash';

  @override
  void dispose() {
    _ket.dispose();
    _jumlah.dispose();
    super.dispose();
  }

  void _kirim() => simpan(() => ref.read(apiServiceProvider).post('/pengeluaran', {
        'keterangan': _ket.text.trim(),
        'jumlah': parseRupiah(_jumlah.text),
        'metode': _metode,
      }));

  @override
  Widget build(BuildContext context) => FormDialog(
        judul: 'Tambah Pengeluaran Harian',
        labelAksi: 'Tambah',
        loading: loading,
        onAksi: _kirim,
        child: Column(
          children: [
            FieldBaris(
              label: 'Pengeluaran',
              child: TextField(
                  controller: _ket,
                  autofocus: true,
                  decoration: const InputDecoration(hintText: 'mis. Bayar listrik', isDense: true)),
            ),
            FieldBaris(
              label: 'Jumlah',
              child: TextField(
                controller: _jumlah,
                inputFormatters: _ribuan,
                onSubmitted: (_) => _kirim(),
                decoration: const InputDecoration(prefixText: 'Rp ', isDense: true),
              ),
            ),
            FieldBaris(
                label: 'Metode pembayaran',
                child: PilihMetode(nilai: _metode, onChanged: (m) => setState(() => _metode = m))),
          ],
        ),
      );
}

// ---------------------------------------------------------------- Karyawan

class KaryawanPilihan {
  final String id;
  final String nama;
  final String pekerjaan;
  final int gajiBulanan;
  final int uangHarian;
  final int sisaGaji;
  final bool? hadirHariIni; // null = belum diabsen
  final String? ijin;

  const KaryawanPilihan(this.id, this.nama, this.pekerjaan, this.gajiBulanan, this.uangHarian, this.sisaGaji,
      this.hadirHariIni, this.ijin);

  factory KaryawanPilihan.dari(Map<String, dynamic> j) {
    final absen = j['absen_hari_ini'] as Map<String, dynamic>?;
    return KaryawanPilihan(j['id'] as String, j['nama'] as String, '${j['pekerjaan']}', nInt(j['gaji_bulanan']),
        nInt(j['uang_harian']), nInt(j['sisa_gaji']), absen?['hadir'] as bool?, absen?['ijin'] as String?);
  }
}

Future<List<KaryawanPilihan>> _muatKaryawan(WidgetRef ref) async {
  final d = await ref.read(apiServiceProvider).get('/pengeluaran-karyawan/karyawan');
  return [for (final k in daftar(d)) KaryawanPilihan.dari(k)];
}

/// Popup Tambah Bon Karyawan (jenis 'bon') / Ambil Gaji Bulanan Karyawan (jenis 'gaji').
class BonGajiDialog extends ConsumerStatefulWidget {
  final String jenis;

  const BonGajiDialog({super.key, required this.jenis});

  @override
  ConsumerState<BonGajiDialog> createState() => _BonGajiDialogState();
}

class _BonGajiDialogState extends ConsumerState<BonGajiDialog> with _Simpan {
  List<KaryawanPilihan>? _list;
  KaryawanPilihan? _pilih;
  final _jumlah = TextEditingController();
  String _metode = 'cash';

  bool get _gaji => widget.jenis == 'gaji';

  @override
  void initState() {
    super.initState();
    _muatKaryawan(ref).then((l) {
      if (mounted) setState(() => _list = l);
    }).catchError((Object e) {
      if (mounted) tampilkanError(context, e);
    });
  }

  @override
  void dispose() {
    _jumlah.dispose();
    super.dispose();
  }

  void _kirim() {
    final k = _pilih;
    final n = parseRupiah(_jumlah.text);
    if (k == null) return tampilkanError(context, 'Pilih karyawan');
    if (n < 1) return tampilkanError(context, 'Isi jumlah');
    simpan(
      () => ref.read(apiServiceProvider).post('/pengeluaran-karyawan', {
        'karyawan_id': k.id,
        'jenis': widget.jenis,
        'jumlah': n,
        'metode': _metode,
      }),
      konfirmasiJudul: 'Apakah sudah benar?',
      konfirmasiPesan: '${_gaji ? 'Ambil gaji' : 'Bon'} ${k.nama} ${rupiah(n)} (${labelMetode(_metode)})',
    );
  }

  @override
  Widget build(BuildContext context) {
    final k = _pilih;
    return FormDialog(
      judul: _gaji ? 'Ambil Gaji Bulanan Karyawan' : 'Tambah Bon Karyawan',
      labelAksi: 'Tambah',
      loading: loading,
      onAksi: _list == null ? null : _kirim,
      child: _list == null
          ? const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                FieldBaris(
                  label: 'Karyawan',
                  child: DropdownButtonFormField<KaryawanPilihan>(
                    initialValue: k,
                    isDense: true,
                    hint: const Text('Pilih karyawan'),
                    items: [
                      for (final x in _list!) DropdownMenuItem(value: x, child: Text('${x.nama}  ·  ${x.pekerjaan}'))
                    ],
                    onChanged: (v) => setState(() => _pilih = v),
                  ),
                ),
                FieldBaris(
                  label: 'Sisa gaji',
                  child: Text(
                    k == null
                        ? '-'
                        : k.gajiBulanan <= 0
                            ? 'Gaji bulanan belum diatur'
                            : '${rupiah(k.sisaGaji < 0 ? 0 : k.sisaGaji)}  dari ${rupiah(k.gajiBulanan)}',
                    style: angkaStyle.copyWith(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: k != null && k.gajiBulanan <= 0 ? const Color(0xFFB45309) : AppColors.textPrimary,
                    ),
                  ),
                ),
                FieldBaris(
                  label: _gaji ? 'Ambil gaji' : 'Jumlah bon',
                  child: TextField(
                    controller: _jumlah,
                    inputFormatters: _ribuan,
                    onSubmitted: (_) => _kirim(),
                    decoration: const InputDecoration(prefixText: 'Rp ', isDense: true),
                  ),
                ),
                FieldBaris(
                    label: 'Metode pembayaran',
                    child: PilihMetode(nilai: _metode, onChanged: (m) => setState(() => _metode = m))),
                const Text(
                  'Sisa gaji = gaji bulanan − bon − gaji yang sudah diambil bulan ini. Atur gaji di Daftar Karyawan.',
                  style: TextStyle(fontSize: 12, color: AppColors.textMuted),
                ),
              ],
            ),
    );
  }
}

/// Popup Uang Gaji Harian Karyawan: daftar hadir hari ini + uang harian bagi yang hadir.
/// Karyawan yang tidak hadir dicatat beserta ijinnya (tanpa uang harian).
class UangHarianDialog extends ConsumerStatefulWidget {
  const UangHarianDialog({super.key});

  @override
  ConsumerState<UangHarianDialog> createState() => _UangHarianDialogState();
}

class _UangHarianDialogState extends ConsumerState<UangHarianDialog> with _Simpan {
  List<KaryawanPilihan>? _list;
  final _hadir = <String, bool>{};
  final _jumlah = <String, TextEditingController>{};
  final _ijin = <String, TextEditingController>{};
  String _metode = 'cash';

  @override
  void initState() {
    super.initState();
    _muatKaryawan(ref).then((l) {
      if (!mounted) return;
      setState(() {
        _list = l;
        for (final k in l.where((k) => k.hadirHariIni == null)) {
          _hadir[k.id] = true;
          _jumlah[k.id] = TextEditingController(text: k.uangHarian > 0 ? angka(k.uangHarian) : '');
          _ijin[k.id] = TextEditingController();
        }
      });
    }).catchError((Object e) {
      if (mounted) tampilkanError(context, e);
    });
  }

  @override
  void dispose() {
    for (final c in [..._jumlah.values, ..._ijin.values]) {
      c.dispose();
    }
    super.dispose();
  }

  List<KaryawanPilihan> get _belum => (_list ?? const []).where((k) => k.hadirHariIni == null).toList();

  void _kirim() {
    final belum = _belum;
    if (belum.isEmpty) return tampilkanError(context, 'Semua karyawan sudah diabsen hari ini');
    final hadir = belum.where((k) => _hadir[k.id]!).toList();
    final tidak = belum.where((k) => !_hadir[k.id]!).toList();
    final total = hadir.fold<int>(0, (a, k) => a + parseRupiah(_jumlah[k.id]!.text));
    simpan(
      () => ref.read(apiServiceProvider).post('/pengeluaran-karyawan/harian', {
        'metode': _metode,
        'hadir': [
          for (final k in hadir) {'karyawan_id': k.id, 'jumlah': parseRupiah(_jumlah[k.id]!.text)}
        ],
        'tidak_hadir': [
          for (final k in tidak) {'karyawan_id': k.id, 'ijin': _ijin[k.id]!.text.trim()}
        ],
      }),
      konfirmasiJudul: 'Apakah sudah benar?',
      konfirmasiPesan: '${hadir.length} hadir, ${tidak.length} tidak hadir. '
          'Uang harian ${rupiah(total)} (${labelMetode(_metode)}).',
    );
  }

  @override
  Widget build(BuildContext context) {
    final list = _list;
    return FormDialog(
      judul: 'Uang Gaji Harian Karyawan  ·  ${tanggal(DateTime.now())}',
      labelAksi: 'Selesai',
      lebar: 640,
      loading: loading,
      onAksi: list == null ? null : _kirim,
      child: list == null
          ? const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('Daftar hadir — hilangkan centang karyawan yang tidak hadir, lalu isi ijinnya.',
                    style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary)),
                const SizedBox(height: 10),
                for (final k in list) _baris(k),
                const SizedBox(height: 12),
                FieldBaris(
                    label: 'Metode pembayaran',
                    child: PilihMetode(nilai: _metode, onChanged: (m) => setState(() => _metode = m))),
              ],
            ),
    );
  }

  Widget _baris(KaryawanPilihan k) {
    final sudah = k.hadirHariIni != null;
    final hadir = _hadir[k.id] ?? false;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 4),
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.border, width: 0.6))),
      child: Row(
        children: [
          Checkbox(
            value: sudah ? k.hadirHariIni : hadir,
            onChanged: sudah ? null : (v) => setState(() => _hadir[k.id] = v ?? false),
          ),
          Expanded(
            flex: 4,
            child: Text.rich(TextSpan(children: [
              TextSpan(
                  text: k.nama,
                  style: TextStyle(
                      fontWeight: FontWeight.w500, color: sudah ? AppColors.textMuted : AppColors.textPrimary)),
              TextSpan(text: '  ${k.pekerjaan}', style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
            ])),
          ),
          Expanded(
            flex: 4,
            child: sudah
                ? Text(
                    k.hadirHariIni! ? 'Sudah diabsen: hadir' : 'Sudah diabsen: ${k.ijin ?? 'tidak hadir'}',
                    style: const TextStyle(fontSize: 12.5, color: AppColors.textMuted),
                  )
                : hadir
                    ? TextField(
                        controller: _jumlah[k.id],
                        inputFormatters: _ribuan,
                        style: const TextStyle(fontSize: 13.5),
                        decoration: const InputDecoration(prefixText: 'Rp ', hintText: '0', isDense: true),
                      )
                    : TextField(
                        controller: _ijin[k.id],
                        style: const TextStyle(fontSize: 13.5),
                        decoration: const InputDecoration(hintText: 'Ijin / alasan, mis. Sakit', isDense: true),
                      ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------- Kirim saldo

/// "Kirim Saldo ke Toko Pusat / Pemilik": menunggu konfirmasi di menu Laporan.
class KirimSaldoDialog extends ConsumerStatefulWidget {
  final Kanal saldo;

  const KirimSaldoDialog({super.key, required this.saldo});

  @override
  ConsumerState<KirimSaldoDialog> createState() => _KirimSaldoDialogState();
}

class _KirimSaldoDialogState extends ConsumerState<KirimSaldoDialog> with _Simpan {
  final _jumlah = TextEditingController();
  final _nama = TextEditingController();
  final _rek = TextEditingController();
  String _metode = 'cash';

  /// 'pemilik' atau 'pusat' (hanya toko cabang): ke toko pusat → masuk kas pusat setelah pusat mengonfirmasi.
  String _tujuan = 'pemilik';

  bool get _cabang => ref.read(authProvider).user?.tipeToko == 'cabang';
  bool get _kePusat => _tujuan == 'pusat';

  @override
  void dispose() {
    _jumlah.dispose();
    _nama.dispose();
    _rek.dispose();
    super.dispose();
  }

  int get _tersedia => _metode == 'cash' ? widget.saldo.cash : widget.saldo.transfer;

  void _kirim() {
    final n = parseRupiah(_jumlah.text);
    if (n < 1) return tampilkanError(context, 'Isi jumlah saldo yang dikirim');
    if (n > _tersedia) {
      return tampilkanError(
          context, 'Melebihi saldo ${_metode == 'cash' ? 'cash' : 'rekening'} (${rupiahTanda(_tersedia)})');
    }
    final cara = _metode == 'cash' ? 'cash' : 'transfer ke ${_rek.text.trim()}';
    simpan(
      () => ref.read(apiServiceProvider).post('/penarikan-saldo', {
        'jumlah': n,
        'metode': _metode,
        'atas_nama': _nama.text.trim(),
        'rekening': _rek.text.trim(),
        'tujuan': _tujuan,
      }),
      konfirmasiJudul: 'Apakah sudah benar?',
      konfirmasiPesan: _kePusat
          ? 'Kirim ${rupiah(n)} $cara ke toko pusat. Saldo kas toko ini langsung berkurang; '
              'masuk kas toko pusat setelah toko pusat mengonfirmasi di menu Laporan.'
          : 'Kirim ${rupiah(n)} $cara atas nama ${_nama.text.trim()}. Saldo kas langsung berkurang dan menunggu konfirmasi pemilik.',
    );
  }

  @override
  Widget build(BuildContext context) => FormDialog(
        judul: 'Kirim Saldo ke Toko Pusat / Pemilik',
        labelAksi: 'Kirim',
        loading: loading,
        onAksi: _kirim,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_cabang)
              FieldBaris(
                label: 'Tujuan',
                child: SegmentedButton<String>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: 'pemilik', label: Text('Pemilik')),
                    ButtonSegment(value: 'pusat', label: Text('Toko Pusat')),
                  ],
                  selected: {_tujuan},
                  onSelectionChanged: (s) => setState(() => _tujuan = s.first),
                ),
              ),
            FieldBaris(
                label: 'Dari', child: PilihMetode(nilai: _metode, onChanged: (m) => setState(() => _metode = m))),
            FieldBaris(
              label: 'Saldo tersedia',
              child:
                  Text(rupiahTanda(_tersedia), style: angkaStyle.copyWith(fontSize: 14, fontWeight: FontWeight.w600)),
            ),
            FieldBaris(
              label: 'Jumlah',
              child: TextField(
                controller: _jumlah,
                autofocus: true,
                inputFormatters: _ribuan,
                decoration: const InputDecoration(prefixText: 'Rp ', isDense: true),
              ),
            ),
            FieldBaris(
              label: 'Ke atas nama',
              child: TextField(
                controller: _nama,
                decoration: InputDecoration(
                  hintText: _kePusat ? 'Kosongkan = nama toko pusat' : 'Nama pemilik / toko pusat',
                  isDense: true,
                ),
              ),
            ),
            if (_metode == 'transfer')
              FieldBaris(
                label: 'Rekening tujuan',
                child: TextField(
                    controller: _rek, decoration: const InputDecoration(hintText: 'mis. BCA 87462837', isDense: true)),
              ),
          ],
        ),
      );
}
