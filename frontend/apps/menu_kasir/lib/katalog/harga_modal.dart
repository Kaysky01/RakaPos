import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/api_service.dart';
import '../widgets/dialogs.dart';
import 'models.dart';
import 'pembulatan_modal.dart';
import 'ui.dart';

/// Popup Setting Harga Modal (PDF hal. 23): cara memilih modal acuan yang tampil di Setting Harga & layar
/// penjualan, plus tombol Rubah Harga Modal Massal Manual. Mengembalikan true kalau ada yang diubah.
Future<bool> dialogSettingHargaModal(BuildContext context, ApiService api) async =>
    await showDialog<bool>(
        context: context, barrierDismissible: false, builder: (_) => _DialogSettingModal(api: api)) ??
    false;

class _DialogSettingModal extends StatefulWidget {
  final ApiService api;

  const _DialogSettingModal({required this.api});

  @override
  State<_DialogSettingModal> createState() => _DialogSettingModalState();
}

class _DialogSettingModalState extends State<_DialogSettingModal> {
  final _bulan = TextEditingController();
  final _pembulatan = DaftarPembulatan();
  String _mode = 'stok';
  int _jumlahNaik = 0;
  bool _siap = false;
  bool _loading = false;
  bool _berubah = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _muat();
  }

  @override
  void dispose() {
    _bulan.dispose();
    _pembulatan.dispose();
    super.dispose();
  }

  Future<void> _muat() async {
    try {
      final s = await widget.api.get('/setting/harga-modal') as Map<String, dynamic>;
      if (!mounted) return;
      setState(() {
        _mode = s['mode'] as String? ?? 'stok';
        _bulan.text = '${(s['bulan'] as num?)?.toInt() ?? 5}';
        _jumlahNaik = (s['jumlah_naik'] as num?)?.toInt() ?? 0;
        if (!_siap) _pembulatan.isi(s['pembulatan_modal'] as List?);
        _siap = true;
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _simpan() async {
    final bulan = int.tryParse(_bulan.text.trim()) ?? 0;
    if (bulan < 1 || bulan > 60) {
      setState(() => _error = 'Jumlah bulan antara 1 sampai 60');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await widget.api.put('/setting/harga-modal', {'mode': _mode, 'bulan': bulan});
      await widget.api.put('/setting/pembulatan-modal', {'pembulatan': _pembulatan.json});
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _massal() async {
    final n = await dialogModalMassal(context, widget.api);
    if (n == null || !mounted) return;
    _berubah = true;
    tampilkanInfo(context, '$n merk diubah modal acuannya');
    _muat();
  }

  Widget _pilihan(String nilai, Widget judul) {
    return InkWell(
      onTap: () => setState(() => _mode = nilai),
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(children: [
          Radio<String>(value: nilai),
          Expanded(child: DefaultTextStyle.merge(style: const TextStyle(fontSize: 13.5), child: judul)),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (sudah, _) {
        if (!sudah) Navigator.pop(context, _berubah);
      },
      child: FormDialog(
        judul: 'Setting Harga Modal',
        loading: _loading,
        onAksi: _siap ? _simpan : null,
        lebar: 720,
        child: !_siap && _error == null
            ? const Padding(padding: EdgeInsets.all(24), child: Memuat())
            : Column(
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
                  const Text('Setting Harga Modal Otomatis',
                      style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5)),
                  const SizedBox(height: 4),
                  RadioGroup<String>(
                    groupValue: _mode,
                    onChanged: (v) => setState(() => _mode = v ?? _mode),
                    child: Column(children: [
                      _pilihan(
                        'bulan',
                        Row(children: [
                          const Text('Ambil modal tertinggi dari'),
                          const SizedBox(width: 8),
                          SizedBox(
                            width: 64,
                            child: TextField(
                              controller: _bulan,
                              textAlign: TextAlign.center,
                              style: const TextStyle(fontSize: 13.5),
                              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                              onTap: () => setState(() => _mode = 'bulan'),
                            ),
                          ),
                          const SizedBox(width: 8),
                          const Text('bulan ke belakang'),
                        ]),
                      ),
                      _pilihan('stok', const Text('Ambil modal tertinggi dari stok yang ada')),
                    ]),
                  ),
                  const SizedBox(height: 4),
                  const TeksKecil('Modal acuan ini yang tampil (berkode) di layar penjualan dan di Setting Harga. '
                      'Laba tetap dihitung dari modal sebenarnya tiap barang yang terjual.'),
                  const Divider(height: 28),
                  const Text('Rubah Harga Modal Massal Manual',
                      style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5)),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: _loading ? null : _massal,
                    icon: const Icon(Icons.trending_up, size: 18),
                    label: const Text('Naikkan Harga Modal (%)'),
                  ),
                  const SizedBox(height: 6),
                  TeksKecil(_jumlahNaik == 0
                      ? 'Belum ada merk yang modalnya dinaikkan manual.'
                      : '$_jumlahNaik merk sedang memakai modal yang dinaikkan manual. '
                          'Kenaikan otomatis gugur begitu stok baru merk itu masuk.'),
                  const Divider(height: 28),
                  IsianPembulatanModal(data: _pembulatan),
                ],
              ),
      ),
    );
  }
}

/// Popup Rubah Harga Modal Massal Manual: filter Nama / Mobil / Merk / Sales (kosong = Semua) lalu naikkan %.
/// Mengembalikan jumlah merk yang diubah, null kalau batal.
Future<int?> dialogModalMassal(BuildContext context, ApiService api) =>
    showDialog<int>(context: context, barrierDismissible: false, builder: (_) => _DialogMassal(api: api));

class _DialogMassal extends StatefulWidget {
  final ApiService api;

  const _DialogMassal({required this.api});

  @override
  State<_DialogMassal> createState() => _DialogMassalState();
}

class _DialogMassalState extends State<_DialogMassal> {
  static const _jenis = [JenisMaster.produk, JenisMaster.mobil, JenisMaster.merk, JenisMaster.sales];
  static const _kunci = {
    JenisMaster.produk: 'nama_produk_id',
    JenisMaster.mobil: 'mobil_id',
    JenisMaster.merk: 'merk_id',
    JenisMaster.sales: 'sales_id',
  };

  final _persen = TextEditingController();
  final Map<JenisMaster, List<MasterItem>> _master = {};
  final Map<JenisMaster, MasterItem?> _pilih = {};
  bool _siap = false;
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _muat();
  }

  @override
  void dispose() {
    _persen.dispose();
    super.dispose();
  }

  Future<void> _muat() async {
    try {
      final hasil = await Future.wait([for (final j in _jenis) ambilMaster(widget.api, j)]);
      if (!mounted) return;
      setState(() {
        for (var i = 0; i < _jenis.length; i++) {
          _master[_jenis[i]] = hasil[i];
        }
        _siap = true;
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  String _ringkasFilter() {
    final isi = [
      for (final j in _jenis) '${j == JenisMaster.produk ? 'Nama' : j.label}: ${_pilih[j]?.nama ?? 'Semua'}',
    ];
    return isi.join(', ');
  }

  Future<void> _rubah() async {
    final teks = _persen.text.trim().replaceAll(',', '.');
    final persen = double.tryParse(teks);
    if (persen == null || persen < -90 || persen > 500) {
      setState(() => _error = 'Isi persen kenaikan (mis. 10 atau 2,5). Isi 0 untuk mengembalikan ke modal asli.');
      return;
    }
    final ok = await konfirmasi(
      context,
      judul:
          persen == 0 ? 'Kembalikan modal acuan ke modal asli?' : 'Naikkan harga modal ${teks.replaceAll('.', ',')}%?',
      pesan: '${_ringkasFilter()}.\nModal asli tiap barang (untuk hitung laba) tidak berubah.',
      ya: 'Ya, Rubah',
    );
    if (!ok || !mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await widget.api.post('/harga-modal/massal', {
        for (final j in _jenis)
          if (_pilih[j] != null) _kunci[j]!: _pilih[j]!.id,
        'persen': persen,
      }) as Map<String, dynamic>;
      if (mounted) Navigator.pop(context, (r['diubah'] as num?)?.toInt() ?? 0);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return FormDialog(
      judul: 'Rubah Harga Modal Massal Manual',
      labelAksi: 'Rubah',
      loading: _loading,
      onAksi: _siap ? _rubah : null,
      lebar: 520,
      child: !_siap && _error == null
          ? const Padding(padding: EdgeInsets.all(24), child: Memuat())
          : Column(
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
                for (final j in _jenis)
                  FieldBaris(
                    label: j == JenisMaster.produk ? 'Nama' : j.label,
                    lebarLabel: 120,
                    child: PilihMaster(
                      items: _master[j] ?? const [],
                      hint: 'Semua',
                      onChanged: (m) => setState(() => _pilih[j] = m),
                    ),
                  ),
                FieldBaris(
                  label: 'Naikkan Harga',
                  lebarLabel: 120,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: SizedBox(
                      width: 140,
                      child: TextField(
                        controller: _persen,
                        textAlign: TextAlign.right,
                        style: const TextStyle(fontSize: 13.5),
                        inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'^-?\d*[.,]?\d{0,2}'))],
                        decoration: const InputDecoration(hintText: 'Berapa', suffixText: '%'),
                        onSubmitted: (_) => _rubah(),
                      ),
                    ),
                  ),
                ),
                const TeksKecil(
                    'Kosongkan pilihan = Semua. Kenaikan menumpuk kalau dirubah lagi sebelum ada stok baru; '
                    'isi 0 untuk mengembalikan ke modal asli. Kenaikan gugur sendiri saat stok baru merk itu masuk.'),
              ],
            ),
    );
  }
}
