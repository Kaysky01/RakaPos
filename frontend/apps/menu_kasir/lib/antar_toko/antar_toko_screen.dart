import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../katalog/models.dart';
import '../katalog/ui.dart';
import '../providers/auth_provider.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../util/format.dart';
import '../widgets/app_table.dart';
import '../widgets/dialogs.dart';
import '../widgets/page_header.dart';
import 'dua_arah.dart';
import 'orderan_proses.dart';

/// Menu Antar Toko: surat kirim stok dari pusat ke cabang satu regional.
/// Pusat membuat kiriman (stok pusat langsung berkurang); cabang klik Terima (stok cabang bertambah dengan
/// modal & barcode yang sama). Kiriman yang belum diterima bisa dibatalkan pusat, stok kembali.
class AntarTokoScreen extends ConsumerStatefulWidget {
  const AntarTokoScreen({super.key});

  @override
  ConsumerState<AntarTokoScreen> createState() => _AntarTokoScreenState();
}

class _AntarTokoScreenState extends ConsumerState<AntarTokoScreen> {
  String _arah = '';
  bool _menunggu = false;

  /// Tampilkan (hanya toko pusat): 'list' = List Orderan, 'proses' = Orderan dalam proses, 'kirim' = surat kirim.
  String _tampil = 'kirim';

  /// Permintaan barang yang menunggu toko ini (notifikasi "Perlu Order" / tombol Permintaan Barang).
  int _diminta = 0;

  /// Kunci untuk memuat ulang Orderan dalam proses setelah barang dimasukkan dari List Orderan.
  int _versiProses = 0;

  bool get _cabang => ref.read(authProvider).user?.tipeToko == 'cabang';
  List<Map<String, dynamic>> _list = const [];
  List<({String id, String nama})> _tujuan = const [];
  bool _loading = true;
  Object? _error;

  ApiService get _api => ref.read(apiServiceProvider);

  @override
  void initState() {
    super.initState();
    _muat();
    _api.get('/antar-toko/tujuan').then((d) {
      if (mounted) {
        setState(() => _tujuan = [
              for (final t in (d as List).cast<Map<String, dynamic>>())
                (id: t['id'] as String, nama: t['nama'] as String),
            ]);
      }
    }).catchError((_) {});
  }

  Future<void> _muat() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final d = await _api.get('/antar-toko', query: {'arah': _arah, if (_menunggu) 'status': 'dikirim'}) as List;
      if (mounted) setState(() => _list = d.cast<Map<String, dynamic>>());
      _api.get('/antar-toko/permintaan', query: {'arah': 'masuk'}).then((m) {
        if (mounted) setState(() => _diminta = (m as List).length);
      }).catchError((_) {});
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _kirim() async {
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _DialogKirim(tujuan: _tujuan),
    );
    if (ok == true) {
      _muat();
      if (mounted) tampilkanInfo(context, 'Barang dikirim. Stok toko ini sudah dikurangi.');
    }
  }

  Future<void> _dialog(Widget w) async {
    final ok = await showDialog<bool>(context: context, barrierDismissible: false, builder: (_) => w);
    if (ok == true || w is DialogPermintaanCabang) _muat();
  }

  List<Widget> get _tombol => _cabang
      ? [
          OutlinedButton.icon(
            onPressed: () async {
              if (await orderBarangManual(context, ref)) _muat();
            },
            icon: const Icon(Icons.playlist_add, size: 18),
            label: const Text('Order Barang Manual'),
          ),
          OutlinedButton.icon(
            onPressed: () => _dialog(const DialogPermintaanPusat()),
            icon: Badge(
              isLabelVisible: _diminta > 0,
              label: Text('$_diminta'),
              child: const Icon(Icons.move_to_inbox_outlined, size: 18),
            ),
            label: const Text('Permintaan Barang'),
          ),
          OutlinedButton.icon(
            onPressed: () async {
              if (await returKePusat(context, ref)) _muat();
            },
            icon: const Icon(Icons.assignment_return_outlined, size: 18),
            label: const Text('Retur/kirim Barang'),
          ),
          OutlinedButton.icon(
            onPressed: () => exportOrderan(context, ref),
            icon: const Icon(Icons.file_download_outlined, size: 18),
            label: const Text('Export File Orderan'),
          ),
        ]
      : [
          if (_diminta > 0)
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: const Color(0xFFB45309)),
              onPressed: () => _dialog(const DialogPermintaanCabang()),
              icon: const Icon(Icons.notifications_active_outlined, size: 18),
              label: Text('Perlu Order ($_diminta)'),
            ),
          if (_tujuan.isNotEmpty)
            OutlinedButton.icon(
              onPressed: () => _dialog(const DialogMintaDariCabang()),
              icon: const Icon(Icons.call_received, size: 18),
              label: const Text('Order/Minta Barang Dari Toko Cabang'),
            ),
          Tooltip(
            message: _tujuan.isEmpty ? 'Kirim barang hanya dari toko pusat ke cabangnya' : '',
            child: FilledButton.icon(
              onPressed: _tujuan.isEmpty ? null : _kirim,
              icon: const Icon(Icons.local_shipping_outlined, size: 18),
              label: const Text('Kirim Barang ke Cabang'),
            ),
          ),
        ];

  Future<void> _buka(Map<String, dynamic> k) async {
    if (await bukaDetailKirim(context, k['id'] as String)) _muat();
  }

  @override
  Widget build(BuildContext context) {
    final masuk = _list.where((k) => k['arah'] == 'masuk' && k['status'] == 'dikirim').length;
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PageHeader(
            title: 'Antar Toko',
            badge: masuk > 0 ? '$masuk kiriman menunggu diterima' : null,
            action: Wrap(spacing: 8, runSpacing: 8, children: _tombol),
          ),
          if (_tujuan.isNotEmpty) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                const Text('Tampilkan :  ', style: TextStyle(color: AppColors.textSecondary)),
                SegmentedButton<String>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: 'list', icon: Icon(Icons.list_alt, size: 16), label: Text('List Orderan')),
                    ButtonSegment(value: 'kirim', icon: Icon(Icons.receipt_long, size: 16), label: Text('Surat kirim')),
                    ButtonSegment(
                        value: 'proses',
                        icon: Icon(Icons.pending_actions, size: 16),
                        label: Text('Orderan dalam proses')),
                  ],
                  selected: {_tampil},
                  onSelectionChanged: (s) => setState(() => _tampil = s.first),
                ),
              ],
            ),
          ],
          const SizedBox(height: 16),
          if (_tampil == 'list' && _tujuan.isNotEmpty)
            Expanded(child: ListOrderan(tujuan: _tujuan, onMasukOrderan: () => _versiProses++))
          else if (_tampil == 'proses' && _tujuan.isNotEmpty)
            Expanded(child: OrderanProses(key: ValueKey(_versiProses), tujuan: _tujuan, onTerkirim: _muat))
          else ...[
            Row(
              children: [
                SegmentedButton<String>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: '', label: Text('Semua')),
                    ButtonSegment(value: 'keluar', label: Text('Keluar (dikirim)')),
                    ButtonSegment(value: 'masuk', label: Text('Masuk (diterima)')),
                  ],
                  selected: {_arah},
                  onSelectionChanged: (s) {
                    _arah = s.first;
                    _muat();
                  },
                ),
                const SizedBox(width: 12),
                FilterChip(
                  label: const Text('Belum diterima saja'),
                  selected: _menunggu,
                  onSelected: (v) {
                    _menunggu = v;
                    _muat();
                  },
                ),
                const Spacer(),
                IconButton(tooltip: 'Muat ulang', onPressed: _muat, icon: const Icon(Icons.refresh)),
              ],
            ),
            const SizedBox(height: 12),
            Expanded(
              child: Panel(
                child: _error != null
                    ? Center(child: TextButton(onPressed: _muat, child: Text('$_error  ·  Coba lagi')))
                    : _loading && _list.isEmpty
                        ? const Center(child: CircularProgressIndicator())
                        : AppTable<Map<String, dynamic>>(
                            kolom: const [
                              Kolom('No Kirim', flex: 3),
                              Kolom('Tanggal', flex: 3),
                              Kolom('Dari → Ke', flex: 5),
                              Kolom('Jenis', flex: 1, align: TextAlign.center),
                              Kolom('Kirim / Terima', flex: 2, align: TextAlign.center),
                              Kolom('Nilai', flex: 3, align: TextAlign.right),
                              Kolom('Status', flex: 3, align: TextAlign.center),
                              Kolom('Aksi', flex: 2, align: TextAlign.center),
                            ],
                            rows: _list,
                            kosong: 'Belum ada kiriman antar toko',
                            onTapRow: (k, _) => _buka(k),
                            sel: (k, _) => [
                              Sel(
                                  '${k['no_kirim']}${switch (k['jenis']) {
                                    'retur' => '  · retur',
                                    'permintaan' => '  · permintaan',
                                    _ => '',
                                  }}',
                                  tebal: true),
                              Sel('${k['tanggal']}'),
                              Row(
                                children: [
                                  Icon(k['arah'] == 'keluar' ? Icons.north_east : Icons.south_west,
                                      size: 16,
                                      color: k['arah'] == 'keluar' ? const Color(0xFFB45309) : AppColors.success),
                                  const SizedBox(width: 6),
                                  Flexible(child: Sel('${k['dari']}  →  ${k['ke']}')),
                                ],
                              ),
                              Sel('${k['jumlah_jenis']}'),
                              Sel(k['status'] == 'diterima'
                                  ? '${k['jumlah_kirim']} / ${k['jumlah_terima']}'
                                  : '${k['jumlah_kirim']}'),
                              Sel(rupiah((k['nilai_jual'] as num? ?? k['nilai_modal'] as num).toInt())),
                              Center(child: _BadgeStatus(k['status'] as String, selisih: _selisih(k))),
                              TombolAksi(onBuka: () => _buka(k)),
                            ],
                          ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  static bool _selisih(Map<String, dynamic> k) => k['status'] == 'diterima' && k['jumlah_kirim'] != k['jumlah_terima'];
}

class _BadgeStatus extends StatelessWidget {
  final String status;
  final bool selisih;

  const _BadgeStatus(this.status, {this.selisih = false});

  @override
  Widget build(BuildContext context) {
    final (teks, fg, bg) = switch (status) {
      'dikirim' => ('Dalam perjalanan', const Color(0xFFB45309), AppColors.warningLight),
      'diterima' when selisih => ('Diterima (kurang)', const Color(0xFFB91C1C), AppColors.errorLight),
      'diterima' => ('Diterima', const Color(0xFF15803D), const Color(0xFFDCFCE7)),
      _ => ('Dibatalkan', AppColors.textSecondary, const Color(0xFFF1F5F9)),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(6)),
      child: Text(teks, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: fg)),
    );
  }
}

/// Popup detail surat kirim (dipakai juga dari Laporan Penjualan ke Toko Cabang). true = ada perubahan.
Future<bool> bukaDetailKirim(BuildContext context, String id) async =>
    await showDialog<bool>(context: context, builder: (_) => _DialogDetail(id: id)) ?? false;

/// "10%" → (0, 10); "1.500" → (1500, 0). Kosong = tanpa laba.
(int laba, double persen) bacaLaba(String s) {
  s = s.trim();
  if (s.endsWith('%')) return (0, double.tryParse(s.substring(0, s.length - 1).trim().replaceAll(',', '.')) ?? 0);
  return (parseRupiah(s), 0);
}

// ---------------------------------------------------------------- Kirim

/// Barang yang akan dikirim (satu produk_merk).
class _Isi {
  final String pm, nama, mobil, merk;
  final int stokSini;
  int qty;

  /// Laba ke cabang per unit: "1.000" (Rp) atau "10%" dari modal.
  final laba = TextEditingController();

  _Isi(this.pm, this.nama, this.mobil, this.merk, this.stokSini, this.qty);
}

class _DialogKirim extends ConsumerStatefulWidget {
  final List<({String id, String nama})> tujuan;

  const _DialogKirim({required this.tujuan});

  @override
  ConsumerState<_DialogKirim> createState() => _DialogKirimState();
}

class _DialogKirimState extends ConsumerState<_DialogKirim> {
  late String _ke = widget.tujuan.first.id;
  final _catatan = TextEditingController();
  final _koli = TextEditingController();
  final _gudang = TextEditingController();
  final _kurir = TextEditingController();
  final _labaSemua = TextEditingController();
  final List<_Isi> _isi = [];
  List<KatalogRow> _hasil = const [];
  bool _mencari = false;
  bool _kirim = false;
  String? _pesan;

  ApiService get _api => ref.read(apiServiceProvider);
  String? get _sini => ref.read(authProvider).user?.storeId;

  @override
  void dispose() {
    for (final c in [_catatan, _koli, _gudang, _kurir, _labaSemua, for (final x in _isi) x.laba]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _cari(String q) async {
    if (q.trim().isEmpty) return setState(() => _hasil = const []);
    setState(() => _mencari = true);
    try {
      final d = await _api.get('/katalog', query: {'tampilan': 'perjelas', 'q': q, 'stok': 'per-toko'})
          as Map<String, dynamic>;
      if (mounted) {
        setState(() => _hasil = [
              for (final r in (d['rows'] as List).cast<Map<String, dynamic>>()) KatalogRow.fromJson(r),
            ]);
      }
    } catch (e) {
      if (mounted) setState(() => _pesan = e.toString());
    } finally {
      if (mounted) setState(() => _mencari = false);
    }
  }

  /// Hasil pencarian per merk: baris kelompok merk dipecah jadi anggotanya.
  List<({String pm, String nama, String mobil, String merk, int sini, int? ke})> get _pilihan => [
        for (final r in _hasil)
          if (r.produkMerkId != null)
            (
              pm: r.produkMerkId!,
              nama: r.nama,
              mobil: r.mobil,
              merk: r.merk,
              sini: r.stokToko[_sini] ?? 0,
              ke: r.stokToko[_ke] ?? 0
            )
          else
            for (final a in r.anggota)
              (pm: a.produkMerkId, nama: r.nama, mobil: r.mobil, merk: a.merk, sini: a.totalStok, ke: null),
      ];

  void _tambah(({String pm, String nama, String mobil, String merk, int sini, int? ke}) p) {
    final ada = _isi.where((x) => x.pm == p.pm).firstOrNull;
    setState(() {
      if (ada != null) {
        ada.qty = (ada.qty + 1).clamp(1, ada.stokSini);
      } else {
        _isi.add(_Isi(p.pm, p.nama, p.mobil, p.merk, p.sini, 1)..laba.text = _labaSemua.text);
      }
    });
  }

  Future<void> _simpan() async {
    if (_isi.isEmpty) return setState(() => _pesan = 'Tambahkan barang yang dikirim');
    final ke = widget.tujuan.firstWhere((t) => t.id == _ke).nama;
    final barang = _isi.fold<int>(0, (s, x) => s + x.qty);
    if (!await konfirmasi(context,
        judul: 'Kirim $barang barang ke $ke?',
        pesan: 'Stok toko ini langsung berkurang. Stok $ke bertambah setelah mereka menekan Terima.',
        ya: 'Ya, Kirim')) {
      return;
    }
    setState(() {
      _kirim = true;
      _pesan = null;
    });
    try {
      await _api.post('/antar-toko', {
        'ke_store_id': _ke,
        'catatan': _catatan.text.trim(),
        if (_koli.text.trim().isNotEmpty) 'koli': int.tryParse(_koli.text.trim()) ?? 0,
        'staf_gudang': _gudang.text.trim(),
        'kurir': _kurir.text.trim(),
        'items': [
          for (final x in _isi)
            {
              'produk_merk_id': x.pm,
              'qty': x.qty,
              'laba': bacaLaba(x.laba.text).$1,
              'laba_persen': bacaLaba(x.laba.text).$2,
            },
        ],
      });
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _pesan = e.message);
    } finally {
      if (mounted) setState(() => _kirim = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final pilihan = _pilihan;
    final keNama = widget.tujuan.firstWhere((t) => t.id == _ke).nama;
    return FormDialog(
      judul: 'Kirim Barang ke Cabang',
      labelAksi: 'Kirim',
      loading: _kirim,
      onAksi: _isi.isEmpty ? null : _simpan,
      lebar: 1000,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_pesan != null)
            Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: AppColors.errorLight, borderRadius: BorderRadius.circular(8)),
              child: Text(_pesan!, style: const TextStyle(color: AppColors.error, fontSize: 13)),
            ),
          Row(
            children: [
              const Text('Kirim ke:', style: TextStyle(color: AppColors.textSecondary)),
              const SizedBox(width: 10),
              SizedBox(
                width: 260,
                child: DropdownButtonFormField<String>(
                  initialValue: _ke,
                  isDense: true,
                  items: [
                    for (final t in widget.tujuan) DropdownMenuItem(value: t.id, child: Text('Cabang ${t.nama}'))
                  ],
                  onChanged: (v) => setState(() => _ke = v!),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: TextField(
                  controller: _catatan,
                  decoration:
                      const InputDecoration(hintText: 'Catatan (opsional), mis. dibawa sopir Budi', isDense: true),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              SizedBox(
                width: 90,
                child: TextField(
                  controller: _koli,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: const InputDecoration(labelText: 'Jumlah koli', isDense: true),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: _gudang,
                  decoration: const InputDecoration(labelText: 'Staf gudang', isDense: true),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child:
                    TextField(controller: _kurir, decoration: const InputDecoration(labelText: 'Kurir', isDense: true)),
              ),
              const SizedBox(width: 12),
              SizedBox(
                width: 210,
                child: TextField(
                  controller: _labaSemua,
                  decoration: InputDecoration(
                    labelText: 'Laba semua barang',
                    hintText: 'mis. 10% atau 1.000',
                    isDense: true,
                    suffixIcon: IconButton(
                      tooltip: 'Terapkan ke semua barang di daftar',
                      icon: const Icon(Icons.done_all, size: 18),
                      onPressed: () => setState(() {
                        for (final x in _isi) {
                          x.laba.text = _labaSemua.text;
                        }
                      }),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              KotakCari(hint: 'Cari barang yang mau dikirim...', lebar: 420, onCari: _cari),
              if (_mencari) ...[
                const SizedBox(width: 12),
                const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
              ],
            ],
          ),
          if (pilihan.isNotEmpty) ...[
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 220),
              child: Panel(
                child: AppTable<({String pm, String nama, String mobil, String merk, int sini, int? ke})>(
                  shrinkWrap: true,
                  kolom: [
                    const Kolom('Barang', flex: 4),
                    const Kolom('Mobil', flex: 3),
                    const Kolom('Merk', flex: 2),
                    const Kolom('Stok di sini', flex: 2, align: TextAlign.right),
                    Kolom('Stok $keNama', flex: 2, align: TextAlign.right),
                    const Kolom('', flex: 2, align: TextAlign.center),
                  ],
                  rows: pilihan,
                  onTapRow: (p, _) => p.sini > 0 ? _tambah(p) : null,
                  sel: (p, _) => [
                    Sel(p.nama, tebal: true),
                    Sel(p.mobil.isEmpty ? '-' : p.mobil),
                    Sel(p.merk),
                    Sel(angka(p.sini), warna: p.sini == 0 ? AppColors.error : null),
                    Sel(p.ke == null ? '-' : angka(p.ke!), warna: p.ke == 0 ? AppColors.error : null),
                    TextButton(onPressed: p.sini > 0 ? () => _tambah(p) : null, child: const Text('+ Tambah')),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 14),
          const Text('Barang dikirim', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Panel(
            child: AppTable<_Isi>(
              shrinkWrap: true,
              kolom: const [
                Kolom('Barang', flex: 4),
                Kolom('Mobil', flex: 3),
                Kolom('Merk', flex: 2),
                Kolom('Stok di sini', flex: 2, align: TextAlign.right),
                Kolom('Jumlah kirim', flex: 2, align: TextAlign.center),
                Kolom('Laba / unit', flex: 2, align: TextAlign.center),
                Kolom('', flex: 1, align: TextAlign.center),
              ],
              rows: _isi,
              kosong: 'Cari barang di atas lalu klik + Tambah',
              sel: (x, _) => [
                Sel(x.nama, tebal: true),
                Sel(x.mobil.isEmpty ? '-' : x.mobil),
                Sel(x.merk),
                Sel(angka(x.stokSini)),
                _IsianJumlah(
                  key: ValueKey('k-${x.pm}'),
                  nilai: x.qty,
                  maks: x.stokSini,
                  onUbah: (v) => setState(() => x.qty = v),
                ),
                Center(
                  child: SizedBox(
                    width: 110,
                    child: TextField(
                      controller: x.laba,
                      textAlign: TextAlign.center,
                      decoration: const InputDecoration(isDense: true, hintText: '0 / 10%'),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Hapus',
                  onPressed: () async {
                    if (!await konfirmasiHapus(context, judul: 'Apakah yakin menghapus baris ini?')) return;
                    setState(() => _isi.remove(x..laba.dispose()));
                  },
                  icon: const Icon(Icons.close, size: 18, color: AppColors.error),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Jumlah jenis: ${_isi.length}   ·   Jumlah barang: ${_isi.fold<int>(0, (s, x) => s + x.qty)}   ·   '
            'Stok diambil dari barang paling lama masuk dulu (FIFO); barcode ikut ke cabang. '
            'Modal di cabang = modal + laba (laba "10%" = 10% dari modal, kosong = tanpa laba).',
            style: const TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
          ),
        ],
      ),
    );
  }
}

/// Isian angka 0..maks (jumlah kirim / jumlah diterima).
class _IsianJumlah extends StatefulWidget {
  final int nilai;
  final int maks;
  final int min;
  final ValueChanged<int> onUbah;

  const _IsianJumlah({super.key, required this.nilai, required this.maks, required this.onUbah, this.min = 1});

  @override
  State<_IsianJumlah> createState() => _IsianJumlahState();
}

class _IsianJumlahState extends State<_IsianJumlah> {
  late final _c = TextEditingController(text: '${widget.nilai}');

  @override
  void didUpdateWidget(_IsianJumlah old) {
    super.didUpdateWidget(old);
    if (widget.nilai != (int.tryParse(_c.text) ?? -1)) _c.text = '${widget.nilai}';
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Center(
        child: SizedBox(
          width: 80,
          child: TextField(
            controller: _c,
            textAlign: TextAlign.center,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: InputDecoration(
                isDense: true, helperText: 'maks ${widget.maks}', helperStyle: const TextStyle(fontSize: 10.5)),
            onChanged: (s) {
              final v = int.tryParse(s);
              if (v != null) widget.onUbah(v.clamp(widget.min, widget.maks));
            },
          ),
        ),
      );
}

// ---------------------------------------------------------------- Detail / Terima / Batal

class _DialogDetail extends ConsumerStatefulWidget {
  final String id;

  const _DialogDetail({required this.id});

  @override
  ConsumerState<_DialogDetail> createState() => _DialogDetailState();
}

class _DialogDetailState extends ConsumerState<_DialogDetail> {
  Map<String, dynamic>? _k;
  List<Map<String, dynamic>> _items = const [];
  final Map<String, int> _terima = {};
  bool _proses = false;
  bool _berubah = false;
  String? _pesan;

  /// Mode scan (PDF hal. 68-69): jumlah diterima mulai 0, tiap scan barcode menambah 1 pada baris barcodenya.
  bool _scanAktif = false;
  final _scan = TextEditingController();
  final _fokusScan = FocusNode();

  @override
  void dispose() {
    _scan.dispose();
    _fokusScan.dispose();
    super.dispose();
  }

  void _mulaiScan() => setState(() {
        _scanAktif = true;
        _pesan = null;
        for (final i in _items) {
          _terima[i['id'] as String] = 0;
        }
        WidgetsBinding.instance.addPostFrameCallback((_) => _fokusScan.requestFocus());
      });

  void _scanKode(String kode) {
    kode = kode.trim();
    _scan.clear();
    _fokusScan.requestFocus();
    if (kode.isEmpty) return;
    bool cocok(Map<String, dynamic> i) {
      final bc = '${i['barcode']}';
      return bc == kode || (kode.length >= 5 && bc.startsWith(kode));
    }

    final baris = _items.where(cocok).toList();
    if (baris.isEmpty) {
      setState(() => _pesan = 'Barcode $kode tidak ada di kiriman ini');
      return;
    }
    final belum = baris.where((i) => (_terima[i['id']] ?? 0) < (i['qty'] as num).toInt()).firstOrNull;
    setState(() {
      if (belum == null) {
        _pesan = 'Barcode $kode sudah lengkap (${baris.first['nama']})';
      } else {
        _terima[belum['id'] as String] = (_terima[belum['id']] ?? 0) + 1;
        _pesan = null;
      }
    });
  }

  ApiService get _api => ref.read(apiServiceProvider);

  @override
  void initState() {
    super.initState();
    _muat();
  }

  void _isi(Map<String, dynamic> d) {
    _k = d['kirim'] as Map<String, dynamic>;
    _items = (d['items'] as List).cast<Map<String, dynamic>>();
    _terima
      ..clear()
      ..addAll({for (final i in _items) i['id'] as String: (i['qty'] as num).toInt()});
  }

  Future<void> _muat() async {
    try {
      final d = await _api.get('/antar-toko/${widget.id}') as Map<String, dynamic>;
      if (mounted) setState(() => _isi(d));
    } catch (e) {
      if (mounted) setState(() => _pesan = e.toString());
    }
  }

  Future<void> _ubahInfo() async {
    final k = _k!;
    final koli = TextEditingController(text: k['koli'] == null ? '' : '${k['koli']}');
    final gudang = TextEditingController(text: '${k['staf_gudang'] ?? ''}');
    final kurir = TextEditingController(text: '${k['kurir'] ?? ''}');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Info pengiriman ${k['no_kirim']}'),
        content: SizedBox(
          width: 360,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
              controller: koli,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: const InputDecoration(labelText: 'Jumlah koli'),
            ),
            TextField(controller: gudang, decoration: const InputDecoration(labelText: 'Staf gudang')),
            TextField(controller: kurir, decoration: const InputDecoration(labelText: 'Kurir')),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Simpan')),
        ],
      ),
    );
    final isi = {
      'koli': koli.text.trim().isEmpty ? null : int.tryParse(koli.text.trim()),
      'staf_gudang': gudang.text.trim(),
      'kurir': kurir.text.trim(),
    };
    koli.dispose();
    gudang.dispose();
    kurir.dispose();
    if (ok != true || !mounted) return;
    try {
      final d = await _api.put('/antar-toko/${widget.id}/info', isi) as Map<String, dynamic>;
      if (!mounted) return;
      setState(() {
        _isi(d);
        _berubah = true;
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _pesan = e.message);
    }
  }

  Future<void> _aksi(String jenis) async {
    final terima = jenis == 'terima';
    final kurang = _items.fold<int>(0, (s, i) => s + (i['qty'] as num).toInt() - (_terima[i['id']] ?? 0));
    final ok = await konfirmasi(
      context,
      judul: terima ? 'Terima kiriman ${_k!['no_kirim']}?' : 'Batalkan kiriman ${_k!['no_kirim']}?',
      pesan: terima
          ? (kurang > 0
              ? 'Ada $kurang barang kurang dari yang dikirim. Selisih tercatat dan tidak masuk stok.'
              : 'Semua barang masuk ke stok toko ini.')
          : 'Stok dikembalikan ke toko pengirim.',
      ya: terima ? 'Ya, Terima' : 'Ya, Batalkan',
      bahaya: !terima,
    );
    if (!ok) return;
    setState(() {
      _proses = true;
      _pesan = null;
    });
    try {
      final d = await _api.post(
        '/antar-toko/${widget.id}/$jenis',
        terima
            ? {
                'items': [
                  for (final e in _terima.entries) {'id': e.key, 'qty_terima': e.value}
                ]
              }
            : null,
      ) as Map<String, dynamic>;
      if (!mounted) return;
      setState(() {
        _isi(d);
        _berubah = true;
      });
      tampilkanInfo(context, terima ? 'Barang diterima, stok bertambah' : 'Kiriman dibatalkan, stok dikembalikan');
    } on ApiException catch (e) {
      if (mounted) setState(() => _pesan = e.message);
    } finally {
      if (mounted) setState(() => _proses = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final k = _k;
    final bisaTerima = k != null && k['arah'] == 'masuk' && k['status'] == 'dikirim';
    final bisaBatal = k != null && k['arah'] == 'keluar' && k['status'] == 'dikirim';
    // Pengirim (pusat) melihat modal asal, laba, dan harga jual; penerima (cabang) hanya harga belinya (= modalnya).
    final keluar = k != null && k['arah'] == 'keluar';
    int n(Map<String, dynamic> i, String key) => (i[key] as num? ?? 0).toInt();
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 1050, maxHeight: MediaQuery.sizeOf(context).height * 0.9),
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: k == null
              ? Padding(
                  padding: const EdgeInsets.all(30),
                  child: Center(child: _pesan != null ? Text(_pesan!) : const CircularProgressIndicator()),
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Text('${k['no_kirim']}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                        const SizedBox(width: 12),
                        _BadgeStatus(k['status'] as String,
                            selisih: k['status'] == 'diterima' && k['jumlah_kirim'] != k['jumlah_terima']),
                        const Spacer(),
                        IconButton(
                          onPressed: _proses ? null : () => Navigator.pop(context, _berubah),
                          icon: const Icon(Icons.close),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 24,
                      runSpacing: 4,
                      children: [
                        _Info('Dari', '${k['dari']}'),
                        _Info('Ke', '${k['ke']}'),
                        _Info('Dikirim', '${k['tanggal']} oleh ${k['dibuat_oleh']}'),
                        if (k['selesai'] != null)
                          _Info(k['status'] == 'batal' ? 'Dibatalkan' : 'Diterima',
                              '${k['selesai']}${'${k['diterima_oleh']}'.isEmpty ? '' : ' oleh ${k['diterima_oleh']}'}'),
                        if (k['jenis'] != null && k['jenis'] != 'kirim')
                          _Info('Jenis', k['jenis'] == 'retur' ? 'Retur ke pusat' : 'Permintaan pusat'),
                        if ('${k['catatan']}'.isNotEmpty) _Info('Catatan', '${k['catatan']}'),
                        _Info('Koli', k['koli'] == null ? '-' : '${k['koli']}'),
                        _Info('Staf gudang', '${k['staf_gudang'] ?? ''}'.isEmpty ? '-' : '${k['staf_gudang']}'),
                        _Info('Kurir', '${k['kurir'] ?? ''}'.isEmpty ? '-' : '${k['kurir']}'),
                        if (keluar && k['status'] != 'batal')
                          TextButton.icon(
                            onPressed: _proses ? null : _ubahInfo,
                            icon: const Icon(Icons.edit_outlined, size: 16),
                            label: const Text('Ubah koli / kurir'),
                          ),
                      ],
                    ),
                    if (_pesan != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Text(_pesan!, style: const TextStyle(color: AppColors.error)),
                      ),
                    if (bisaTerima && _scanAktif) ...[
                      const SizedBox(height: 12),
                      Row(children: [
                        SizedBox(
                          width: 320,
                          child: TextField(
                            controller: _scan,
                            focusNode: _fokusScan,
                            autofocus: true,
                            decoration: const InputDecoration(
                              labelText: 'Scan barcode barang satu per satu',
                              isDense: true,
                              prefixIcon: Icon(Icons.qr_code_scanner, size: 18),
                            ),
                            onSubmitted: _scanKode,
                          ),
                        ),
                        const SizedBox(width: 14),
                        Text(
                          'Tercentang ${_items.where((i) => (_terima[i['id']] ?? 0) >= (i['qty'] as num)).length}'
                          ' / ${_items.length} baris',
                          style: const TextStyle(color: AppColors.textSecondary),
                        ),
                      ]),
                    ],
                    const SizedBox(height: 14),
                    Flexible(
                      child: Panel(
                        child: AppTable<Map<String, dynamic>>(
                          shrinkWrap: true,
                          kolom: [
                            const Kolom('Barang', flex: 4),
                            const Kolom('Mobil', flex: 3),
                            const Kolom('Merk', flex: 2),
                            const Kolom('Barcode', flex: 3),
                            if (keluar) ...[
                              const Kolom('Modal', flex: 2, align: TextAlign.right),
                              const Kolom('Laba', flex: 2, align: TextAlign.right),
                              const Kolom('Jual', flex: 2, align: TextAlign.right),
                            ] else
                              const Kolom('Harga (modal)', flex: 2, align: TextAlign.right),
                            const Kolom('Dikirim', flex: 2, align: TextAlign.center),
                            Kolom(
                                bisaTerima
                                    ? (_scanAktif ? 'Diterima (hasil scan)' : 'Diterima (ubah bila kurang)')
                                    : 'Diterima',
                                flex: 3,
                                align: TextAlign.center),
                          ],
                          rows: _items,
                          sel: (i, _) {
                            final qty = (i['qty'] as num).toInt();
                            final diterima = (i['qty_terima'] as num?)?.toInt();
                            return [
                              Sel('${i['nama']}', tebal: true),
                              Sel('${i['mobil']}'.isEmpty ? '-' : '${i['mobil']}'),
                              Sel('${i['merk']}'),
                              Sel('${i['barcode']}'),
                              if (keluar) ...[
                                Sel(rupiah(n(i, 'harga_modal'))),
                                Sel(rupiah(n(i, 'harga_jual') - n(i, 'harga_modal'))),
                                Sel(rupiah(n(i, 'harga_jual')), tebal: true),
                              ] else
                                Sel(rupiah(n(i, 'harga_jual'))),
                              Sel(angka(qty)),
                              bisaTerima && _scanAktif
                                  ? Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                                      Icon(
                                          (_terima[i['id']] ?? 0) >= qty
                                              ? Icons.check_box
                                              : Icons.check_box_outline_blank,
                                          size: 18,
                                          color: (_terima[i['id']] ?? 0) >= qty
                                              ? AppColors.success
                                              : AppColors.textSecondary),
                                      const SizedBox(width: 6),
                                      Sel('${_terima[i['id']] ?? 0} / $qty', tebal: true),
                                    ])
                                  : bisaTerima
                                      ? _IsianJumlah(
                                          key: ValueKey('t-${i['id']}'),
                                          nilai: _terima[i['id']] ?? qty,
                                          maks: qty,
                                          min: 0,
                                          onUbah: (v) => setState(() => _terima[i['id'] as String] = v),
                                        )
                                      : Sel(diterima == null ? '-' : angka(diterima),
                                          tebal: diterima != null && diterima < qty,
                                          warna: diterima != null && diterima < qty ? AppColors.error : null),
                            ];
                          },
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Text(
                          keluar
                              ? 'Total ${k['jumlah_kirim']} barang · modal ${rupiah(n(k, 'nilai_modal'))} · '
                                  'laba ${rupiah(n(k, 'nilai_jual') - n(k, 'nilai_modal'))} · '
                                  'jual ${rupiah(n(k, 'nilai_jual'))}'
                              : 'Total ${k['jumlah_kirim']} barang · ${rupiah(n(k, 'nilai_jual'))}',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        const Spacer(),
                        if (bisaBatal)
                          OutlinedButton.icon(
                            onPressed: _proses ? null : () => _aksi('batal'),
                            style: OutlinedButton.styleFrom(foregroundColor: AppColors.error),
                            icon: const Icon(Icons.undo, size: 18),
                            label: const Text('Batalkan Kiriman'),
                          ),
                        if (bisaTerima && !_scanAktif) ...[
                          OutlinedButton.icon(
                            onPressed: _proses ? null : _mulaiScan,
                            icon: const Icon(Icons.qr_code_scanner, size: 18),
                            label: const Text('Aktifkan Scan Barcode'),
                          ),
                          const SizedBox(width: 10),
                        ],
                        if (bisaTerima)
                          FilledButton.icon(
                            onPressed: _proses ? null : () => _aksi('terima'),
                            icon: _proses
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                                : const Icon(Icons.inventory_outlined, size: 18),
                            label: const Text('Terima Barang'),
                          ),
                      ],
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}

class _Info extends StatelessWidget {
  final String label, isi;

  const _Info(this.label, this.isi);

  @override
  Widget build(BuildContext context) => Text.rich(TextSpan(children: [
        TextSpan(text: '$label: ', style: const TextStyle(color: AppColors.textSecondary)),
        TextSpan(text: isi, style: const TextStyle(fontWeight: FontWeight.w600)),
      ]));
}
