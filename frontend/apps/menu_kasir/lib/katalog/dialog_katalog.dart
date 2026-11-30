import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../util/format.dart';
import '../widgets/dialogs.dart';
import 'models.dart';
import 'ui.dart';

String? _isi(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();

int? _tahun(TextEditingController c) => int.tryParse(c.text.trim());

abstract class _FormState<T extends StatefulWidget> extends State<T> {
  bool loading = false;
  String? pesanError;

  Future<void> kirim(Future<void> Function() aksi) async {
    setState(() {
      loading = true;
      pesanError = null;
    });
    try {
      await aksi();
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (mounted) setState(() => pesanError = e.message);
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  void gagal(String pesan) => setState(() => pesanError = pesan);

  Widget get kotakError => pesanError == null
      ? const SizedBox.shrink()
      : Container(
          width: double.infinity,
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: const Color(0xFFFEF2F2), borderRadius: BorderRadius.circular(8)),
          child: Text(pesanError!, style: const TextStyle(color: Color(0xFFB91C1C), fontSize: 13)),
        );
}

Future<bool> _tampil(BuildContext context, Widget dialog) async =>
    await showDialog<bool>(context: context, barrierDismissible: false, builder: (_) => dialog) ?? false;

// ─── Setting Nama ────────────────────────────────────────────────────────────

Future<bool> dialogMaster(BuildContext context, ApiService api, JenisMaster jenis, {MasterItem? item}) =>
    _tampil(context, _DialogMaster(api: api, jenis: jenis, item: item));

class _DialogMaster extends StatefulWidget {
  final ApiService api;
  final JenisMaster jenis;
  final MasterItem? item;

  const _DialogMaster({required this.api, required this.jenis, this.item});

  @override
  State<_DialogMaster> createState() => _DialogMasterState();
}

class _DialogMasterState extends _FormState<_DialogMaster> {
  late final _nama = TextEditingController(text: widget.item?.nama);
  late final _kode = TextEditingController(text: widget.item?.kode);
  late final _layar = TextEditingController(text: widget.item?.namaLayar);
  late final _namaBarcode = TextEditingController(text: widget.item?.namaBarcode);
  late final _kunci = TextEditingController(text: widget.item?.kataKunci);

  void _simpan() {
    if (_nama.text.trim().isEmpty) return gagal('${widget.jenis == JenisMaster.rak ? 'Kode rak' : 'Nama'} wajib diisi');
    final body = switch (widget.jenis) {
      JenisMaster.produk => {'nama': _nama.text.trim(), 'kode_barcode': _kode.text.trim().toUpperCase(), 'kata_kunci': _kunci.text.trim()},
      JenisMaster.mobil => {
          'nama': _nama.text.trim(),
          'nama_layar': _layar.text.trim(),
          'nama_barcode': _namaBarcode.text.trim(),
          'kode_barcode': _kode.text.trim().toUpperCase(),
        },
      JenisMaster.merk || JenisMaster.sales => {'nama': _nama.text.trim(), 'kode_barcode': _kode.text.trim().toUpperCase()},
      JenisMaster.rak => {'kode': _nama.text.trim().toUpperCase()},
    };
    final path = '/master/${widget.jenis.path}';
    kirim(() => widget.item == null ? widget.api.post(path, body) : widget.api.put('$path/${widget.item!.id}', body));
  }

  @override
  Widget build(BuildContext context) {
    final j = widget.jenis;
    const kodeHint = 'Kosongkan untuk dibuat otomatis';
    // Panjang kode barcode mengikuti Setting Kode (default produk 3, lainnya 2).
    return FormDialog(
      judul: '${widget.item == null ? 'Tambah' : 'Edit'} ${j == JenisMaster.rak ? 'Rak' : 'Nama ${j.label}'}',
      labelAksi: widget.item == null ? 'Tambah' : 'Simpan',
      loading: loading,
      onAksi: _simpan,
      lebar: 480,
      child: Column(
        children: [
          kotakError,
          FieldBaris(
            label: j == JenisMaster.rak ? 'Kode Rak' : 'Nama ${j.label}',
            lebarLabel: 170,
            child: TextField(controller: _nama, autofocus: true, onSubmitted: (_) => _simpan()),
          ),
          if (j == JenisMaster.mobil) ...[
            FieldBaris(
              label: 'Nama di layar penjualan',
              lebarLabel: 170,
              child: TextField(controller: _layar, decoration: const InputDecoration(hintText: 'Kosong = sama dengan nama')),
            ),
            FieldBaris(
              label: 'Nama dicetak barcode',
              lebarLabel: 170,
              child: TextField(controller: _namaBarcode, decoration: const InputDecoration(hintText: kodeHint)),
            ),
          ],
          // Mobil: kode barcode selalu dibuat otomatis, yang dicetak di label adalah "Nama dicetak barcode".
          if (j != JenisMaster.rak && j != JenisMaster.mobil)
            FieldBaris(
              label: 'Kode Barcode',
              lebarLabel: 170,
              child: TextField(controller: _kode, decoration: const InputDecoration(hintText: kodeHint)),
            ),
          if (j == JenisMaster.produk) ...[
            const Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: EdgeInsets.only(bottom: 6),
                child: Text('Kata Kunci Produk', style: TextStyle(fontSize: 13.5, color: AppColors.textSecondary)),
              ),
            ),
            TextField(
              controller: _kunci,
              minLines: 3,
              maxLines: 5,
              decoration: const InputDecoration(hintText: 'Pisahkan dengan koma, mis. Brake Pad, Sepatu Rem'),
            ),
          ],
        ],
      ),
    );
  }
}

// ─── Tambah / Edit Produk ────────────────────────────────────────────────────

Future<bool> dialogProduk(BuildContext context, ApiService api, {ProdukDetail? produk}) =>
    _tampil(context, _DialogProduk(api: api, produk: produk));

class _BarisMobil {
  MasterItem? mobil;
  final TextEditingController dari;
  final TextEditingController sampai;
  final TextEditingController tipe;

  _BarisMobil({this.mobil, int? tahunDari, int? tahunSampai, String? tipe})
      : dari = TextEditingController(text: tahunDari?.toString()),
        sampai = TextEditingController(text: tahunSampai?.toString()),
        tipe = TextEditingController(text: tipe);

  void dispose() {
    dari.dispose();
    sampai.dispose();
    tipe.dispose();
  }
}

class _DialogProduk extends StatefulWidget {
  final ApiService api;
  final ProdukDetail? produk;

  const _DialogProduk({required this.api, this.produk});

  @override
  State<_DialogProduk> createState() => _DialogProdukState();
}

class _DialogProdukState extends _FormState<_DialogProduk> {
  List<MasterItem>? _namaList;
  List<MasterItem> _mobilList = const [];
  MasterItem? _nama;
  late final _note = TextEditingController(text: widget.produk?.note);
  final List<_BarisMobil> _baris = [];

  @override
  void initState() {
    super.initState();
    final p = widget.produk;
    if (p != null) {
      _nama = MasterItem(id: p.namaProdukId, nama: p.nama, kode: p.kodeBarcode);
      for (final m in p.mobil) {
        _baris.add(_BarisMobil(
          mobil: MasterItem(id: m.mobilId, nama: m.nama, namaLayar: m.namaLayar),
          tahunDari: m.tahunDari,
          tahunSampai: m.tahunSampai,
          tipe: m.tipe,
        ));
      }
    }
    if (_baris.isEmpty) _baris.add(_BarisMobil());
    _muat();
  }

  Future<void> _muat() async {
    try {
      final r = await Future.wait([ambilMaster(widget.api, JenisMaster.produk), ambilMaster(widget.api, JenisMaster.mobil)]);
      if (mounted) {
        setState(() {
          _namaList = r[0];
          _mobilList = r[1];
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => pesanError = e.message);
    }
  }

  @override
  void dispose() {
    _note.dispose();
    for (final b in _baris) {
      b.dispose();
    }
    super.dispose();
  }

  void _simpan() {
    if (_nama == null) return gagal('Pilih nama barang');
    final mobil = <Map<String, dynamic>>[];
    for (final b in _baris) {
      final kosong = b.mobil == null && b.dari.text.isEmpty && b.sampai.text.isEmpty && b.tipe.text.isEmpty;
      if (kosong) continue;
      if (b.mobil == null) return gagal('Ada baris mobil yang belum dipilih');
      final dari = _tahun(b.dari), sampai = _tahun(b.sampai);
      if (dari != null && sampai != null && sampai < dari) return gagal('Tahun sampai lebih kecil dari tahun dari');
      mobil.add({'mobil_id': b.mobil!.id, 'tahun_dari': dari, 'tahun_sampai': sampai, 'tipe': _isi(b.tipe)});
    }
    final body = {'nama_produk_id': _nama!.id, 'note': _note.text.trim(), 'mobil': mobil};
    kirim(() => widget.produk == null
        ? widget.api.post('/produk', body)
        : widget.api.put('/produk/${widget.produk!.id}', body));
  }

  Widget _barisMobil(int i) {
    final b = _baris[i];
    Widget tahun(TextEditingController c, String hint) => SizedBox(
          width: 84,
          child: TextField(
            controller: c,
            textAlign: TextAlign.center,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(4)],
            decoration: InputDecoration(hintText: hint, contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 12)),
          ),
        );
    const label = TextStyle(fontSize: 13, color: AppColors.textSecondary);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Expanded(
            child: PilihMaster(
              key: ObjectKey(b),
              items: _mobilList,
              awal: b.mobil,
              hint: 'Pilih mobil',
              onChanged: (m) => b.mobil = m,
            ),
          ),
          const SizedBox(width: 12),
          const Text('Tahun', style: label),
          const SizedBox(width: 6),
          tahun(b.dari, 'dari'),
          const Padding(padding: EdgeInsets.symmetric(horizontal: 4), child: Text('-')),
          tahun(b.sampai, 'sampai'),
          const SizedBox(width: 12),
          const Text('Tipe', style: label),
          const SizedBox(width: 6),
          SizedBox(width: 80, child: TextField(controller: b.tipe, decoration: const InputDecoration(hintText: 'G, E, ...'))),
          IconButton(
            tooltip: 'Hapus baris',
            icon: const Icon(Icons.close, size: 18),
            onPressed: () => setState(() {
              _baris.removeAt(i).dispose();
              if (_baris.isEmpty) _baris.add(_BarisMobil());
            }),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final siap = _namaList != null;
    return FormDialog(
      judul: widget.produk == null ? 'Tambah Produk' : 'Edit Produk',
      labelAksi: widget.produk == null ? 'Tambah' : 'Simpan',
      loading: loading,
      onAksi: siap ? _simpan : null,
      lebar: 780,
      child: !siap && pesanError == null
          ? const Padding(padding: EdgeInsets.all(24), child: Memuat())
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                kotakError,
                FieldBaris(
                  label: 'Nama barang',
                  child: PilihMaster(
                    items: _namaList ?? const [],
                    awal: _nama,
                    hint: 'Pilih nama barang',
                    onChanged: (m) => _nama = m,
                  ),
                ),
                const SizedBox(height: 4),
                const Text('Nama mobil', style: TextStyle(fontSize: 13.5, color: AppColors.textSecondary)),
                const SizedBox(height: 8),
                for (var i = 0; i < _baris.length; i++) _barisMobil(i),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () => setState(() => _baris.add(_BarisMobil())),
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('Mobil'),
                  ),
                ),
                const SizedBox(height: 8),
                const Text('Note', style: TextStyle(fontSize: 13.5, color: AppColors.textSecondary)),
                const SizedBox(height: 6),
                TextField(controller: _note, minLines: 2, maxLines: 4),
              ],
            ),
    );
  }
}

// ─── Tambah / Edit Merk ──────────────────────────────────────────────────────

Future<bool> dialogMerk(
  BuildContext context,
  ApiService api, {
  required String produkId,
  List<MobilProduk> mobil = const [],
  MerkDetail? merk,
  Set<String> merkSudahAda = const {},
}) =>
    _tampil(context, _DialogMerk(api: api, produkId: produkId, mobil: mobil, merk: merk, merkSudahAda: merkSudahAda));

class _DialogMerk extends StatefulWidget {
  final ApiService api;
  final String produkId;

  /// Daftar mobil produk; tiap mobil bisa diberi harga sendiri.
  final List<MobilProduk> mobil;
  final MerkDetail? merk;
  final Set<String> merkSudahAda;

  const _DialogMerk({
    required this.api,
    required this.produkId,
    required this.mobil,
    this.merk,
    required this.merkSudahAda,
  });

  @override
  State<_DialogMerk> createState() => _DialogMerkState();
}

class _DialogMerkState extends _FormState<_DialogMerk> {
  List<MasterItem>? _merkList;
  List<String> _rakList = const [];
  MasterItem? _merk;
  late final _pasaran = ctrlAngka(widget.merk?.hargaPasaran ?? 0, rupiah: true);
  late final _bengkel = ctrlAngka(widget.merk?.hargaBengkel ?? 0, rupiah: true);
  late final _ideal = ctrlAngka(widget.merk?.stokIdeal ?? 0);
  late final _sku = TextEditingController(text: widget.merk?.sku);
  late final _rak = TextEditingController(text: widget.merk?.rak);
  late bool _idealOtomatis = widget.merk?.stokIdealOtomatis ?? true;
  late bool _pasaranOtomatis = widget.merk?.hargaPasaranOtomatis ?? false;

  /// Satu isian per mobil (mobil yang sama dengan tahun berbeda memakai satu harga).
  late final Map<String, (String, TextEditingController)> _hargaMobil = {
    for (final mo in widget.mobil)
      if (mo.mobilId.isNotEmpty)
        mo.mobilId: (
          mo.namaLayar.isEmpty ? mo.nama : mo.namaLayar,
          ctrlAngka(
            widget.merk?.hargaMobil.where((h) => h.mobilId == mo.mobilId).firstOrNull?.harga ?? 0,
            rupiah: true,
          ),
        ),
  };

  bool get _edit => widget.merk != null;
  bool get _berkelompok => widget.merk?.kelompokId != null;

  @override
  void initState() {
    super.initState();
    _muat();
  }

  Future<void> _muat() async {
    try {
      final r = await Future.wait([
        if (!_edit) ambilMaster(widget.api, JenisMaster.merk),
        ambilMaster(widget.api, JenisMaster.rak),
      ]);
      if (!mounted) return;
      setState(() {
        _rakList = r.last.map((e) => e.nama).toList();
        _merkList = _edit ? const [] : r.first.where((m) => !widget.merkSudahAda.contains(m.id)).toList();
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => pesanError = e.message);
    }
  }

  @override
  void dispose() {
    for (final c in [_pasaran, _bengkel, _ideal, _sku, _rak, ..._hargaMobil.values.map((e) => e.$2)]) {
      c.dispose();
    }
    super.dispose();
  }

  void _simpan() {
    if (!_edit && _merk == null) return gagal('Pilih merk');
    final pasaran = parseRupiah(_pasaran.text);
    final body = <String, dynamic>{
      'harga_bengkel': parseRupiah(_bengkel.text),
      'harga_pasaran_otomatis': _pasaranOtomatis,
      'sku': _isi(_sku),
      'rak': _isi(_rak)?.toUpperCase(),
      if (_hargaMobil.isNotEmpty)
        'harga_mobil': [
          for (final e in _hargaMobil.entries) {'mobil_id': e.key, 'harga': parseRupiah(e.value.$2.text)},
        ],
    };
    if (!_edit || pasaran != widget.merk!.hargaPasaran) body['harga_pasaran'] = pasaran;
    if (!_berkelompok) {
      body['stok_ideal'] = parseRupiah(_ideal.text);
      body['stok_ideal_otomatis'] = _idealOtomatis;
    }
    if (_edit) {
      kirim(() => widget.api.put('/produk-merk/${widget.merk!.id}', body));
    } else {
      body['merk_id'] = _merk!.id;
      kirim(() => widget.api.post('/produk/${widget.produkId}/merk', body));
    }
  }

  Widget _otomatis(bool nilai, ValueChanged<bool> ubah) => Padding(
        padding: const EdgeInsets.only(left: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Checkbox(value: nilai, visualDensity: VisualDensity.compact, onChanged: (v) => setState(() => ubah(v ?? false))),
            const Text('Otomatis', style: TextStyle(fontSize: 13)),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final siap = _merkList != null;
    return FormDialog(
      judul: _edit ? 'Edit Merk ${widget.merk!.nama}' : 'Tambah Merk',
      labelAksi: _edit ? 'Simpan' : 'Tambah',
      loading: loading,
      onAksi: siap ? _simpan : null,
      lebar: 520,
      child: !siap && pesanError == null
          ? const Padding(padding: EdgeInsets.all(24), child: Memuat())
          : Column(
              children: [
                kotakError,
                if (!_edit)
                  FieldBaris(
                    label: 'Pilih Merk',
                    child: PilihMaster(items: _merkList ?? const [], hint: 'Pilih merk', onChanged: (m) => _merk = m),
                  ),
                FieldBaris(
                  label: 'Harga Pasaran',
                  child: Row(children: [
                    Expanded(child: IsianAngka(controller: _pasaran, rupiah: true)),
                    _otomatis(_pasaranOtomatis, (v) => _pasaranOtomatis = v),
                  ]),
                ),
                FieldBaris(label: 'Harga Bengkel', child: IsianAngka(controller: _bengkel, rupiah: true)),
                if (!_berkelompok)
                  FieldBaris(
                    label: 'Stok Ideal',
                    child: Row(children: [
                      Expanded(
                        child: IsianAngka(
                          controller: _ideal,
                          enabled: !_idealOtomatis,
                          hint: _idealOtomatis ? 'Dihitung otomatis' : null,
                        ),
                      ),
                      _otomatis(_idealOtomatis, (v) => _idealOtomatis = v),
                    ]),
                  ),
                FieldBaris(label: 'SKU', child: TextField(controller: _sku)),
                FieldBaris(label: 'Rak', child: IsianSaran(controller: _rak, saran: _rakList, hint: 'mis. D8')),
                if (_hargaMobil.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  const Align(
                    alignment: Alignment.centerLeft,
                    child: Text('Harga per Mobil', style: TextStyle(fontSize: 13.5, color: AppColors.textSecondary)),
                  ),
                  const SizedBox(height: 4),
                  for (final e in _hargaMobil.values)
                    FieldBaris(label: e.$1, child: IsianAngka(controller: e.$2, rupiah: true, hint: 'Kosong = tidak diatur')),
                ],
              ],
            ),
    );
  }
}

// ─── Edit Harga: pasaran, bengkel, per mobil ─────────────────────────────────

Future<bool> dialogHarga(BuildContext context, ApiService api, HargaPasaranRow row) =>
    _tampil(context, _DialogHarga(api: api, row: row));

class _DialogHarga extends StatefulWidget {
  final ApiService api;
  final HargaPasaranRow row;

  const _DialogHarga({required this.api, required this.row});

  @override
  State<_DialogHarga> createState() => _DialogHargaState();
}

class _DialogHargaState extends _FormState<_DialogHarga> {
  late final _pasaran = ctrlAngka(widget.row.hargaPasaran, rupiah: true);
  late final _bengkel = ctrlAngka(widget.row.hargaBengkel, rupiah: true);
  late bool _otomatis = widget.row.hargaPasaranOtomatis;

  /// Satu isian per mobil (mobil yang sama dengan tahun berbeda memakai satu harga).
  late final Map<String, (String, TextEditingController)> _hargaMobil = {
    for (final mo in widget.row.daftarMobil)
      if (mo.mobilId.isNotEmpty)
        mo.mobilId: (
          mo.namaLayar.isEmpty ? mo.nama : mo.namaLayar,
          ctrlAngka(
            widget.row.hargaMobil.where((h) => h.mobilId == mo.mobilId).firstOrNull?.harga ?? 0,
            rupiah: true,
          ),
        ),
  };

  /// Batch stok merk ini di toko ini + isian harga modal masing-masing (null = masih dimuat).
  List<(StokBatch, TextEditingController)>? _batch;

  @override
  void initState() {
    super.initState();
    _muatBatch();
  }

  Future<void> _muatBatch() async {
    try {
      final p = ProdukDetail.fromJson(await widget.api.get('/produk/${widget.row.produkId}') as Map<String, dynamic>);
      final m = p.semuaMerk.where((m) => m.id == widget.row.produkMerkId).firstOrNull;
      final stok = [...?m?.stok]..sort((a, b) => (b.sisa > 0 ? 1 : 0) - (a.sisa > 0 ? 1 : 0));
      if (mounted) setState(() => _batch = [for (final s in stok) (s, ctrlAngka(s.hargaModal, rupiah: true))]);
    } on ApiException catch (e) {
      if (mounted) setState(() => pesanError = 'Gagal memuat batch stok: ${e.message}');
    }
  }

  @override
  void dispose() {
    for (final c in [_pasaran, _bengkel, ..._hargaMobil.values.map((e) => e.$2), ...?_batch?.map((b) => b.$2)]) {
      c.dispose();
    }
    super.dispose();
  }

  void _simpan() {
    final r = widget.row;
    final pasaran = parseRupiah(_pasaran.text);
    // Hanya batch yang modalnya diubah yang dikirim.
    final modalBerubah = [
      for (final (s, c) in _batch ?? const <(StokBatch, TextEditingController)>[])
        if (parseRupiah(c.text) != s.hargaModal) (s.id, parseRupiah(c.text)),
    ];
    kirim(() async {
      for (final (id, modal) in modalBerubah) {
        await widget.api.put('/stok/$id', {'harga_modal': modal});
      }
      await widget.api.put('/produk-merk/${r.produkMerkId}', {
          if (pasaran != r.hargaPasaran) 'harga_pasaran': pasaran,
          'harga_pasaran_otomatis': _otomatis,
          'harga_bengkel': parseRupiah(_bengkel.text),
          if (_hargaMobil.isNotEmpty)
            'harga_mobil': [
              for (final e in _hargaMobil.entries) {'mobil_id': e.key, 'harga': parseRupiah(e.value.$2.text)},
            ],
        });
    });
  }

  Widget _daftarBatch() {
    final batch = _batch;
    if (batch == null) return const Padding(padding: EdgeInsets.all(12), child: Memuat());
    if (batch.isEmpty) return const TeksKecil('Belum ada stok masuk untuk merk ini di toko ini.');
    return Column(
      children: [
        for (final (s, c) in batch)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${s.sales.isEmpty ? 'Tanpa sales' : s.sales}  ·  ${tanggal(s.tanggalMasuk)}',
                        style: TextStyle(fontSize: 13, color: s.sisa > 0 ? AppColors.textPrimary : AppColors.textMuted),
                      ),
                      TeksKecil('${s.barcode}  ·  sisa ${s.sisa} dari ${s.jumlah}${s.sisa == 0 ? ' (habis)' : ''}'),
                    ],
                  ),
                ),
                SizedBox(width: 150, child: IsianAngka(controller: c, rupiah: true)),
              ],
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.row;
    return FormDialog(
      judul: 'Edit Harga ${r.produk} ${r.merk}',
      loading: loading,
      onAksi: _simpan,
      lebar: 560,
      child: Column(
        children: [
          kotakError,
          FieldBaris(
            label: 'Harga Pasaran',
            child: Row(children: [
              Expanded(child: IsianAngka(controller: _pasaran, rupiah: true, autofocus: true)),
              const SizedBox(width: 8),
              Checkbox(
                value: _otomatis,
                visualDensity: VisualDensity.compact,
                onChanged: (v) => setState(() => _otomatis = v ?? false),
              ),
              const Text('Otomatis', style: TextStyle(fontSize: 13)),
            ]),
          ),
          if (_otomatis)
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: TeksKecil('Otomatis: ikut rata-rata harga jual sesuai Setting Harga Pasaran Otomatis.'),
            ),
          FieldBaris(label: 'Harga Bengkel', child: IsianAngka(controller: _bengkel, rupiah: true)),
          if (_hargaMobil.isNotEmpty) ...[
            const SizedBox(height: 4),
            const Align(
              alignment: Alignment.centerLeft,
              child: Text('Harga per Mobil', style: TextStyle(fontSize: 13.5, color: AppColors.textSecondary)),
            ),
            const SizedBox(height: 4),
            for (final e in _hargaMobil.values)
              FieldBaris(label: e.$1, child: IsianAngka(controller: e.$2, rupiah: true, hint: 'Kosong = tidak diatur')),
          ] else
            const TeksKecil('Produk ini belum punya daftar mobil, jadi harga per mobil belum bisa diisi.'),
          const SizedBox(height: 12),
          const Align(
            alignment: Alignment.centerLeft,
            child: Text('Harga Modal per Batch Stok', style: TextStyle(fontSize: 13.5, color: AppColors.textSecondary)),
          ),
          const SizedBox(height: 6),
          _daftarBatch(),
        ],
      ),
    );
  }
}

// ─── Tambah / Edit Stok ──────────────────────────────────────────────────────

Future<bool> dialogStok(BuildContext context, ApiService api, {required MerkDetail merk, StokBatch? stok}) =>
    _tampil(context, _DialogStok(api: api, merk: merk, stok: stok));

class _DialogStok extends StatefulWidget {
  final ApiService api;
  final MerkDetail merk;
  final StokBatch? stok;

  const _DialogStok({required this.api, required this.merk, this.stok});

  @override
  State<_DialogStok> createState() => _DialogStokState();
}

class _DialogStokState extends _FormState<_DialogStok> {
  List<MasterItem>? _salesList;
  List<String> _rakList = const [];
  MasterItem? _sales;
  late final _harga = ctrlAngka(widget.stok?.hargaModal ?? 0, rupiah: true);
  late final _jumlah = ctrlAngka(widget.stok?.jumlah ?? 0);
  late final _barcode = TextEditingController(text: widget.stok?.barcode);
  late final _rak = TextEditingController(text: widget.stok?.rak ?? widget.merk.rak);

  @override
  void initState() {
    super.initState();
    final s = widget.stok;
    if (s?.salesId != null) _sales = MasterItem(id: s!.salesId!, nama: s.sales);
    _muat();
  }

  Future<void> _muat() async {
    try {
      final r = await Future.wait([ambilMaster(widget.api, JenisMaster.sales), ambilMaster(widget.api, JenisMaster.rak)]);
      if (!mounted) return;
      setState(() {
        _salesList = r[0];
        _rakList = r[1].map((e) => e.nama).toList();
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => pesanError = e.message);
    }
  }

  @override
  void dispose() {
    for (final c in [_harga, _jumlah, _barcode, _rak]) {
      c.dispose();
    }
    super.dispose();
  }

  void _simpan() {
    if (_sales == null) return gagal('Pilih sales');
    final harga = parseRupiah(_harga.text), jumlah = parseRupiah(_jumlah.text);
    if (harga <= 0) return gagal('Harga satuan wajib diisi');
    if (jumlah <= 0) return gagal('Jumlah stok wajib diisi');
    final body = {
      'sales_id': _sales!.id,
      'harga_modal': harga,
      'jumlah': jumlah,
      'barcode': _isi(_barcode),
      'rak': _isi(_rak)?.toUpperCase(),
    };
    kirim(() => widget.stok == null
        ? widget.api.post('/produk-merk/${widget.merk.id}/stok', body)
        : widget.api.put('/stok/${widget.stok!.id}', body));
  }

  @override
  Widget build(BuildContext context) {
    final siap = _salesList != null;
    final edit = widget.stok != null;
    return FormDialog(
      judul: '${edit ? 'Edit' : 'Tambah'} Stok — ${widget.merk.nama}',
      labelAksi: edit ? 'Simpan' : 'Tambah',
      loading: loading,
      onAksi: siap ? _simpan : null,
      child: !siap && pesanError == null
          ? const Padding(padding: EdgeInsets.all(24), child: Memuat())
          : Column(
              children: [
                kotakError,
                FieldBaris(
                  label: edit ? 'Sales' : 'Pilih Sales',
                  child: PilihMaster(items: _salesList ?? const [], awal: _sales, hint: 'Pilih sales', onChanged: (m) => _sales = m),
                ),
                FieldBaris(label: 'Harga Satuan', child: IsianAngka(controller: _harga, rupiah: true)),
                FieldBaris(label: 'Jumlah Stok', child: IsianAngka(controller: _jumlah)),
                if (edit && widget.stok!.sisa != widget.stok!.jumlah)
                  Padding(
                    padding: const EdgeInsets.only(left: 130, bottom: 10),
                    child: TeksKecil('Sisa sekarang ${widget.stok!.sisa}; sisa ikut berubah sebesar selisih jumlah.'),
                  ),
                FieldBaris(
                  label: 'Barcode',
                  child: TextField(controller: _barcode, decoration: const InputDecoration(hintText: 'Kosongkan untuk dibuat otomatis')),
                ),
                FieldBaris(label: 'No Rak', child: IsianSaran(controller: _rak, saran: _rakList)),
              ],
            ),
    );
  }
}

// ─── Kelompok Merk ───────────────────────────────────────────────────────────

Future<bool> dialogKelompok(BuildContext context, ApiService api, {required ProdukDetail produk, KelompokMerk? kelompok}) =>
    _tampil(context, _DialogKelompok(api: api, produk: produk, kelompok: kelompok));

class _DialogKelompok extends StatefulWidget {
  final ApiService api;
  final ProdukDetail produk;
  final KelompokMerk? kelompok;

  const _DialogKelompok({required this.api, required this.produk, this.kelompok});

  @override
  State<_DialogKelompok> createState() => _DialogKelompokState();
}

class _DialogKelompokState extends _FormState<_DialogKelompok> {
  late final _nama = TextEditingController(text: widget.kelompok?.nama);
  late final _ideal = ctrlAngka(widget.kelompok?.stokIdeal ?? 0);
  late bool _otomatis = widget.kelompok?.stokIdealOtomatis ?? true;
  late final List<MerkDetail> _pilihan = [...?widget.kelompok?.merk, ...widget.produk.merk];
  late final Set<String> _dipilih = {...?widget.kelompok?.merk.map((m) => m.id)};

  @override
  void dispose() {
    _nama.dispose();
    _ideal.dispose();
    super.dispose();
  }

  void _ubahPilihan(MerkDetail m, bool pilih) {
    setState(() => pilih ? _dipilih.add(m.id) : _dipilih.remove(m.id));
    if (widget.kelompok == null && !_otomatis) {
      final total = _pilihan.where((x) => _dipilih.contains(x.id)).fold<int>(0, (s, x) => s + x.stokIdeal);
      _ideal.text = total == 0 ? '' : '$total';
    }
  }

  Future<void> _simpan() async {
    if (_nama.text.trim().isEmpty) return gagal('Nama kelompok wajib diisi');
    if (_dipilih.length < 2) {
      return gagal(widget.kelompok == null
          ? 'Pilih minimal 2 merk'
          : 'Kelompok minimal 2 merk. Gunakan Hapus Kelompok untuk membubarkan.');
    }
    final ideal = parseRupiah(_ideal.text);
    final k = widget.kelompok;
    if (k == null) {
      kirim(() => widget.api.post('/produk/${widget.produk.id}/kelompok', {
            'nama': _nama.text.trim(),
            'stok_ideal': _otomatis ? 0 : ideal,
            'stok_ideal_otomatis': _otomatis,
            'produk_merk_ids': _dipilih.toList(),
          }));
      return;
    }
    final keluar = k.merk.where((m) => !_dipilih.contains(m.id)).toList();
    final body = <String, dynamic>{
      'nama': _nama.text.trim(),
      if (!_otomatis) 'stok_ideal': ideal,
      'stok_ideal_otomatis': _otomatis,
      'produk_merk_ids': _dipilih.toList(),
    };
    if (keluar.isNotEmpty) {
      final hasil = await showDialog<(int, Map<String, int>)>(
        context: context,
        builder: (_) => _KonfirmasiKeluar(stokIdealKelompok: _otomatis ? null : ideal, keluar: keluar),
      );
      if (hasil == null) return;
      if (!_otomatis) body['stok_ideal'] = hasil.$1;
      body['stok_ideal_keluar'] = hasil.$2;
    }
    kirim(() => widget.api.put('/kelompok/${k.id}', body));
  }

  @override
  Widget build(BuildContext context) {
    return FormDialog(
      judul: widget.kelompok == null ? 'Tambahkan Kelompok Merk' : 'Edit Kelompok Merk',
      labelAksi: widget.kelompok == null ? 'Tambahkan' : 'Edit',
      loading: loading,
      onAksi: _simpan,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          kotakError,
          FieldBaris(
            label: 'Nama',
            child: TextField(controller: _nama, autofocus: true, decoration: const InputDecoration(hintText: 'mis. Kualitas Sedang')),
          ),
          const Text('Pilih Merk', style: TextStyle(fontSize: 13.5, color: AppColors.textSecondary)),
          const SizedBox(height: 4),
          if (_pilihan.length < 2)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: TeksKecil('Butuh minimal 2 merk yang belum berkelompok di produk ini.'),
            ),
          Wrap(
            spacing: 4,
            children: [
              for (final m in _pilihan)
                SizedBox(
                  width: 200,
                  child: CheckboxListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: _dipilih.contains(m.id),
                    onChanged: (v) => _ubahPilihan(m, v ?? false),
                    title: Text(m.nama, style: const TextStyle(fontSize: 13.5)),
                    subtitle: TeksKecil('stok ${m.totalStok}'),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          FieldBaris(
            label: 'Stok Ideal',
            child: Row(children: [
              Expanded(
                child: IsianAngka(controller: _ideal, enabled: !_otomatis, hint: _otomatis ? 'Dihitung otomatis' : null),
              ),
              const SizedBox(width: 8),
              Checkbox(
                value: _otomatis,
                visualDensity: VisualDensity.compact,
                onChanged: (v) => setState(() => _otomatis = v ?? false),
              ),
              const Text('Otomatis', style: TextStyle(fontSize: 13)),
            ]),
          ),
          const TeksKecil('Merk yang tersedia adalah merk yang sudah ditambahkan ke produk ini.'),
        ],
      ),
    );
  }
}

class _KonfirmasiKeluar extends StatefulWidget {
  /// null = stok ideal kelompok dihitung otomatis, tidak perlu diisi.
  final int? stokIdealKelompok;
  final List<MerkDetail> keluar;

  const _KonfirmasiKeluar({required this.stokIdealKelompok, required this.keluar});

  @override
  State<_KonfirmasiKeluar> createState() => _KonfirmasiKeluarState();
}

class _KonfirmasiKeluarState extends State<_KonfirmasiKeluar> {
  late final _kelompok = ctrlAngka(widget.stokIdealKelompok ?? 0);
  late final Map<String, TextEditingController> _merk = {
    for (final m in widget.keluar) m.id: ctrlAngka(m.stokIdeal),
  };

  @override
  void dispose() {
    _kelompok.dispose();
    for (final c in _merk.values) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FormDialog(
      judul: 'Apakah sudah benar?',
      labelAksi: 'Ya, Benar',
      lebar: 420,
      onAksi: () => Navigator.pop(context, (
        parseRupiah(_kelompok.text),
        {for (final e in _merk.entries) e.key: parseRupiah(e.value.text)},
      )),
      child: Column(
        children: [
          if (widget.stokIdealKelompok != null)
            FieldBaris(label: 'Stok ideal kelompok', lebarLabel: 170, child: IsianAngka(controller: _kelompok)),
          for (final m in widget.keluar)
            FieldBaris(label: 'Stok ideal ${m.nama}', lebarLabel: 170, child: IsianAngka(controller: _merk[m.id]!)),
        ],
      ),
    );
  }
}
