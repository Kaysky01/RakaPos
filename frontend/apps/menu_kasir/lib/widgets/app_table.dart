import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

class Kolom {
  final String label;
  final int flex;
  final TextAlign align;

  /// Diisi = lebar tetap tanpa jarak tepi (mis. kolom kotak centang), flex diabaikan.
  final double? lebar;

  /// Pengganti tulisan judul (mis. kotak centang "pilih semua").
  final Widget? judul;

  const Kolom(this.label, {this.flex = 1, this.align = TextAlign.left, this.lebar, this.judul});

  Widget _bungkus(Widget isi, double tegak) => lebar != null
      ? SizedBox(width: lebar, child: Center(child: isi))
      : Expanded(
          flex: flex, child: Padding(padding: EdgeInsets.symmetric(horizontal: 10, vertical: tegak), child: isi));
}

/// Kotak centang di sel tabel. Seluruh sel bisa diklik supaya klik yang meleset tidak membuka baris.
class CentangSel extends StatelessWidget {
  /// null = sebagian terpilih (hanya untuk judul kolom).
  final bool? nilai;
  final VoidCallback? onTap;

  const CentangSel({super.key, required this.nilai, required this.onTap});

  @override
  Widget build(BuildContext context) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap ?? () {},
        child: SizedBox(
          width: double.infinity,
          height: 40,
          child: Center(
            child: Checkbox(
              value: nilai,
              tristate: true,
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              onChanged: onTap == null ? null : (_) => onTap!(),
            ),
          ),
        ),
      );
}

/// Tabel baris-per-baris dengan header gelap, baris belang, hover, dan klik
/// yang membawa posisi pointer (untuk menu Buka/Edit/Hapus).
class AppTable<T> extends StatelessWidget {
  final List<Kolom> kolom;
  final List<T> rows;
  final List<Widget> Function(T row, int index) sel;
  final void Function(T row, Offset posisi)? onTapRow;
  final String kosong;
  final bool shrinkWrap;
  final Color? Function(T row)? warnaBaris;

  const AppTable({
    super.key,
    required this.kolom,
    required this.rows,
    required this.sel,
    this.onTapRow,
    this.kosong = 'Belum ada data',
    this.shrinkWrap = false,
    this.warnaBaris,
  });

  @override
  Widget build(BuildContext context) {
    final header = Container(
      color: AppColors.accentLight,
      child: Row(
        children: [
          for (final k in kolom)
            k._bungkus(
              k.judul ??
                  Text(
                    k.label.toUpperCase(),
                    textAlign: k.align,
                    style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.6,
                        color: AppColors.textSecondary),
                  ),
              13,
            ),
        ],
      ),
    );

    Widget baris(int i) => _Baris(
          kolom: kolom,
          isi: sel(rows[i], i),
          belang: i.isOdd,
          warna: warnaBaris?.call(rows[i]),
          onTap: onTapRow == null ? null : (p) => onTapRow!(rows[i], p),
        );

    if (rows.isEmpty) {
      return Column(
        mainAxisSize: shrinkWrap ? MainAxisSize.min : MainAxisSize.max,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          Padding(
            padding: const EdgeInsets.all(32),
            child: Text(kosong, textAlign: TextAlign.center, style: const TextStyle(color: AppColors.textMuted)),
          ),
        ],
      );
    }

    if (shrinkWrap) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          // Setinggi isinya; kalau tempatnya kurang (popup), barisnya digulir dan judul kolom tetap di atas.
          Flexible(
            child: _Gulir(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [for (var i = 0; i < rows.length; i++) baris(i)],
              ),
            ),
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        header,
        Expanded(child: ListView.builder(itemCount: rows.length, itemBuilder: (_, i) => baris(i))),
      ],
    );
  }
}

/// Area gulir dengan batang gulir yang selalu terlihat selama isinya tidak muat.
class _Gulir extends StatefulWidget {
  final Widget child;

  const _Gulir({required this.child});

  @override
  State<_Gulir> createState() => _GulirState();
}

class _GulirState extends State<_Gulir> {
  final _c = ScrollController();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scrollbar(
        controller: _c,
        thumbVisibility: true,
        child: ScrollConfiguration(
          behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
          child: SingleChildScrollView(controller: _c, child: widget.child),
        ),
      );
}

class _Baris extends StatefulWidget {
  final List<Kolom> kolom;
  final List<Widget> isi;
  final bool belang;
  final Color? warna;
  final void Function(Offset posisi)? onTap;

  const _Baris({required this.kolom, required this.isi, required this.belang, this.warna, this.onTap});

  @override
  State<_Baris> createState() => _BarisState();
}

class _BarisState extends State<_Baris> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final bg = _hover && widget.onTap != null
        ? AppColors.accentSurface
        : widget.warna ?? (widget.belang ? AppColors.surfaceAlt : AppColors.surface);
    return MouseRegion(
      cursor: widget.onTap != null ? SystemMouseCursors.click : MouseCursor.defer,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: widget.onTap == null ? null : (d) => widget.onTap!(d.globalPosition),
        child: Container(
          decoration: BoxDecoration(
            color: bg,
            border: const Border(bottom: BorderSide(color: AppColors.border, width: 0.6)),
          ),
          child: Row(
            children: [
              for (var i = 0; i < widget.kolom.length; i++)
                widget.kolom[i]._bungkus(
                  Align(
                    alignment: switch (widget.kolom[i].align) {
                      TextAlign.right => Alignment.centerRight,
                      TextAlign.center => Alignment.center,
                      _ => Alignment.centerLeft,
                    },
                    child: widget.isi[i],
                  ),
                  10,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Teks sel standar.
class Sel extends StatelessWidget {
  final String teks;
  final bool tebal;
  final Color? warna;

  const Sel(this.teks, {super.key, this.tebal = false, this.warna});

  @override
  Widget build(BuildContext context) => Text(
        teks,
        overflow: TextOverflow.ellipsis,
        maxLines: 2,
        style: TextStyle(
          fontSize: 13,
          color: warna ?? AppColors.textPrimary,
          fontWeight: tebal ? FontWeight.w600 : FontWeight.w400,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      );
}

/// "Tampilkan N baris" + pindah halaman (PDF hal. 16). perHalaman 0 = semua baris.
class Paginasi extends StatelessWidget {
  final int total;
  final int perHalaman;
  final int halaman;
  final ValueChanged<int> onPerHalaman;
  final ValueChanged<int> onHalaman;

  const Paginasi({
    super.key,
    required this.total,
    required this.perHalaman,
    required this.halaman,
    required this.onPerHalaman,
    required this.onHalaman,
  });

  static int jumlahHalaman(int total, int per) => per == 0 || total == 0 ? 1 : ((total - 1) ~/ per) + 1;

  /// Potong daftar sesuai halaman aktif.
  static List<T> potong<T>(List<T> rows, int per, int halaman) {
    if (per == 0) return rows;
    final h = halaman.clamp(0, jumlahHalaman(rows.length, per) - 1);
    return rows.skip(h * per).take(per).toList();
  }

  @override
  Widget build(BuildContext context) {
    final jumlah = jumlahHalaman(total, perHalaman);
    final h = halaman.clamp(0, jumlah - 1);
    final awal = total == 0 ? 0 : (perHalaman == 0 ? 1 : h * perHalaman + 1);
    final akhir = perHalaman == 0 ? total : (awal + perHalaman - 1).clamp(0, total);
    const label = TextStyle(fontSize: 13, color: AppColors.textSecondary);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text('Tampilkan', style: label),
        const SizedBox(width: 6),
        DropdownButton<int>(
          value: perHalaman,
          isDense: true,
          underline: const SizedBox(),
          focusColor: Colors.transparent,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
          items: const [
            DropdownMenuItem(value: 10, child: Text('10 baris')),
            DropdownMenuItem(value: 25, child: Text('25 baris')),
            DropdownMenuItem(value: 50, child: Text('50 baris')),
            DropdownMenuItem(value: 0, child: Text('Semua')),
          ],
          onChanged: (v) {
            if (v != null) onPerHalaman(v);
          },
        ),
        const SizedBox(width: 14),
        Text('$awal – $akhir dari $total', style: label),
        IconButton(
          tooltip: 'Sebelumnya',
          visualDensity: VisualDensity.compact,
          onPressed: h > 0 ? () => onHalaman(h - 1) : null,
          icon: const Icon(Icons.chevron_left),
        ),
        Text('${h + 1} / $jumlah', style: label),
        IconButton(
          tooltip: 'Berikutnya',
          visualDensity: VisualDensity.compact,
          onPressed: h < jumlah - 1 ? () => onHalaman(h + 1) : null,
          icon: const Icon(Icons.chevron_right),
        ),
      ],
    );
  }
}

/// Tombol ikon Buka / Edit / Hapus di kolom Aksi. Tombol yang callback-nya null tidak ditampilkan.
class TombolAksi extends StatelessWidget {
  final VoidCallback? onBuka;
  final VoidCallback? onEdit;
  final VoidCallback? onHapus;
  final bool kecil;

  const TombolAksi({super.key, this.onBuka, this.onEdit, this.onHapus, this.kecil = false});

  @override
  Widget build(BuildContext context) {
    Widget tombol(IconData ikon, String tip, Color warna, Color bg, VoidCallback onTap) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: Tooltip(
            message: tip,
            child: Material(
              color: bg,
              borderRadius: BorderRadius.circular(6),
              child: InkWell(
                borderRadius: BorderRadius.circular(6),
                onTap: onTap,
                child: Padding(
                  padding: EdgeInsets.all(kecil ? 4 : 6),
                  child: Icon(ikon, size: kecil ? 15 : 17, color: warna),
                ),
              ),
            ),
          ),
        );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (onBuka != null) tombol(Icons.open_in_new, 'Buka', AppColors.accent, AppColors.accentLight, onBuka!),
        if (onEdit != null)
          tombol(Icons.edit_outlined, 'Edit', const Color(0xFFB45309), const Color(0xFFFEF3C7), onEdit!),
        if (onHapus != null)
          tombol(Icons.delete_outline, 'Hapus', const Color(0xFFDC2626), const Color(0xFFFEE2E2), onHapus!),
      ],
    );
  }
}

/// Badge persentase kosong: hijau 0%, kuning <40, oranye <70, merah >=70.
class BadgePersen extends StatelessWidget {
  final int persen;

  const BadgePersen(this.persen, {super.key});

  @override
  Widget build(BuildContext context) {
    final (fg, bg) = switch (persen) {
      <= 0 => (const Color(0xFF16A34A), const Color(0xFFF0FDF4)),
      < 40 => (const Color(0xFFB45309), const Color(0xFFFEF9C3)),
      < 70 => (const Color(0xFFEA580C), const Color(0xFFFFF7ED)),
      _ => (const Color(0xFFDC2626), const Color(0xFFFEF2F2)),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(4)),
      child: Text('$persen%', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: fg)),
    );
  }
}

/// Panel putih berbingkai untuk membungkus tabel/konten halaman.
class Panel extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;

  const Panel({super.key, required this.child, this.padding = EdgeInsets.zero});

  @override
  Widget build(BuildContext context) => Container(
        clipBehavior: Clip.antiAlias,
        padding: padding,
        decoration: BoxDecoration(
          color: AppColors.surface,
          border: Border.all(color: AppColors.border),
          borderRadius: BorderRadius.circular(10),
        ),
        child: child,
      );
}
