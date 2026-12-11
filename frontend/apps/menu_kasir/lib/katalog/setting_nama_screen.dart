import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/auth_provider.dart';
import '../theme/app_theme.dart';
import '../util/export_excel.dart';
import '../widgets/app_table.dart';
import '../widgets/dialogs.dart';
import '../widgets/widgets.dart';
import 'dialog_katalog.dart';
import 'models.dart';
import 'ui.dart';

const _hijau = Color(0xFF15803D);

/// Judul kolom kanan dan isinya per jenis master.
const _kolomKanan = {
  JenisMaster.produk: 'BARCODE',
  JenisMaster.mobil: 'DI LAYAR',
  JenisMaster.merk: 'BARCODE',
  JenisMaster.sales: 'BARCODE',
};

class SettingNamaScreen extends ConsumerStatefulWidget {
  const SettingNamaScreen({super.key});

  @override
  ConsumerState<SettingNamaScreen> createState() => _SettingNamaScreenState();
}

class _SettingNamaScreenState extends ConsumerState<SettingNamaScreen> {
  final Map<JenisMaster, List<MasterItem>> _data = {};
  Object? _error;
  bool _loading = true;
  String _q = '';

  @override
  void initState() {
    super.initState();
    _muatSemua();
  }

  Future<void> _muatSemua() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final api = ref.read(apiServiceProvider);
      final hasil = await Future.wait(JenisMaster.values.map((j) => ambilMaster(api, j)));
      if (!mounted) return;
      setState(() {
        for (var i = 0; i < JenisMaster.values.length; i++) {
          _data[JenisMaster.values[i]] = hasil[i];
        }
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
          _loading = false;
        });
      }
    }
  }

  Future<void> _muat(JenisMaster j) async {
    try {
      final list = await ambilMaster(ref.read(apiServiceProvider), j);
      if (mounted) setState(() => _data[j] = list);
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    }
  }

  Future<void> _tambah(JenisMaster j) async {
    if (await dialogMaster(context, ref.read(apiServiceProvider), j)) _muat(j);
  }

  Future<void> _edit(JenisMaster j, MasterItem item) async {
    if (await dialogMaster(context, ref.read(apiServiceProvider), j, item: item)) _muat(j);
  }

  Future<void> _hapus(JenisMaster j, MasterItem item) async {
    final api = ref.read(apiServiceProvider);
    if (!await konfirmasiHapus(context, pesan: '${j.label} "${item.nama}" akan dihapus.')) return;
    try {
      await api.delete('/master/${j.path}/${item.id}');
      _muat(j);
    } catch (e) {
      if (mounted) tampilkanError(context, e);
    }
  }

  Future<void> _export() async {
    try {
      final path = await exportExcel(
        nama: 'Daftar Nama',
        header: ['Jenis', 'Nama', 'Kode Barcode', 'Nama di Layar', 'Kata Kunci'],
        rows: [
          for (final j in JenisMaster.values)
            for (final i in _data[j] ?? const <MasterItem>[]) [j.label, i.nama, i.kode, i.namaLayar, i.kataKunci],
        ],
      );
      if (mounted) tampilkanInfo(context, 'Tersimpan: $path');
    } catch (e) {
      if (mounted) tampilkanError(context, 'Gagal export: $e');
    }
  }

  List<MasterItem> _saring(JenisMaster j) {
    final list = _data[j] ?? const [];
    if (_q.isEmpty) return list;
    final q = _q.toLowerCase();
    return list
        .where((i) =>
            i.nama.toLowerCase().contains(q) ||
            i.kode.toLowerCase().contains(q) ||
            i.namaLayar.toLowerCase().contains(q))
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    return AppScaffold(
      breadcrumb: const AppBreadcrumb(items: [
        BreadcrumbItem(label: 'Inventaris'),
        BreadcrumbItem(label: 'Master Katalog'),
        BreadcrumbItem(label: 'Daftar Nama'),
      ]),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PageHeader(
            title: 'Daftar Nama',
            badge: 'Master Data & Barcode',
            action: FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: _hijau),
              onPressed: _loading ? null : _export,
              icon: const Icon(Icons.file_download_outlined, size: 18),
              label: const Text('Export Excel'),
            ),
          ),
          const SizedBox(height: 16),
          const KatalogTabs(aktif: 3),
          const SizedBox(height: 16),
          _Kartu(
            ikon: Icons.add_circle_outline,
            judul: 'TAMBAH NAMA',
            sub: 'Pilih kategori master data untuk menambahkan entri baru beserta kode barcode',
            child: Row(
              children: [
                for (final j in JenisMaster.values) ...[
                  if (j != JenisMaster.produk) const SizedBox(width: 16),
                  Expanded(child: _TombolTambah(jenis: j, utama: j == JenisMaster.produk, onTap: () => _tambah(j))),
                ],
              ],
            ),
          ),
          const SizedBox(height: 16),
          Expanded(
            child: _Kartu(
              ikon: Icons.view_column_outlined,
              judul: 'List Nama',
              sub: 'Daftar referensi produk, kendaraan, merk, sales, lokasi rak, dan nama harga pasaran lainnya',
              aksi: SizedBox(
                width: 340,
                child: TextField(
                  onChanged: (q) => setState(() => _q = q.trim()),
                  decoration: const InputDecoration(
                    hintText: 'Cari nama atau barcode...',
                    prefixIcon: Icon(Icons.search, size: 20),
                  ),
                ),
              ),
              isiMemanjang: true,
              child: _error != null
                  ? MuatGagal(error: _error!, onUlang: _muatSemua)
                  : _loading
                      ? const Memuat()
                      : Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final j in JenisMaster.values) ...[
                              if (j != JenisMaster.produk) const SizedBox(width: 16),
                              Expanded(
                                flex: switch (j) {
                                  JenisMaster.rak => 2,
                                  JenisMaster.pasaran => 3,
                                  _ => 4,
                                },
                                child: _KolomNama(
                                  jenis: j,
                                  items: _saring(j),
                                  judulKanan: _kolomKanan[j],
                                  onEdit: (item) => _edit(j, item),
                                  onHapus: (item) => _hapus(j, item),
                                ),
                              ),
                            ],
                          ],
                        ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Kartu extends StatelessWidget {
  final IconData ikon;
  final String judul;
  final String sub;
  final Widget? aksi;
  final Widget child;
  final bool isiMemanjang;

  const _Kartu({
    required this.ikon,
    required this.judul,
    required this.sub,
    required this.child,
    this.aksi,
    this.isiMemanjang = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(color: AppColors.accentLight, borderRadius: BorderRadius.circular(10)),
                child: Icon(ikon, color: AppColors.textPrimary, size: 22),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(judul,
                        style:
                            const TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: AppColors.textPrimary)),
                    const SizedBox(height: 2),
                    Text(sub, style: const TextStyle(fontSize: 13.5, color: AppColors.textSecondary)),
                  ],
                ),
              ),
              if (aksi != null) aksi!,
            ],
          ),
          const SizedBox(height: 20),
          if (isiMemanjang) Expanded(child: child) else child,
        ],
      ),
    );
  }
}

class _TombolTambah extends StatelessWidget {
  final JenisMaster jenis;
  final bool utama;
  final VoidCallback onTap;

  const _TombolTambah({required this.jenis, required this.utama, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final fg = utama ? Colors.white : AppColors.textPrimary;
    return SizedBox(
      height: 52,
      child: FilledButton.icon(
        onPressed: onTap,
        style: FilledButton.styleFrom(
          backgroundColor: utama ? AppColors.accent : AppColors.accentLight,
          foregroundColor: fg,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ),
        icon: Icon(utama ? Icons.add : jenis.icon, size: 20, color: utama ? fg : AppColors.accent),
        label: Text('+ ${jenis.label}', style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600)),
      ),
    );
  }
}

class _KolomNama extends StatelessWidget {
  final JenisMaster jenis;
  final List<MasterItem> items;
  final String? judulKanan;
  final ValueChanged<MasterItem> onEdit;
  final ValueChanged<MasterItem> onHapus;

  const _KolomNama({
    required this.jenis,
    required this.items,
    required this.judulKanan,
    required this.onEdit,
    required this.onHapus,
  });

  @override
  Widget build(BuildContext context) {
    const sub =
        TextStyle(fontSize: 12, fontWeight: FontWeight.w600, letterSpacing: 0.5, color: AppColors.textSecondary);
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(color: AppColors.accentLight, borderRadius: BorderRadius.circular(12)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 12, 6),
            child: Row(
              children: [
                Icon(jenis.icon, size: 20, color: AppColors.accent),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(jenis.label.toUpperCase(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, letterSpacing: 0.8)),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                  decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(20)),
                  child: Text('${items.length}',
                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.accent)),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Row(
              children: [
                Expanded(child: Text(jenis.label.toUpperCase(), style: sub)),
                if (judulKanan != null) Text(judulKanan!, style: sub),
              ],
            ),
          ),
          Expanded(
            child: items.isEmpty
                ? Container(
                    color: AppColors.surface,
                    alignment: Alignment.center,
                    child: Text('Belum ada ${jenis.label.toLowerCase()}',
                        style: const TextStyle(fontSize: 13, color: AppColors.textMuted)),
                  )
                : ColoredBox(
                    color: AppColors.surface,
                    child: ListView.builder(
                      itemCount: items.length,
                      itemBuilder: (_, i) => _BarisNama(
                        item: items[i],
                        kanan: judulKanan == null
                            ? null
                            : (jenis == JenisMaster.mobil ? items[i].namaLayar : items[i].kode),
                        rak: jenis == JenisMaster.rak,
                        belang: i.isOdd,
                        onEdit: () => onEdit(items[i]),
                        onHapus: () => onHapus(items[i]),
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _BarisNama extends StatefulWidget {
  final MasterItem item;
  final String? kanan;
  final bool rak;
  final bool belang;
  final VoidCallback onEdit;
  final VoidCallback onHapus;

  const _BarisNama({
    required this.item,
    required this.kanan,
    required this.rak,
    required this.belang,
    required this.onEdit,
    required this.onHapus,
  });

  @override
  State<_BarisNama> createState() => _BarisNamaState();
}

class _BarisNamaState extends State<_BarisNama> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onDoubleTap: widget.onEdit,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
          color: _hover ? AppColors.accentSurface : (widget.belang ? AppColors.surface : const Color(0xFFF8FAFF)),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  widget.item.nama,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14.5,
                    color: widget.rak ? AppColors.accent : AppColors.textPrimary,
                    fontWeight: widget.rak ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
              ),
              if (widget.kanan != null && widget.kanan!.isNotEmpty) ...[
                const SizedBox(width: 8),
                Text(widget.kanan!,
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.accent)),
              ],
              const SizedBox(width: 6),
              TombolAksi(kecil: true, onEdit: widget.onEdit, onHapus: widget.onHapus),
            ],
          ),
        ),
      ),
    );
  }
}
