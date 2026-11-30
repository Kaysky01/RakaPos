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
  final sheetLama = excel.getDefaultSheet()!;
  excel.rename(sheetLama, nama);
  final sheet = excel[nama];
  sheet.appendRow(header);
  for (final r in rows) {
    sheet.appendRow(r);
  }
  if (footer != null) {
    sheet.appendRow([]);
    sheet.appendRow(footer);
  }

  final now = DateTime.now();
  String two(int n) => n.toString().padLeft(2, '0');
  final stamp = '${now.year}${two(now.month)}${two(now.day)}_${two(now.hour)}${two(now.minute)}';
  final home = Platform.environment['USERPROFILE'] ?? Directory.systemTemp.path;
  final dir = Directory('$home\\Downloads');
  if (!dir.existsSync()) dir.createSync(recursive: true);
  final path = '${dir.path}\\${nama.replaceAll(' ', '_')}_$stamp.xlsx';

  await File(path).writeAsBytes(excel.encode()!, flush: true);
  await Process.run('explorer.exe', ['/select,', path]);
  return path;
}
