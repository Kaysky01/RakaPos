import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../util/format.dart';
import '../widgets/app_table.dart';
import '../widgets/dialogs.dart';

// Popup Daftar Karyawan (PDF hal. 57–59): Tambah/Edit Karyawan, Buka (detail gaji, point, tidak hadir, history
// transaksi), Bayar Gaji, dan Buat Akun Login untuk karyawan yang belum punya akun.

const _peran = {'admin': 'Admin', 'kasir': 'Kasir', 'penjualan': 'Penjualan'};
const _jenisTransaksi = {'harian': 'Uang Harian', 'bon': 'Bon', 'gaji': 'Ambil Gaji Bulanan'};
const _namaBulan = [
  'Januari',
  'Februari',
  'Maret',
  'April',
  'Mei',
  'Juni',
  'Juli',
  'Agustus',
  'September',
  'Oktober',
  'November',
  'Desember'
];

int _n(Object? v) => (v as num?)?.toInt() ?? 0;
final _fmtRupiah = [FilteringTextInputFormatter.digitsOnly, RibuanFormatter()];

Widget _kotakError(String pesan) => Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: const Color(0xFFFEF2F2), borderRadius: BorderRadius.circular(8)),
      child: Text(pesan, style: const TextStyle(color: Color(0xFFB91C1C), fontSize: 13)),
    );

// ─── Tambah / Edit Karyawan ─────────────────────────────────────────────────

/// [data] null = Tambah Karyawan; isi = Edit Karyawan (data dari GET /karyawan/:id). True kalau tersimpan.
Future<bool> dialogFormKaryawan(BuildContext context, ApiService api, {Map<String, dynamic>? data}) async =>
    await showDialog<bool>(
        context: context, barrierDismissible: false, builder: (_) => _FormKaryawan(api: api, data: data)) ??
    false;

class _FormKaryawan extends StatefulWidget {
  final ApiService api;
  final Map<String, dynamic>? data;

  const _FormKaryawan({required this.api, this.data});

  @override
  State<_FormKaryawan> createState() => _FormKaryawanState();
}

class _FormKaryawanState extends State<_FormKaryawan> {
  late final Map<String, dynamic> _d = widget.data ?? const {};
  late final _nama = TextEditingController(text: _d['nama'] as String? ?? '');
  late final _pekerjaan = TextEditingController(text: _d['pekerjaan'] as String? ?? '');
  late final _telp = TextEditingController(text: _d['telp'] as String? ?? '');
  late final _alamat = TextEditingController(text: _d['alamat'] as String? ?? '');
  late final int _gajiAwal = _d['gaji_baru'] != null ? _n(_d['gaji_baru']) : _n(_d['gaji_bulanan']);
  late final _gaji = TextEditingController(text: _gajiAwal > 0 ? angka(_gajiAwal) : '');
  late final _harian = TextEditingController(text: _n(_d['uang_harian']) > 0 ? angka(_n(_d['uang_harian'])) : '');
  late final _nilaiPoin = TextEditingController(text: _n(_d['nilai_poin']) > 0 ? angka(_n(_d['nilai_poin'])) : '');
  late DateTime? _masuk = DateTime.tryParse(_d['tanggal_masuk'] as String? ?? '');
  late DateTime? _gajiMulai = DateTime.tryParse(_d['gaji_baru_mulai'] as String? ?? '');
  bool _loading = false;
  String? _error;

  bool get _edit => widget.data != null;

  @override
  void dispose() {
    for (final c in [_nama, _pekerjaan, _telp, _alamat, _gaji, _harian, _nilaiPoin]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<DateTime?> _tanggal(DateTime? awal, String judul) => showDatePicker(
        context: context,
        initialDate: awal ?? DateTime.now(),
        firstDate: DateTime(1990),
        lastDate: DateTime.now().add(const Duration(days: 365 * 2)),
        helpText: judul,
      );

  Future<void> _simpan() async {
    if (_nama.text.trim().isEmpty) {
      setState(() => _error = 'Nama karyawan wajib diisi');
      return;
    }
    if (!await konfirmasi(context, judul: 'Apakah sudah benar?', ya: 'Ya, Benar') || !mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    final body = {
      'nama': _nama.text.trim(),
      'pekerjaan': _pekerjaan.text.trim(),
      'telp': _telp.text.trim(),
      'alamat': _alamat.text.trim(),
      'tanggal_masuk': _masuk == null ? '' : isoTanggal(_masuk!),
      'gaji_bulanan': parseRupiah(_gaji.text),
      'uang_harian': parseRupiah(_harian.text),
      'nilai_poin': parseRupiah(_nilaiPoin.text),
      if (_edit) 'gaji_mulai': _gajiMulai == null ? '' : isoTanggal(_gajiMulai!),
    };
    try {
      if (_edit) {
        await widget.api.put('/karyawan/${_d['id']}', body);
      } else {
        await widget.api.post('/karyawan', body);
      }
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Widget _isian(TextEditingController c, {bool rupiah = false, String? hint, bool autofocus = false}) => TextField(
        controller: c,
        autofocus: autofocus,
        style: const TextStyle(fontSize: 13.5),
        inputFormatters: rupiah ? _fmtRupiah : null,
        decoration: InputDecoration(isDense: true, prefixText: rupiah ? 'Rp ' : null, hintText: hint),
      );

  @override
  Widget build(BuildContext context) {
    final gajiBerubah = _edit && parseRupiah(_gaji.text) != _gajiAwal;
    return FormDialog(
      judul: _edit ? 'Edit Karyawan' : 'Tambah Karyawan',
      labelAksi: _edit ? 'Selesai' : 'Tambah',
      loading: _loading,
      onAksi: _simpan,
      lebar: 540,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_error != null) _kotakError(_error!),
          FieldBaris(label: 'Nama', child: _isian(_nama, autofocus: !_edit)),
          FieldBaris(label: 'Pekerjaan', child: _isian(_pekerjaan, hint: 'mis. Penjualan, Mekanik, Kepala Toko')),
          FieldBaris(label: 'Telp', child: _isian(_telp)),
          FieldBaris(label: 'Alamat', child: _isian(_alamat)),
          FieldBaris(
            label: 'Tanggal masuk kerja',
            child: Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: () async {
                  final t = await _tanggal(_masuk, 'Tanggal masuk kerja');
                  if (t != null) setState(() => _masuk = t);
                },
                icon: const Icon(Icons.calendar_today_outlined, size: 16),
                label: Text(_masuk == null ? 'Pilih tanggal' : tanggal(isoTanggal(_masuk!))),
              ),
            ),
          ),
          FieldBaris(
            label: 'Gaji Bulanan',
            child: Row(children: [
              Expanded(
                child: TextField(
                  controller: _gaji,
                  style: const TextStyle(fontSize: 13.5),
                  inputFormatters: _fmtRupiah,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(isDense: true, prefixText: 'Rp '),
                ),
              ),
              if (_edit) ...[
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: () async {
                    final t = await _tanggal(_gajiMulai, 'Gaji baru dihitung mulai tanggal');
                    if (t != null) setState(() => _gajiMulai = t);
                  },
                  child: Text(_gajiMulai == null
                      ? 'Edit gaji dihitung mulai tanggal'
                      : 'Mulai ${tanggal(isoTanggal(_gajiMulai!))}'),
                ),
                if (_gajiMulai != null)
                  IconButton(
                    tooltip: 'Berlaku penuh bulan ini',
                    onPressed: () => setState(() => _gajiMulai = null),
                    icon: const Icon(Icons.close, size: 16, color: AppColors.textMuted),
                  ),
              ],
            ]),
          ),
          if (gajiBerubah || (_edit && _gajiMulai != null))
            Padding(
              padding: const EdgeInsets.only(left: 130, bottom: 10),
              child: Text(
                _gajiMulai == null
                    ? 'Gaji baru berlaku penuh mulai bulan ini.'
                    : 'Gaji baru dihitung mulai ${tanggal(isoTanggal(_gajiMulai!))}; bulan peralihan dihitung sebanding jumlah hari.',
                style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
              ),
            ),
          FieldBaris(label: 'Gaji Harian', child: _isian(_harian, rupiah: true, hint: 'uang harian saat hadir')),
          FieldBaris(label: '1 point', child: _isian(_nilaiPoin, rupiah: true, hint: 'nilai uang 1 point')),
          if (!_edit)
            const Text(
              'Karyawan baru belum punya akun login. Akun bisa dibuat dari menu Buka → Buat Akun Login.',
              style: TextStyle(fontSize: 12, color: AppColors.textMuted),
            ),
        ],
      ),
    );
  }
}

// ─── Buka Karyawan ─────────────────────────────────────────────────────────

/// Popup Buka: true kalau ada perubahan (bayar gaji, potong gaji, akun dibuat).
Future<bool> dialogBukaKaryawan(BuildContext context, ApiService api, String id) async =>
    await showDialog<bool>(context: context, builder: (_) => _BukaKaryawan(api: api, id: id)) ?? false;

class _BukaKaryawan extends StatefulWidget {
  final ApiService api;
  final String id;

  const _BukaKaryawan({required this.api, required this.id});

  @override
  State<_BukaKaryawan> createState() => _BukaKaryawanState();
}

class _BukaKaryawanState extends State<_BukaKaryawan> {
  Map<String, dynamic>? _d;
  DateTime _bulan = DateTime(DateTime.now().year, DateTime.now().month);
  String? _error;
  bool _berubah = false;

  bool get _bulanIni => _bulan.year == DateTime.now().year && _bulan.month == DateTime.now().month;

  @override
  void initState() {
    super.initState();
    _muat();
  }

  Future<void> _muat() async {
    try {
      final d = await widget.api.get('/karyawan/${widget.id}',
          query: {'bulan': '${_bulan.year}-${_bulan.month.toString().padLeft(2, '0')}'}) as Map<String, dynamic>;
      if (mounted) setState(() => _d = d);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  void _gantiBulan(int geser) {
    setState(() => _bulan = DateTime(_bulan.year, _bulan.month + geser));
    _muat();
  }

  Future<void> _potong(Map<String, dynamic> h, bool v) async {
    try {
      await widget.api.put('/kehadiran/${h['id']}/potong', {'potong_gaji': v});
      _berubah = true;
      _muat();
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    }
  }

  Future<void> _bayar() async {
    final d = _d!;
    if (await dialogBayarGaji(context, widget.api,
            id: widget.id, nama: d['nama'] as String, sisa: _n(d['sisa_gaji'])) &&
        mounted) {
      _berubah = true;
      tampilkanInfo(context, 'Gaji ${d['nama']} dibayar');
      _muat();
    }
  }

  Future<void> _buatAkun() async {
    final d = _d!;
    if (await dialogBuatAkun(context, widget.api, id: widget.id, nama: d['nama'] as String) && mounted) {
      _berubah = true;
      tampilkanInfo(context, 'Akun login ${d['nama']} dibuat');
      _muat();
    }
  }

  Widget _baris(String label, Widget nilai) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(children: [
          SizedBox(
              width: 130, child: Text(label, style: const TextStyle(fontSize: 13.5, color: AppColors.textSecondary))),
          Expanded(child: DefaultTextStyle.merge(style: const TextStyle(fontSize: 13.5), child: nilai)),
        ]),
      );

  Widget _judulBagian(String judul) => Row(children: [
        Text(judul, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5)),
        const SizedBox(width: 16),
        const Text('Tampilkan bulan :', style: TextStyle(fontSize: 12.5, color: AppColors.textMuted)),
        IconButton(
            visualDensity: VisualDensity.compact,
            onPressed: () => _gantiBulan(-1),
            icon: const Icon(Icons.chevron_left, size: 18)),
        Text(_bulanIni ? 'Bulan Ini' : '${_namaBulan[_bulan.month - 1]} ${_bulan.year}',
            style: const TextStyle(fontSize: 13)),
        IconButton(
          visualDensity: VisualDensity.compact,
          onPressed: _bulanIni ? null : () => _gantiBulan(1),
          icon: const Icon(Icons.chevron_right, size: 18),
        ),
      ]);

  Widget _isi(Map<String, dynamic> d) {
    final tidakHadir = (d['tidak_hadir'] as List? ?? const []).cast<Map<String, dynamic>>();
    final transaksi = (d['transaksi'] as List? ?? const []).cast<Map<String, dynamic>>();
    final poin = _n(d['poin']);
    final nilaiPoin = _n(d['nilai_poin']);
    final role = d['role'] as String? ?? '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _baris('Nama', Text(d['nama'] as String? ?? '', style: const TextStyle(fontWeight: FontWeight.w600))),
        _baris('Pekerjaan', Text(d['pekerjaan_label'] as String? ?? '-')),
        _baris('Telp', Text(d['telp'] as String? ?? '-')),
        _baris('Alamat', Text(d['alamat'] as String? ?? '-')),
        _baris('Tanggal masuk', Text(d['tanggal_masuk'] == null ? '-' : tanggal(d['tanggal_masuk']))),
        _baris(
          'Akun login',
          d['punya_akun'] == true
              ? Text('${d['username']} · ${_peran[role] ?? role}${d['aktif'] == false ? ' (nonaktif)' : ''}')
              : Row(children: [
                  const Text('Belum ada', style: TextStyle(color: AppColors.textMuted)),
                  const SizedBox(width: 12),
                  OutlinedButton.icon(
                    onPressed: _buatAkun,
                    icon: const Icon(Icons.person_add_alt, size: 16),
                    label: const Text('Buat Akun Login'),
                  ),
                ]),
        ),
        const Divider(height: 20),
        _baris(
          'Gaji Bulanan',
          Text([
            rupiah(_n(d['gaji_bulan'])),
            if (d['gaji_baru'] != null)
              '(gaji baru ${rupiah(_n(d['gaji_baru']))} mulai ${tanggal(d['gaji_baru_mulai'])})',
          ].join('  ')),
        ),
        _baris(
          'Sisa Gaji',
          Row(children: [
            Text(rupiah(_n(d['sisa_gaji'])),
                style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.accent)),
            if (_n(d['potongan']) > 0)
              Text('   (potong gaji ${rupiah(_n(d['potongan']))})',
                  style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
            const SizedBox(width: 16),
            if (_bulanIni)
              FilledButton(onPressed: _n(d['sisa_gaji']) > 0 ? _bayar : null, child: const Text('Bayar Sekarang')),
          ]),
        ),
        _baris('Uang Harian', Text(rupiah(_n(d['uang_harian'])))),
        _baris(
          'Point',
          Text(d['poin_aktif'] == false
              ? 'Sistem point dimatikan'
              : nilaiPoin > 0
                  ? '${angka(poin)} × ${rupiah(nilaiPoin)} = ${rupiah(poin * nilaiPoin)}'
                  : '${angka(poin)}  (nilai 1 point belum diisi)'),
        ),
        const SizedBox(height: 12),
        _judulBagian('Tidak Hadir'),
        if (tidakHadir.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Text('Tidak ada', style: TextStyle(fontSize: 13, color: AppColors.textMuted)),
          )
        else
          Panel(
            child: AppTable<Map<String, dynamic>>(
              kolom: const [
                Kolom('Tanggal', flex: 2),
                Kolom('Ijin', flex: 3),
                Kolom('Potong Gaji', flex: 2, align: TextAlign.center)
              ],
              rows: tidakHadir,
              sel: (h, _) => [
                Text(tanggal(h['tanggal']), style: const TextStyle(fontSize: 13)),
                Text(h['ijin'] as String? ?? '-', style: const TextStyle(fontSize: 13)),
                Center(child: Checkbox(value: h['potong_gaji'] == true, onChanged: (v) => _potong(h, v ?? false))),
              ],
            ),
          ),
        if (tidakHadir.isNotEmpty)
          const Padding(
            padding: EdgeInsets.only(top: 4),
            child: Text('Potong gaji = gaji bulanan ÷ 30 per hari.',
                style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
          ),
        const SizedBox(height: 12),
        _judulBagian('History Transaksi'),
        if (transaksi.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Text('Belum ada transaksi', style: TextStyle(fontSize: 13, color: AppColors.textMuted)),
          )
        else
          Panel(
            child: AppTable<Map<String, dynamic>>(
              kolom: const [
                Kolom('Jumlah', flex: 2, align: TextAlign.right),
                Kolom('Jenis', flex: 3),
                Kolom('Tanggal Transaksi', flex: 3),
              ],
              rows: transaksi,
              sel: (t, _) => [
                Text(angka(_n(t['jumlah'])), textAlign: TextAlign.right, style: const TextStyle(fontSize: 13)),
                Text(
                    '${_jenisTransaksi[t['jenis']] ?? t['jenis']} · ${t['metode'] == 'transfer' ? 'Transfer' : 'Cash'}',
                    style: const TextStyle(fontSize: 13)),
                Text(waktu(t['waktu']), style: const TextStyle(fontSize: 13)),
              ],
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 720, maxHeight: MediaQuery.of(context).size.height * 0.9),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(24, 20, 24, 0),
                child: _d == null
                    ? (_error == null
                        ? const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator()))
                        : _kotakError(_error!))
                    : _isi(_d!),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 16, 24, 20),
              child: Center(
                child: FilledButton(onPressed: () => Navigator.pop(context, _berubah), child: const Text('Selesai')),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─── Bayar Gaji ─────────────────────────────────────────────────────────────

Future<bool> dialogBayarGaji(BuildContext context, ApiService api,
        {required String id, required String nama, required int sisa}) async =>
    await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _BayarGaji(api: api, id: id, nama: nama, sisa: sisa)) ??
    false;

class _BayarGaji extends StatefulWidget {
  final ApiService api;
  final String id, nama;
  final int sisa;

  const _BayarGaji({required this.api, required this.id, required this.nama, required this.sisa});

  @override
  State<_BayarGaji> createState() => _BayarGajiState();
}

class _BayarGajiState extends State<_BayarGaji> {
  late final _jumlah = TextEditingController(text: angka(widget.sisa));
  String _metode = 'cash';
  bool _loading = false;
  String? _error;

  @override
  void dispose() {
    _jumlah.dispose();
    super.dispose();
  }

  Future<void> _bayar() async {
    final n = parseRupiah(_jumlah.text);
    if (n < 1) {
      setState(() => _error = 'Isi gaji yang diambil');
      return;
    }
    if (n > widget.sisa) {
      setState(() => _error = 'Melebihi sisa gaji ${rupiah(widget.sisa)}');
      return;
    }
    if (!await konfirmasi(context,
            judul: 'Apakah sudah benar?', pesan: 'Bayar gaji ${widget.nama} ${rupiah(n)}', ya: 'Ya, Bayar') ||
        !mounted) {
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await widget.api.post('/karyawan/${widget.id}/bayar-gaji', {'jumlah': n, 'metode': _metode});
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return FormDialog(
      judul: 'Bayar Gaji',
      labelAksi: 'Bayar',
      loading: _loading,
      onAksi: _bayar,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_error != null) _kotakError(_error!),
          FieldBaris(
              label: 'Sisa Gaji',
              child: Text(rupiah(widget.sisa), style: const TextStyle(fontWeight: FontWeight.w600))),
          FieldBaris(
            label: 'Gaji yang diambil',
            child: TextField(
              controller: _jumlah,
              autofocus: true,
              inputFormatters: _fmtRupiah,
              onSubmitted: (_) => _bayar(),
              decoration: const InputDecoration(isDense: true, prefixText: 'Rp '),
            ),
          ),
          FieldBaris(
            label: 'Metode pembayaran',
            child: SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'cash', label: Text('Cash')),
                ButtonSegment(value: 'transfer', label: Text('Transfer'))
              ],
              selected: {_metode},
              showSelectedIcon: false,
              onSelectionChanged: (v) => setState(() => _metode = v.first),
            ),
          ),
          const Text('Tercatat sebagai Ambil Gaji Bulanan di Pembukuan.',
              style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
        ],
      ),
    );
  }
}

// ─── Buat Akun Login dari karyawan ───────────────────────────────────────────

Future<bool> dialogBuatAkun(BuildContext context, ApiService api, {required String id, required String nama}) async =>
    await showDialog<bool>(
        context: context, barrierDismissible: false, builder: (_) => _BuatAkun(api: api, id: id, nama: nama)) ??
    false;

class _BuatAkun extends StatefulWidget {
  final ApiService api;
  final String id, nama;

  const _BuatAkun({required this.api, required this.id, required this.nama});

  @override
  State<_BuatAkun> createState() => _BuatAkunState();
}

class _BuatAkunState extends State<_BuatAkun> {
  final _username = TextEditingController();
  final _password = TextEditingController();
  String _role = 'penjualan';
  bool _loading = false;
  String? _error;

  @override
  void dispose() {
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _simpan() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await widget.api.post('/akun', {
        'nama': widget.nama,
        'username': _username.text.trim(),
        'password': _password.text,
        'role': _role,
        'karyawan_id': widget.id,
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
    return FormDialog(
      judul: 'Buat Akun Login · ${widget.nama}',
      loading: _loading,
      onAksi: _simpan,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_error != null) _kotakError(_error!),
          FieldBaris(
            label: 'Username',
            child: TextField(controller: _username, autofocus: true, decoration: const InputDecoration(isDense: true)),
          ),
          FieldBaris(
            label: 'Password',
            child: TextField(
              controller: _password,
              obscureText: true,
              decoration: const InputDecoration(isDense: true, hintText: 'minimal 6 karakter'),
            ),
          ),
          FieldBaris(
            label: 'Peran',
            child: SegmentedButton<String>(
              segments: [for (final e in _peran.entries) ButtonSegment(value: e.key, label: Text(e.value))],
              selected: {_role},
              showSelectedIcon: false,
              onSelectionChanged: (v) => setState(() => _role = v.first),
            ),
          ),
          const Text(
            'Akun memakai data karyawan ini, jadi gaji, uang harian, dan point tetap tersambung. '
            'Akses menu bisa diatur lagi di Setting Daftar Akun.',
            style: TextStyle(fontSize: 12, color: AppColors.textMuted),
          ),
        ],
      ),
    );
  }
}
