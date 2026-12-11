import 'package:flutter/material.dart';

import '../services/api_service.dart';
import '../theme/app_theme.dart';

/// Popup "Apakah Sudah Benar ?" / "Apakah Yakin ingin dihapus ?" dari PDF.
Future<bool> konfirmasi(
  BuildContext context, {
  required String judul,
  String? pesan,
  String ya = 'Ya, Benar',
  bool bahaya = false,
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(judul, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
      content: pesan == null ? null : Text(pesan),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
        FilledButton(
          // Enter langsung mengonfirmasi; untuk hapus sengaja tidak, supaya Enter tak sengaja tidak menghapus data.
          autofocus: !bahaya,
          style: FilledButton.styleFrom(backgroundColor: bahaya ? const Color(0xFFDC2626) : AppColors.accent),
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(ya),
        ),
      ],
    ),
  );
  return ok ?? false;
}

Future<bool> konfirmasiHapus(BuildContext context, {String judul = 'Apakah yakin ingin dihapus?', String? pesan}) =>
    konfirmasi(context, judul: judul, pesan: pesan, ya: 'Ya, Hapus', bahaya: true);

/// Menu kecil di posisi klik (Buka / Edit / Hapus) — PDF memakai pola ini di setiap tabel.
Future<T?> menuAksi<T>(BuildContext context, Offset posisi, List<(T, String)> pilihan) {
  // showMenu memakai overlay Navigator terdekat (Navigator dalam shell, bukan seluruh jendela),
  // jadi posisi global harus dikonversi ke koordinat overlay itu.
  final overlay = Navigator.of(context).overlay!.context.findRenderObject() as RenderBox;
  final lokal = overlay.globalToLocal(posisi);
  return showMenu<T>(
    context: context,
    position: RelativeRect.fromRect(lokal & const Size(1, 1), Offset.zero & overlay.size),
    items: [
      for (final (nilai, label) in pilihan)
        PopupMenuItem<T>(
          value: nilai,
          height: 38,
          child: Text(
            label,
            style: TextStyle(fontSize: 13.5, color: label.startsWith('Hapus') ? const Color(0xFFDC2626) : null),
          ),
        ),
    ],
  );
}

void tampilkanError(BuildContext context, Object e) {
  final pesan = e is ApiException ? e.message : e.toString();
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(pesan), backgroundColor: const Color(0xFFDC2626), behavior: SnackBarBehavior.floating),
  );
}

void tampilkanInfo(BuildContext context, String pesan) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(pesan), behavior: SnackBarBehavior.floating, duration: const Duration(seconds: 2)),
  );
}

/// Kerangka dialog form standar: judul, isi, tombol Batal + aksi utama.
class FormDialog extends StatelessWidget {
  final String judul;
  final Widget child;
  final String labelAksi;
  final VoidCallback? onAksi;
  final bool loading;
  final double lebar;

  const FormDialog({
    super.key,
    required this.judul,
    required this.child,
    this.labelAksi = 'Simpan',
    this.onAksi,
    this.loading = false,
    this.lebar = 460,
  });

  @override
  Widget build(BuildContext context) {
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: lebar, maxHeight: MediaQuery.of(context).size.height * 0.9),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 20, 24, 12),
              child: Text(judul, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: child,
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 16, 24, 20),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(onPressed: loading ? null : () => Navigator.pop(context), child: const Text('Batal')),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: loading ? null : onAksi,
                    child: loading
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : Text(labelAksi),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Baris label : field di dalam form dialog.
class FieldBaris extends StatelessWidget {
  final String label;
  final Widget child;
  final double lebarLabel;

  const FieldBaris({super.key, required this.label, required this.child, this.lebarLabel = 130});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: [
          SizedBox(
            width: lebarLabel,
            child: Text(label, style: const TextStyle(fontSize: 13.5, color: AppColors.textSecondary)),
          ),
          Expanded(child: child),
        ],
      ),
    );
  }
}
