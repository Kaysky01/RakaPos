import 'package:flutter/material.dart';

import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../util/format.dart';
import '../widgets/dialogs.dart';
import 'ui.dart';

/// Hasil tombol "Update Harga Pasaran Sekarang": [naik] langsung dipakai, [usulan] = harga turun menunggu konfirmasi.
typedef HasilUpdateHarga = ({int naik, int usulan});

/// Popup Setting Harga Pasaran Otomatis (mockup): update tiap N bulan, pembulatan bertingkat,
/// dan tombol update sekarang. Mengembalikan hasil update kalau tombol update dipakai, `null` kalau tidak.
Future<(bool disimpan, HasilUpdateHarga? hasil)> dialogSettingHargaOtomatis(
    BuildContext context, ApiService api) async {
  final r = await showDialog<(bool, HasilUpdateHarga?)>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _DialogSetting(api: api),
  );
  return r ?? (false, null);
}

class _BarisBulat {
  final dari = TextEditingController();
  final sampai = TextEditingController();
  final bulat = TextEditingController();

  _BarisBulat([Map<String, dynamic>? j]) {
    if (j == null) return;
    dari.text = angka((j['dari'] as num).toInt());
    sampai.text = angka((j['sampai'] as num).toInt());
    bulat.text = angka((j['bulat'] as num).toInt());
  }

  Map<String, int> get json =>
      {'dari': parseRupiah(dari.text), 'sampai': parseRupiah(sampai.text), 'bulat': parseRupiah(bulat.text)};

  bool get kosong => dari.text.trim().isEmpty && sampai.text.trim().isEmpty && bulat.text.trim().isEmpty;

  void dispose() {
    dari.dispose();
    sampai.dispose();
    bulat.dispose();
  }
}

class _DialogSetting extends StatefulWidget {
  final ApiService api;

  const _DialogSetting({required this.api});

  @override
  State<_DialogSetting> createState() => _DialogSettingState();
}

class _DialogSettingState extends State<_DialogSetting> {
  final _periode = TextEditingController();
  final List<_BarisBulat> _bulat = [];
  int _jumlahOtomatis = 0;
  String? _terakhir;
  bool _siap = false;
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _muat();
  }

  Future<void> _muat() async {
    try {
      final s = await widget.api.get('/setting/harga-pasaran') as Map<String, dynamic>;
      if (!mounted) return;
      setState(() {
        _periode.text = '${(s['periode_bulan'] as num?)?.toInt() ?? 3}';
        for (final p in (s['pembulatan'] as List? ?? const [])) {
          _bulat.add(_BarisBulat(p as Map<String, dynamic>));
        }
        _jumlahOtomatis = (s['jumlah_otomatis'] as num?)?.toInt() ?? 0;
        _terakhir = s['terakhir_dihitung'] as String?;
        _siap = true;
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  @override
  void dispose() {
    _periode.dispose();
    for (final b in _bulat) {
      b.dispose();
    }
    super.dispose();
  }

  /// Simpan setting; true kalau berhasil.
  Future<bool> _kirimSetting() async {
    final periode = parseRupiah(_periode.text);
    if (periode < 1) {
      setState(() => _error = 'Update minimal tiap 1 bulan');
      return false;
    }
    await widget.api.put('/setting/harga-pasaran', {
      'periode_bulan': periode,
      'pembulatan': [for (final b in _bulat.where((b) => !b.kosong)) b.json],
    });
    return true;
  }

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
        if (await _kirimSetting() && mounted) Navigator.pop(context, (true, null));
      });

  Future<void> _updateSekarang() async {
    final ok = await konfirmasi(
      context,
      judul: 'Apakah yakin ingin update semua harga pasaran berdasarkan rata-rata penjualan saat ini juga?',
      pesan: 'Harga yang turun dari harga pasaran sebelumnya akan ditanyakan dulu per produk.',
      ya: 'Ya, Update',
    );
    if (!ok || !mounted) return;
    await _jalankan(() async {
      if (!await _kirimSetting()) return;
      final r = await widget.api.post('/harga-pasaran/update', {}) as Map<String, dynamic>;
      if (mounted) {
        Navigator.pop(context, (
          true,
          (naik: (r['naik'] as num?)?.toInt() ?? 0, usulan: (r['usulan'] as num?)?.toInt() ?? 0),
        ));
      }
    });
  }

  Widget _barisBulat(int i, _BarisBulat b) {
    Widget isian(TextEditingController c) => SizedBox(width: 120, child: IsianAngka(controller: c, rupiah: true));
    const label = TextStyle(fontSize: 13.5);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          SizedBox(width: 70, child: Text('${i + 1}. Harga', style: label)),
          isian(b.dari),
          const Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: Text('sampai', style: label)),
          isian(b.sampai),
          const Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: Text('pembulatan ke', style: label)),
          isian(b.bulat),
          IconButton(
            tooltip: 'Hapus baris',
            onPressed: () async {
              if (!await konfirmasiHapus(context, judul: 'Apakah yakin menghapus baris ini?')) return;
              setState(() => _bulat.removeAt(i).dispose());
            },
            icon: const Icon(Icons.close, size: 18, color: AppColors.textMuted),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return FormDialog(
      judul: 'Setting Harga Pasaran Otomatis',
      loading: _loading,
      onAksi: _siap ? _simpan : null,
      lebar: 680,
      child: !_siap && _error == null
          ? const Padding(padding: EdgeInsets.all(24), child: Memuat())
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const TeksKecil('Berdasarkan rata-rata penjualan'),
                const SizedBox(height: 12),
                if (_error != null)
                  Container(
                    width: double.infinity,
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(color: const Color(0xFFFEF2F2), borderRadius: BorderRadius.circular(8)),
                    child: Text(_error!, style: const TextStyle(color: Color(0xFFB91C1C), fontSize: 13)),
                  ),
                Row(children: [
                  const SizedBox(width: 90, child: Text('Update tiap', style: TextStyle(fontSize: 13.5))),
                  SizedBox(width: 80, child: IsianAngka(controller: _periode)),
                  const SizedBox(width: 8),
                  const Text('bulan', style: TextStyle(fontSize: 13.5)),
                ]),
                const SizedBox(height: 4),
                const TeksKecil(
                    'Harga pasaran = rata-rata harga jual selama periode ini, dihitung ulang otomatis tiap periode.'),
                const SizedBox(height: 16),
                const Text('Pembulatan', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5)),
                const SizedBox(height: 8),
                for (var i = 0; i < _bulat.length; i++) _barisBulat(i, _bulat[i]),
                OutlinedButton.icon(
                  onPressed: () => setState(() => _bulat.add(_BarisBulat())),
                  icon: const Icon(Icons.add, size: 16),
                  label: const Text('Tambah'),
                ),
                const SizedBox(height: 4),
                const TeksKecil(
                    'Dibulatkan ke atas, mis. 12.300 → 12.500. Harga di luar semua rentang tidak dibulatkan.'),
                const SizedBox(height: 16),
                OutlinedButton.icon(
                  onPressed: _loading ? null : _updateSekarang,
                  icon: const Icon(Icons.refresh, size: 18),
                  label: const Text('Update Harga Pasaran Sekarang (hari ini)'),
                ),
                const SizedBox(height: 8),
                TeksKecil([
                  'Berlaku untuk $_jumlahOtomatis merk yang harga pasarannya dicentang Otomatis.',
                  if (_terakhir != null) 'Terakhir update: ${waktu(_terakhir)}.',
                ].join(' ')),
              ],
            ),
    );
  }
}

// ─── Konfirmasi harga pasaran yang turun ─────────────────────────────────────

/// Popup per produk untuk harga pasaran baru yang lebih rendah dari sebelumnya.
/// Yang dicentang diupdate, yang tidak tetap memakai harga lama. "Nanti" = biarkan menunggu.
/// Mengembalikan true kalau ada keputusan yang disimpan.
Future<bool> dialogUsulanHarga(BuildContext context, ApiService api) async =>
    await showDialog<bool>(context: context, barrierDismissible: false, builder: (_) => _DialogUsulan(api: api)) ??
    false;

class _Usulan {
  final String id, produk, mobil, merk;
  final int lama, baru;

  /// Kapan harga lama terakhir diubah (waktu lengkap kalau ada, selain itu tanggal).
  final String? lamaDiubah, lamaTanggal;

  _Usulan(Map<String, dynamic> j)
      : id = j['produk_merk_id'] as String,
        produk = j['produk'] as String? ?? '',
        mobil = j['mobil'] as String? ?? '',
        merk = j['merk'] as String? ?? '',
        lama = (j['harga_lama'] as num).toInt(),
        baru = (j['harga_baru'] as num).toInt(),
        lamaDiubah = j['harga_lama_diubah'] as String?,
        lamaTanggal = j['harga_lama_tanggal'] as String?;
}

class _DialogUsulan extends StatefulWidget {
  final ApiService api;

  const _DialogUsulan({required this.api});

  @override
  State<_DialogUsulan> createState() => _DialogUsulanState();
}

class _DialogUsulanState extends State<_DialogUsulan> {
  List<_Usulan>? _list;
  final Set<String> _dipilih = {};
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _muat();
  }

  Future<void> _muat() async {
    try {
      final data = await widget.api.get('/harga-pasaran/usulan') as List;
      if (mounted) setState(() => _list = [for (final j in data) _Usulan(j as Map<String, dynamic>)]);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _simpan() async {
    final list = _list ?? const [];
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await widget.api.post('/harga-pasaran/usulan', {
        'setujui': [
          for (final u in list)
            if (_dipilih.contains(u.id)) u.id
        ],
        'tolak': [
          for (final u in list)
            if (!_dipilih.contains(u.id)) u.id
        ],
      });
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = _list;
    final semua = list != null && list.isNotEmpty && _dipilih.length == list.length;
    return AlertDialog(
      title: const Text('Harga pasaran baru lebih rendah', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
      content: SizedBox(
        width: 640,
        child: list == null
            ? (_error == null ? const Padding(padding: EdgeInsets.all(24), child: Memuat()) : Text(_error!))
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const TeksKecil('Centang produk yang harga pasarannya mau diturunkan. '
                      'Yang tidak dicentang tetap memakai harga pasaran lama.'),
                  if (_error != null) ...[
                    const SizedBox(height: 8),
                    Text(_error!, style: const TextStyle(color: Color(0xFFB91C1C), fontSize: 13)),
                  ],
                  const SizedBox(height: 8),
                  CheckboxListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: semua,
                    onChanged: (v) =>
                        setState(() => v == true ? _dipilih.addAll(list.map((u) => u.id)) : _dipilih.clear()),
                    title: Text('Pilih semua (${list.length} produk)',
                        style: const TextStyle(fontWeight: FontWeight.w600)),
                  ),
                  const Divider(height: 1),
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      children: [
                        for (final u in list)
                          CheckboxListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            controlAffinity: ListTileControlAffinity.leading,
                            value: _dipilih.contains(u.id),
                            onChanged: (v) => setState(() => v == true ? _dipilih.add(u.id) : _dipilih.remove(u.id)),
                            title: Text('${u.produk} ${u.merk}', style: const TextStyle(fontSize: 13.5)),
                            subtitle: u.mobil.isEmpty ? null : TeksKecil(u.mobil),
                            secondary: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    Text(
                                      rupiah(u.lama),
                                      style: const TextStyle(
                                          fontSize: 13,
                                          color: AppColors.textMuted,
                                          decoration: TextDecoration.lineThrough),
                                    ),
                                    if (u.lamaDiubah != null || u.lamaTanggal != null)
                                      TeksKecil(u.lamaDiubah != null ? waktu(u.lamaDiubah) : tanggal(u.lamaTanggal)),
                                  ],
                                ),
                                const Text('  →  ', style: TextStyle(fontSize: 13)),
                                Text(
                                  rupiah(u.baru),
                                  style: const TextStyle(
                                      fontSize: 13, fontWeight: FontWeight.w700, color: Color(0xFFDC2626)),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
      ),
      actions: [
        TextButton(onPressed: _loading ? null : () => Navigator.pop(context, false), child: const Text('Nanti')),
        FilledButton(
          onPressed: list == null || _loading ? null : _simpan,
          child:
              Text(_dipilih.isEmpty ? 'Simpan (semua pakai harga lama)' : 'Update ${_dipilih.length} produk terpilih'),
        ),
      ],
    );
  }
}
