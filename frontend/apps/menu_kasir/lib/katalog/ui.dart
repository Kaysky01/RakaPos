import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../util/format.dart';
import '../widgets/horizontal_tabs.dart';
import 'models.dart';

Future<List<MasterItem>> ambilMaster(ApiService api, JenisMaster jenis, {String? q}) async {
  final data = await api.get('/master/${jenis.path}', query: {'q': q});
  return (data as List? ?? const []).map((e) => MasterItem.fromJson(e as Map<String, dynamic>)).toList();
}

void kembaliKeKatalog(BuildContext context) {
  if (context.canPop()) {
    context.pop(true);
  } else {
    context.go('/katalog');
  }
}

ButtonStyle get _gayaKecil => ButtonStyle(
      visualDensity: VisualDensity.compact,
      padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 14, vertical: 12)),
      textStyle: const WidgetStatePropertyAll(TextStyle(fontSize: 13, fontWeight: FontWeight.w500)),
      shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: BorderRadius.circular(8))),
    );

Widget tombolUtama(String label, VoidCallback? onTap, {IconData? icon}) => icon == null
    ? FilledButton(style: _gayaKecil, onPressed: onTap, child: Text(label))
    : FilledButton.icon(style: _gayaKecil, onPressed: onTap, icon: Icon(icon, size: 17), label: Text(label));

Widget tombolSekunder(String label, VoidCallback? onTap, {IconData? icon, Color? warna}) {
  final style = _gayaKecil.copyWith(
    foregroundColor: WidgetStatePropertyAll(warna ?? AppColors.textPrimary),
    backgroundColor: const WidgetStatePropertyAll(AppColors.surface),
    side: WidgetStatePropertyAll(BorderSide(color: warna?.withValues(alpha: 0.4) ?? AppColors.border)),
  );
  return icon == null
      ? OutlinedButton(style: style, onPressed: onTap, child: Text(label))
      : OutlinedButton.icon(style: style, onPressed: onTap, icon: Icon(icon, size: 17), label: Text(label));
}

/// Baris atas halaman turunan katalog: Kembali + judul + aksi di kanan.
class JudulHalaman extends StatelessWidget {
  final String judul;
  final List<Widget> aksi;

  const JudulHalaman({super.key, required this.judul, this.aksi = const []});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        tombolSekunder('Kembali', () => kembaliKeKatalog(context), icon: Icons.arrow_back),
        const SizedBox(width: 16),
        Text(judul, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: AppColors.textPrimary)),
        const Spacer(),
        for (var i = 0; i < aksi.length; i++) ...[if (i > 0) const SizedBox(width: 8), aksi[i]],
      ],
    );
  }
}

/// Popup Retur Barang & Bayar Bon di penjualan: daftar baru muncul setelah dicari minimal sekian huruf, supaya karyawan
/// tidak bisa langsung melihat dan memilih semua transaksi.
const minHurufCari = 2;

class KotakCari extends StatefulWidget {
  final ValueChanged<String> onCari;
  final String hint;
  final double lebar;

  /// Isi awal kotak cari (mis. dibuka dari tombol Perlu Order).
  final String awal;
  final bool autofocus;

  const KotakCari(
      {super.key,
      required this.onCari,
      this.hint = 'Cari...',
      this.lebar = 300,
      this.awal = '',
      this.autofocus = false});

  @override
  State<KotakCari> createState() => _KotakCariState();
}

class _KotakCariState extends State<KotakCari> {
  late final _ctrl = TextEditingController(text: widget.awal);
  Timer? _jeda;

  void _ubah(String v) {
    _jeda?.cancel();
    _jeda = Timer(const Duration(milliseconds: 300), () => widget.onCari(v.trim()));
    setState(() {});
  }

  @override
  void dispose() {
    _jeda?.cancel();
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: widget.lebar,
      child: TextField(
        controller: _ctrl,
        autofocus: widget.autofocus,
        onChanged: _ubah,
        style: const TextStyle(fontSize: 13.5),
        decoration: InputDecoration(
          hintText: widget.hint,
          prefixIcon: const Icon(Icons.search, size: 18),
          suffixIcon: _ctrl.text.isEmpty
              ? null
              : IconButton(
                  icon: const Icon(Icons.close, size: 16),
                  onPressed: () {
                    _ctrl.clear();
                    _ubah('');
                  },
                ),
        ),
      ),
    );
  }
}

class Memuat extends StatelessWidget {
  const Memuat({super.key});

  @override
  Widget build(BuildContext context) =>
      const Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5)));
}

class MuatGagal extends StatelessWidget {
  final Object error;
  final VoidCallback onUlang;

  const MuatGagal({super.key, required this.error, required this.onUlang});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.cloud_off_outlined, size: 32, color: AppColors.textMuted),
          const SizedBox(height: 8),
          Text(
            error is ApiException ? (error as ApiException).message : error.toString(),
            textAlign: TextAlign.center,
            style: const TextStyle(color: AppColors.textSecondary),
          ),
          const SizedBox(height: 12),
          tombolSekunder('Coba lagi', onUlang, icon: Icons.refresh),
        ],
      ),
    );
  }
}

Widget _daftarOpsi<T extends Object>(
  AutocompleteOnSelected<T> onSelected,
  Iterable<T> opsi,
  String Function(T) label, [
  String Function(T)? sub,
]) {
  return Align(
    alignment: Alignment.topLeft,
    child: Material(
      elevation: 6,
      borderRadius: BorderRadius.circular(8),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 260, maxWidth: 380, minWidth: 220),
        child: ListView.builder(
          padding: const EdgeInsets.symmetric(vertical: 4),
          shrinkWrap: true,
          itemCount: opsi.length,
          itemBuilder: (_, i) {
            final o = opsi.elementAt(i);
            final s = sub?.call(o) ?? '';
            return InkWell(
              onTap: () => onSelected(o),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                child: Row(
                  children: [
                    Expanded(child: Text(label(o), style: const TextStyle(fontSize: 13.5))),
                    if (s.isNotEmpty) Text(s, style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    ),
  );
}

/// Kolom pilih dari data master (ketik untuk menyaring).
class PilihMaster extends StatefulWidget {
  final List<MasterItem> items;
  final MasterItem? awal;
  final ValueChanged<MasterItem?> onChanged;
  final String hint;

  const PilihMaster({super.key, required this.items, required this.onChanged, this.awal, this.hint = 'Pilih...'});

  @override
  State<PilihMaster> createState() => _PilihMasterState();
}

class _PilihMasterState extends State<PilihMaster> {
  late final _ctrl = TextEditingController(text: widget.awal?.nama ?? '');
  final _fokus = FocusNode();
  late MasterItem? _pilih = widget.awal;

  @override
  void dispose() {
    _ctrl.dispose();
    _fokus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RawAutocomplete<MasterItem>(
      textEditingController: _ctrl,
      focusNode: _fokus,
      displayStringForOption: (o) => o.nama,
      optionsBuilder: (v) {
        final q = v.text.trim().toLowerCase();
        if (q.isEmpty || (_pilih != null && v.text == _pilih!.nama)) return widget.items;
        return widget.items.where((i) => i.nama.toLowerCase().contains(q) || i.kode.toLowerCase().contains(q));
      },
      onSelected: (o) {
        _pilih = o;
        widget.onChanged(o);
      },
      fieldViewBuilder: (context, ctrl, fokus, kirim) => TextField(
        controller: ctrl,
        focusNode: fokus,
        style: const TextStyle(fontSize: 13.5),
        decoration: InputDecoration(
          hintText: widget.items.isEmpty ? 'Belum ada data — tambah di Daftar Nama' : widget.hint,
          suffixIcon: const Icon(Icons.expand_more, size: 18),
        ),
        onChanged: (t) {
          if (_pilih != null && t != _pilih!.nama) {
            _pilih = null;
            widget.onChanged(null);
          }
        },
        onSubmitted: (_) => kirim(),
      ),
      optionsViewBuilder: (_, onSelected, opsi) => _daftarOpsi(onSelected, opsi, (o) => o.nama, (o) => o.kode),
    );
  }
}

/// Isian teks bebas dengan saran (mis. kode rak).
class IsianSaran extends StatefulWidget {
  final TextEditingController controller;
  final List<String> saran;
  final String hint;

  const IsianSaran({super.key, required this.controller, required this.saran, this.hint = ''});

  @override
  State<IsianSaran> createState() => _IsianSaranState();
}

class _IsianSaranState extends State<IsianSaran> {
  final _fokus = FocusNode();

  @override
  void dispose() {
    _fokus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RawAutocomplete<String>(
      textEditingController: widget.controller,
      focusNode: _fokus,
      optionsBuilder: (v) {
        final q = v.text.trim().toLowerCase();
        return widget.saran.where((s) => s.toLowerCase().contains(q) && s.toLowerCase() != q);
      },
      fieldViewBuilder: (context, ctrl, fokus, kirim) => TextField(
        controller: ctrl,
        focusNode: fokus,
        style: const TextStyle(fontSize: 13.5),
        decoration: InputDecoration(hintText: widget.hint),
      ),
      optionsViewBuilder: (_, onSelected, opsi) => _daftarOpsi(onSelected, opsi, (o) => o),
    );
  }
}

class IsianAngka extends StatelessWidget {
  final TextEditingController controller;
  final bool rupiah;
  final String? hint;
  final String? suffix;
  final bool enabled;
  final bool autofocus;
  final ValueChanged<String>? onSubmitted;
  final ValueChanged<String>? onChanged;

  const IsianAngka({
    super.key,
    required this.controller,
    this.rupiah = false,
    this.hint,
    this.suffix,
    this.enabled = true,
    this.autofocus = false,
    this.onSubmitted,
    this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      enabled: enabled,
      autofocus: autofocus,
      onSubmitted: onSubmitted,
      onChanged: onChanged,
      textAlign: TextAlign.right,
      style: const TextStyle(fontSize: 13.5, fontFeatures: [FontFeature.tabularFigures()]),
      inputFormatters: [rupiah ? RibuanFormatter() : FilteringTextInputFormatter.digitsOnly],
      decoration: InputDecoration(
        hintText: hint,
        prefixText: rupiah ? 'Rp ' : null,
        suffixText: suffix,
      ),
    );
  }
}

TextEditingController ctrlAngka(int nilai, {bool rupiah = false}) =>
    TextEditingController(text: nilai == 0 ? '' : (rupiah ? angka(nilai) : '$nilai'));

/// Sel tabel yang bisa diklik untuk diedit langsung; Enter simpan, Esc batal.
class SelEdit extends StatefulWidget {
  final int nilai;
  final bool rupiah;
  final Future<bool> Function(int nilaiBaru) onSimpan;
  final Widget? keterangan;

  const SelEdit({super.key, required this.nilai, required this.onSimpan, this.rupiah = false, this.keterangan});

  @override
  State<SelEdit> createState() => _SelEditState();
}

class _SelEditState extends State<SelEdit> {
  bool _edit = false;
  bool _simpan = false;
  final _ctrl = TextEditingController();
  final _fokus = FocusNode();

  @override
  void initState() {
    super.initState();
    _fokus.addListener(() {
      if (!_fokus.hasFocus && _edit && !_simpan) setState(() => _edit = false);
    });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _fokus.dispose();
    super.dispose();
  }

  void _mulai() {
    _ctrl.text = widget.rupiah ? angka(widget.nilai) : '${widget.nilai}';
    setState(() => _edit = true);
  }

  Future<void> _kirim() async {
    final baru = parseRupiah(_ctrl.text);
    if (baru == widget.nilai) {
      setState(() => _edit = false);
      return;
    }
    setState(() => _simpan = true);
    final ok = await widget.onSimpan(baru);
    if (!mounted) return;
    setState(() {
      _simpan = false;
      if (ok) _edit = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_edit) {
      return SizedBox(
        width: 150,
        child: CallbackShortcuts(
          bindings: {const SingleActivator(LogicalKeyboardKey.escape): () => setState(() => _edit = false)},
          child: Focus(
            focusNode: _fokus,
            child: TextField(
              controller: _ctrl,
              autofocus: true,
              enabled: !_simpan,
              textAlign: TextAlign.right,
              onSubmitted: (_) => _kirim(),
              style: const TextStyle(fontSize: 13),
              inputFormatters: [widget.rupiah ? RibuanFormatter() : FilteringTextInputFormatter.digitsOnly],
              decoration: InputDecoration(
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                prefixText: widget.rupiah ? 'Rp ' : null,
                suffixIcon: _simpan
                    ? const Padding(
                        padding: EdgeInsets.all(10),
                        child: SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 2)),
                      )
                    : null,
                suffixIconConstraints: const BoxConstraints(maxWidth: 32, maxHeight: 32),
              ),
            ),
          ),
        ),
      );
    }
    return InkWell(
      onTap: _mulai,
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  widget.rupiah ? rupiah(widget.nilai) : angka(widget.nilai),
                  style: const TextStyle(fontSize: 13, fontFeatures: [FontFeature.tabularFigures()]),
                ),
                if (widget.keterangan != null) widget.keterangan!,
              ],
            ),
            const SizedBox(width: 6),
            const Icon(Icons.edit_outlined, size: 14, color: AppColors.textMuted),
          ],
        ),
      ),
    );
  }
}

class TeksKecil extends StatelessWidget {
  final String teks;
  final Color? warna;

  const TeksKecil(this.teks, {super.key, this.warna});

  @override
  Widget build(BuildContext context) => Text(teks, style: TextStyle(fontSize: 11, color: warna ?? AppColors.textMuted));
}

/// Tab navigasi yang sama di keempat halaman Katalog.
class KatalogTabs extends StatelessWidget {
  final int aktif;

  const KatalogTabs({super.key, required this.aktif});

  static const _path = [
    '/katalog',
    '/katalog/harga-pasaran',
    '/katalog/stok-ideal',
    '/katalog/setting-nama',
    '/katalog/stok-opname'
  ];

  @override
  Widget build(BuildContext context) {
    return HorizontalTabs(
      tabs: const [
        TabItem(icon: Icons.grid_view, label: 'Daftar Produk'),
        TabItem(icon: Icons.sell_outlined, label: 'Setting Harga'),
        TabItem(icon: Icons.warehouse_outlined, label: 'Setting Stok Ideal'),
        TabItem(icon: Icons.label_outline, label: 'Daftar Nama'),
        TabItem(icon: Icons.fact_check_outlined, label: 'Stok Opname'),
      ],
      selectedIndex: aktif,
      onTabSelected: (i) {
        if (i != aktif) context.go(_path[i]);
      },
    );
  }
}

/// Huruf pertama tiap kata jadi kapital ("gas mobil" → "Gas Mobil"); huruf lain dibiarkan apa adanya.
String kapitalAwal(String s) {
  final b = StringBuffer();
  var awal = true;
  for (final ch in s.split('')) {
    b.write(awal ? ch.toUpperCase() : ch);
    awal = ch.trim().isEmpty;
  }
  return b.toString();
}

/// Formatter isian nama: huruf pertama tiap kata otomatis kapital saat diketik.
class KapitalAwalFormatter extends TextInputFormatter {
  const KapitalAwalFormatter();

  @override
  TextEditingValue formatEditUpdate(TextEditingValue lama, TextEditingValue baru) =>
      baru.copyWith(text: kapitalAwal(baru.text));
}

/// Pilih nomor rak dari Daftar Nama > Rak (dropdown + cari, tidak bisa diketik bebas). Hasil ditulis ke
/// [controller] (kosong = tanpa rak). Rak lama yang tidak ada di daftar tetap tampil sebagai pilihan.
class PilihRak extends StatelessWidget {
  final TextEditingController controller;
  final List<String> daftar;
  final String hint;

  const PilihRak({super.key, required this.controller, required this.daftar, this.hint = 'Pilih rak'});

  @override
  Widget build(BuildContext context) {
    final sekarang = controller.text.trim();
    final items = [
      if (sekarang.isNotEmpty && !daftar.any((r) => r.toUpperCase() == sekarang.toUpperCase()))
        MasterItem(id: sekarang, nama: sekarang),
      for (final r in daftar) MasterItem(id: r, nama: r),
    ];
    MasterItem? awal;
    for (final m in items) {
      if (m.nama.toUpperCase() == sekarang.toUpperCase()) awal = m;
    }
    return PilihMaster(
      // Kunci ikut isi daftar supaya pilihan awal ikut muncul setelah daftar rak selesai dimuat.
      key: ValueKey(daftar.length),
      items: items,
      awal: sekarang.isEmpty ? null : awal,
      hint: hint,
      onChanged: (m) => controller.text = m?.nama ?? '',
    );
  }
}
