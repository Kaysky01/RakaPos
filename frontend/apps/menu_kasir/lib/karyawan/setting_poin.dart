import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../util/format.dart';
import '../widgets/dialogs.dart';

/// Popup Setting sistem point (PDF hal. 62–63). Mengembalikan true kalau disimpan.
Future<bool> dialogSettingPoin(BuildContext context, ApiService api) async =>
    await showDialog<bool>(context: context, barrierDismissible: false, builder: (_) => _DialogPoin(api: api)) ?? false;

double? _persen(String s) {
  final t = s.trim().replaceAll(',', '.');
  return t.isEmpty ? null : double.tryParse(t);
}

String _teksPersen(num? v) {
  if (v == null) return '';
  return v == v.roundToDouble() ? '${v.toInt()}' : '$v'.replaceAll('.', ',');
}

final _formatPersen = [FilteringTextInputFormatter.allow(RegExp(r'^\d*[.,]?\d{0,2}'))];

class _Baris {
  final sampai = TextEditingController();
  final kali = TextEditingController();

  _Baris([Map<String, dynamic>? j]) {
    if (j == null) return;
    sampai.text = _teksPersen(j['sampai'] as num?);
    kali.text = _teksPersen(j['kali'] as num?);
  }

  Map<String, dynamic> get json => {'sampai': _persen(sampai.text), 'kali': _persen(kali.text) ?? 0};

  void dispose() {
    sampai.dispose();
    kali.dispose();
  }
}

class _DialogPoin extends StatefulWidget {
  final ApiService api;

  const _DialogPoin({required this.api});

  @override
  State<_DialogPoin> createState() => _DialogPoinState();
}

class _DialogPoinState extends State<_DialogPoin> {
  final _nominal = TextEditingController();
  final _batasAtas = TextEditingController();
  final List<_Baris> _bawah = [];
  final List<_Baris> _atas = [];
  String _dasar = 'laba';
  bool _aktif = true, _tampilKaryawan = true, _tampilToko = true;
  bool _barang = true, _jasa = false;
  DateTime _mulai = DateTime.now();
  String? _mulaiTerakhir;
  List<Map<String, dynamic>> _perhitungan = [];
  String? _dipilih; // id perhitungan tersimpan yang sedang dimuat
  bool _siap = false, _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _muat();
  }

  @override
  void dispose() {
    _nominal.dispose();
    _batasAtas.dispose();
    for (final b in [..._bawah, ..._atas]) {
      b.dispose();
    }
    super.dispose();
  }

  void _terima(Map<String, dynamic> d, {bool isiForm = true}) {
    _aktif = d['aktif'] as bool? ?? true;
    _tampilKaryawan = d['tampil_karyawan'] as bool? ?? true;
    _tampilToko = d['tampil_toko'] as bool? ?? true;
    _mulaiTerakhir = d['mulai'] as String?;
    _perhitungan = [for (final p in (d['perhitungan'] as List? ?? const [])) p as Map<String, dynamic>];
    if (_dipilih != null && !_perhitungan.any((p) => p['id'] == _dipilih)) _dipilih = null;
    if (isiForm) _isiSetelan(d['setelan'] as Map<String, dynamic>? ?? const {});
  }

  void _isiSetelan(Map<String, dynamic> s) {
    _dasar = s['dasar'] as String? ?? 'laba';
    _nominal.text = angka((s['nominal'] as num?)?.toInt() ?? 3000);
    _barang = s['barang'] as bool? ?? true;
    _jasa = s['jasa'] as bool? ?? false;
    _batasAtas.text = _teksPersen(s['batas_atas'] as num?);
    for (final b in [..._bawah, ..._atas]) {
      b.dispose();
    }
    _bawah
      ..clear()
      ..addAll([for (final j in (s['bawah'] as List? ?? const [])) _Baris(j as Map<String, dynamic>)]);
    _atas
      ..clear()
      ..addAll([for (final j in (s['atas'] as List? ?? const [])) _Baris(j as Map<String, dynamic>)]);
  }

  Future<void> _muat() async {
    try {
      final d = await widget.api.get('/poin/setting') as Map<String, dynamic>;
      if (!mounted) return;
      setState(() {
        _terima(d);
        _siap = true;
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Map<String, dynamic> get _setelan => {
        'dasar': _dasar,
        'nominal': parseRupiah(_nominal.text),
        'barang': _barang,
        'jasa': _jasa,
        'bawah': _dasar == 'laba' ? [for (final b in _bawah) b.json] : const [],
        'atas': _dasar == 'laba' ? [for (final b in _atas) b.json] : const [],
        'batas_atas': _dasar == 'penjualan' ? _persen(_batasAtas.text) : null,
      };

  Future<void> _jalankan(Future<void> Function() aksi) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await aksi();
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _simpan() => _jalankan(() async {
        await widget.api.put('/poin/setting', {
          'aktif': _aktif,
          'tampil_karyawan': _tampilKaryawan,
          'tampil_toko': _tampilToko,
          'setelan': _setelan,
          'mulai': isoTanggal(_mulai),
        });
        if (mounted) Navigator.pop(context, true);
      });

  Future<void> _simpanPerhitungan() async {
    final awal = _perhitungan.where((p) => p['id'] == _dipilih).map((p) => p['nama'] as String).firstOrNull;
    final nama = await _mintaNama(awal ?? 'Perhitungan ${String.fromCharCode(65 + _perhitungan.length)}');
    if (nama == null || !mounted) return;
    await _jalankan(() async {
      final d = await widget.api.post('/poin/perhitungan', {'nama': nama, 'setelan': _setelan}) as Map<String, dynamic>;
      if (!mounted) return;
      setState(() {
        _terima(d, isiForm: false);
        _dipilih = _perhitungan.where((p) => p['nama'] == nama).map((p) => p['id'] as String).firstOrNull;
      });
      tampilkanInfo(context, 'Perhitungan "$nama" disimpan');
    });
  }

  Future<void> _hapusPerhitungan() async {
    final p = _perhitungan.where((p) => p['id'] == _dipilih).firstOrNull;
    if (p == null) return;
    if (!await konfirmasiHapus(context, judul: 'Hapus perhitungan "${p['nama']}"?') || !mounted) return;
    await _jalankan(() async {
      final d = await widget.api.delete('/poin/perhitungan/${p['id']}') as Map<String, dynamic>;
      if (mounted) setState(() => _terima(d, isiForm: false));
    });
  }

  Future<String?> _mintaNama(String awal) {
    final c = TextEditingController(text: awal);
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Simpan Perhitungan', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
        content: SizedBox(
          width: 320,
          child: TextField(
            controller: c,
            autofocus: true,
            maxLength: 60,
            decoration: const InputDecoration(labelText: 'Nama perhitungan'),
            onSubmitted: (v) => Navigator.pop(ctx, v.trim().isEmpty ? null : v.trim()),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Batal')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, c.text.trim().isEmpty ? null : c.text.trim()),
            child: const Text('Simpan'),
          ),
        ],
      ),
    ).whenComplete(c.dispose);
  }

  Future<void> _pilihTanggal() async {
    final t = await showDatePicker(
      context: context,
      initialDate: _mulai,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 365 * 2)),
      helpText: 'Berlaku mulai tanggal',
    );
    if (t != null) setState(() => _mulai = t);
  }

  // ─── Tampilan ──────────────────────────────────────────────────────────────

  static const _label = TextStyle(fontSize: 13.5);
  static const _judul = TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5);

  Widget _isianPersen(TextEditingController c, {String? hint, double lebar = 72}) => SizedBox(
        width: lebar,
        child: TextField(
          controller: c,
          textAlign: TextAlign.right,
          style: _label,
          inputFormatters: _formatPersen,
          onChanged: (_) => setState(() {}), // kolom "Presentase" baris berikutnya mengikuti
          decoration: InputDecoration(isDense: true, hintText: hint, suffixText: '%'),
        ),
      );

  /// Satu tabel persentase. [atas]: kolom "sampai" boleh kosong di baris terakhir (= seterusnya).
  Widget _tabel(List<_Baris> list, {required bool atas}) {
    final ket = atas ? 'di atas harga pasaran dikali' : 'dari harga pasaran dikali';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < list.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(children: [
              const Text('Presentase ', style: _label),
              SizedBox(
                width: 56,
                child: Text(
                  i == 0 ? '0%' : '${_teksPersen((_persen(list[i - 1].sampai.text) ?? 0) + 1)}%',
                  textAlign: TextAlign.right,
                  style: const TextStyle(fontSize: 13.5, color: AppColors.textSecondary),
                ),
              ),
              const Text('  sampai  ', style: _label),
              _isianPersen(list[i].sampai, hint: atas && i == list.length - 1 ? 'seterusnya' : null, lebar: 104),
              Text('  $ket  ', style: _label),
              _isianPersen(list[i].kali),
              IconButton(
                tooltip: 'Hapus baris',
                visualDensity: VisualDensity.compact,
                onPressed: () async {
                  if (!await konfirmasiHapus(context, judul: 'Apakah yakin menghapus baris ini?')) return;
                  setState(() => list.removeAt(i).dispose());
                },
                icon: const Icon(Icons.close, size: 16, color: AppColors.textMuted),
              ),
            ]),
          ),
        OutlinedButton.icon(
          onPressed: () => setState(() => list.add(_Baris())),
          icon: const Icon(Icons.add, size: 16),
          label: const Text('Tambah Presentase'),
        ),
      ],
    );
  }

  Widget _cek(String teks, bool nilai, ValueChanged<bool> ubah) => InkWell(
        onTap: () => setState(() => ubah(!nilai)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Checkbox(
              value: nilai, visualDensity: VisualDensity.compact, onChanged: (v) => setState(() => ubah(v ?? false))),
          Text(teks, style: _label),
          const SizedBox(width: 12),
        ]),
      );

  Widget _form() {
    final laba = _dasar == 'laba';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_error != null)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: const Color(0xFFFEF2F2), borderRadius: BorderRadius.circular(8)),
            child: Text(_error!, style: const TextStyle(color: Color(0xFFB91C1C), fontSize: 13)),
          ),
        Row(children: [
          const Text('Pilih Cara Perhitungan :  ', style: _label),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'laba', label: Text('Berdasarkan laba')),
              ButtonSegment(value: 'penjualan', label: Text('Berdasarkan penjualan')),
            ],
            selected: {_dasar},
            showSelectedIcon: false,
            onSelectionChanged: (v) => setState(() => _dasar = v.first),
          ),
          const Spacer(),
          Text(_aktif ? 'Aktif' : 'Mati',
              style: _judul.copyWith(color: _aktif ? AppColors.accent : AppColors.textMuted)),
          const SizedBox(width: 8),
          Switch(value: _aktif, onChanged: (v) => setState(() => _aktif = v)),
        ]),
        const SizedBox(height: 10),
        Row(children: [
          const Text('Perhitungan tersimpan :  ', style: _label),
          SizedBox(
            width: 260,
            child: DropdownButtonFormField<String?>(
              key: ValueKey('${_dipilih}_${_perhitungan.length}'),
              initialValue: _dipilih,
              isExpanded: true,
              decoration: const InputDecoration(isDense: true),
              hint: Text(_perhitungan.isEmpty ? 'Belum ada' : 'Pilih A / B / C ...', style: _label),
              items: [
                for (final p in _perhitungan)
                  DropdownMenuItem(
                    value: p['id'] as String,
                    child: Text(
                      '${p['nama']} (berdasarkan ${(p['setelan'] as Map)['dasar'] == 'penjualan' ? 'penjualan' : 'laba'})',
                      style: _label,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (id) {
                final p = _perhitungan.where((p) => p['id'] == id).firstOrNull;
                if (p == null) return;
                setState(() {
                  _dipilih = id;
                  _isiSetelan(Map<String, dynamic>.from(p['setelan'] as Map));
                });
              },
            ),
          ),
          if (_dipilih != null)
            IconButton(
              tooltip: 'Hapus perhitungan ini',
              onPressed: _loading ? null : _hapusPerhitungan,
              icon: const Icon(Icons.delete_outline, size: 18, color: AppColors.textMuted),
            ),
        ]),
        const SizedBox(height: 10),
        Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
          const Text('Tampilkan di penjualan :  ', style: _label),
          _cek('point perkaryawan', _tampilKaryawan, (v) => _tampilKaryawan = v),
          _cek('point pertoko', _tampilToko, (v) => _tampilToko = v),
        ]),
        const SizedBox(height: 10),
        Row(children: [
          Text('1 Point dari ${laba ? 'keuntungan' : 'penjualan'} =  ', style: _label),
          SizedBox(
            width: 140,
            child: TextField(
              controller: _nominal,
              textAlign: TextAlign.right,
              style: _label,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly, RibuanFormatter()],
              decoration: const InputDecoration(isDense: true, prefixText: 'Rp '),
            ),
          ),
        ]),
        const SizedBox(height: 14),
        if (laba) ...[
          const Text('Penjualan di bawah harga pasaran', style: _judul),
          const SizedBox(height: 2),
          const Text(
            'Harga jual sebagai % dari harga pasaran. Di atas baris terakhir (mis. 81–100%) point dihitung penuh.',
            style: TextStyle(fontSize: 12, color: AppColors.textMuted),
          ),
          const SizedBox(height: 8),
          _tabel(_bawah, atas: false),
          const SizedBox(height: 16),
          const Text(
            'Penjualan di atas harga pasaran (Point Maksimal Harga Pasaran × 100% + Point Di Atas Harga Pasaran × ...)',
            style: _judul,
          ),
          const SizedBox(height: 2),
          const Text(
            'Dihitung bertingkat, mis. jual 25% di atas: 10% pertama × 20%, 15% berikutnya × 10%. '
            'Kosongkan "sampai" di baris terakhir untuk "seterusnya".',
            style: TextStyle(fontSize: 12, color: AppColors.textMuted),
          ),
          const SizedBox(height: 8),
          _tabel(_atas, atas: true),
        ] else
          Row(children: [
            const Text('Batas Point di atas Dari Harga pasaran =  ', style: _label),
            _isianPersen(_batasAtas, hint: 'bebas', lebar: 96),
            const SizedBox(width: 10),
            const Expanded(
              child: Text(
                '0% = penjualan di atas harga pasaran tidak menambah point. Kosong = tanpa batas.',
                style: TextStyle(fontSize: 12, color: AppColors.textMuted),
              ),
            ),
          ]),
        const SizedBox(height: 16),
        Row(children: [
          const Text('Berlaku untuk penjualan :  ', style: _label),
          _cek('Barang', _barang, (v) => _barang = v),
          _cek('Jasa', _jasa, (v) => _jasa = v),
          const Spacer(),
          OutlinedButton.icon(
            onPressed: _loading ? null : _simpanPerhitungan,
            icon: const Icon(Icons.bookmark_add_outlined, size: 18),
            label: const Text('Simpan Perhitungan'),
          ),
        ]),
        const SizedBox(height: 8),
        Row(children: [
          const Text('Berlaku Mulai Tanggal :  ', style: _label),
          OutlinedButton.icon(
            onPressed: _pilihTanggal,
            icon: const Icon(Icons.calendar_today_outlined, size: 16),
            label: Text(tanggal(isoTanggal(_mulai))),
          ),
          const SizedBox(width: 12),
          if (_mulaiTerakhir != null)
            Expanded(
              child: Text(
                'Rumus sekarang berlaku sejak ${tanggal(_mulaiTerakhir)}. Nota sebelum tanggal mulai tetap memakai rumus lamanya.',
                style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
              ),
            ),
        ]),
        const SizedBox(height: 12),
        const Text(
          'Point total di layar penjualan hanya menghitung point barang, tidak termasuk jasa.',
          style: TextStyle(fontSize: 12, color: AppColors.textMuted, fontStyle: FontStyle.italic),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return FormDialog(
      judul: 'Setting sistem point',
      loading: _loading,
      onAksi: _siap ? _simpan : null,
      lebar: 860,
      child: !_siap && _error == null
          ? const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
          : _form(),
    );
  }
}
