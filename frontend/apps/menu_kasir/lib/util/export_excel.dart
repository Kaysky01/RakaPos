import 'dart:io';

import 'package:excel/excel.dart';

/// Tulis tabel ke Downloads\<nama>_<tanggal-jam>.xlsx lalu tampilkan di Explorer.
/// Mengembalikan path file.
Future<String> exportExcel({
  required String nama,
  required List<String> header,
  required List<List<Object?>> rows,
  List<Object?>? footer,
}) async {
  final excel = Excel.createExcel();
  // Tulis langsung ke sheet bawaan tanpa rename: Excel.rename/delete di package excel 2.1.0 selalu gagal
  // ("Cannot remove from an unmodifiable list") karena mencoba menghapus dari daftar file arsip yang tidak bisa diubah.
  final sheet = excel[excel.getDefaultSheet()!];
  // Selalu kirim salinan: appendRow mengubah list (membuang sel kosong di ujung), sehingga list const gagal.
  sheet.appendRow([...header]);
  for (final r in rows) {
    sheet.appendRow([...r]);
  }
  if (footer != null) {
    sheet.appendRow([]);
    sheet.appendRow([...footer]);
  }

  return simpanExcel(excel, nama);
}

/// Simpan workbook ke Downloads\<nama>_<tanggal-jam>.xlsx lalu tampilkan di Explorer. Mengembalikan path file.
Future<String> simpanExcel(Excel excel, String nama) => simpanBerkasExcel(excel.encode()!, nama);

/// Sama dengan [simpanExcel] untuk isi .xlsx yang sudah jadi.
Future<String> simpanBerkasExcel(List<int> isi, String nama) async {
  final now = DateTime.now();
  String two(int n) => n.toString().padLeft(2, '0');
  final stamp = '${now.year}${two(now.month)}${two(now.day)}_${two(now.hour)}${two(now.minute)}';
  final home = Platform.environment['USERPROFILE'] ?? Directory.systemTemp.path;
  final dir = Directory('$home\\Downloads');
  if (!dir.existsSync()) dir.createSync(recursive: true);
  final path = '${dir.path}\\${nama.replaceAll(' ', '_')}_$stamp.xlsx';

  await File(path).writeAsBytes(isi, flush: true);
  await Process.run('explorer.exe', ['/select,', path]);
  return path;
}
