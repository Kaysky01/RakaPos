import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

/// Angka asli satu sel Excel. [ribuan]: format selnya menampilkan 3 angka desimal, mis. nilai 300 tampil
/// "Rp 300,000" — yang dimaksud pengisi adalah 300 ribu, bukan 300 rupiah. [tanggal]: sel berformat tanggal; Excel
/// mengubah ketikan "10-15" menjadi 15 Oktober.
typedef AngkaExcel = ({num nilai, bool ribuan, bool tanggal});

/// Angka semua sel di sheet pertama, kunci = alamat sel ("G5"). Dibaca langsung dari isi .xlsx karena package
/// excel 2.1.0 tidak memberi tahu format sel, mengubah angka berformat buatan sendiri menjadi tanggal, dan untuk
/// rumus hanya mengembalikan teks rumusnya (di sini dipakai hasil hitungnya).
Map<String, AngkaExcel> bacaAngkaExcel(List<int> bytes) {
  final arsip = ZipDecoder().decodeBytes(bytes);
  XmlDocument? buka(String nama) {
    final f = arsip.findFile(nama);
    return f == null ? null : XmlDocument.parse(utf8.decode(f.content as List<int>));
  }

  final sheet = buka(_sheetPertama(buka) ?? 'xl/worksheets/sheet1.xml');
  if (sheet == null) return const {};
  final gaya = _bacaGaya(buka('xl/styles.xml'));

  final out = <String, AngkaExcel>{};
  for (final c in sheet.findAllElements('c', namespace: '*')) {
    final tipe = c.getAttribute('t');
    final alamat = c.getAttribute('r');
    if (alamat == null || (tipe != null && tipe != 'n')) continue;
    final v = c.findElements('v', namespace: '*').firstOrNull;
    final n = v == null ? null : num.tryParse(v.innerText.trim());
    if (n == null) continue;
    final s = int.tryParse(c.getAttribute('s') ?? '') ?? 0;
    out[alamat] = (nilai: n, ribuan: gaya.ribuan.contains(s), tanggal: gaya.tanggal.contains(s));
  }
  return out;
}

String? _sheetPertama(XmlDocument? Function(String) buka) {
  final s = buka('xl/workbook.xml')?.findAllElements('sheet', namespace: '*').firstOrNull;
  final id = s?.attributes.where((a) => a.name.local == 'id' && a.name.prefix != null).firstOrNull?.value;
  final rel = buka('xl/_rels/workbook.xml.rels')
      ?.findAllElements('Relationship', namespace: '*')
      .where((r) => r.getAttribute('Id') == id)
      .firstOrNull;
  final t = rel?.getAttribute('Target');
  if (t == null) return null;
  return t.startsWith('/') ? t.substring(1) : 'xl/$t';
}

/// Nomor gaya sel (atribut s) yang format angkanya menampilkan 3 desimal, dan yang berformat tanggal.
({Set<int> ribuan, Set<int> tanggal}) _bacaGaya(XmlDocument? gaya) {
  if (gaya == null) return (ribuan: const {}, tanggal: const {});
  final format = {
    for (final f in gaya.findAllElements('numFmt', namespace: '*'))
      f.getAttribute('numFmtId'): f.getAttribute('formatCode') ?? '',
  };
  final ribuan = {
    for (final f in format.entries)
      if (formatRibuan(f.value)) f.key
  };
  final tanggal = {
    for (var i = 14; i <= 17; i++) '$i', // format tanggal bawaan Excel
    '22',
    for (final f in format.entries)
      if (_formatTanggal(f.value)) f.key,
  };
  final xf = gaya.findAllElements('cellXfs', namespace: '*').firstOrNull?.findElements('xf', namespace: '*').toList() ??
      const [];
  Set<int> nomor(Set<String?> id) => {
        for (var i = 0; i < xf.length; i++)
          if (id.contains(xf[i].getAttribute('numFmtId'))) i,
      };
  return (ribuan: nomor(ribuan), tanggal: nomor(tanggal));
}

bool _formatTanggal(String format) =>
    RegExp('[dmy]', caseSensitive: false).hasMatch(format.replaceAll(RegExp(r'"[^"]*"|\\.|\[[^\]]*\]'), ''));

/// Mengubah kolom tertentu (huruf kolom) di sheet pertama mulai [barisAwal] menjadi format Teks, supaya Excel tidak
/// mengubah ketikan "10-15" menjadi tanggal. Package excel 2.1.0 tidak bisa menyetel format sel.
List<int> kolomFormatTeks(List<int> bytes, Set<String> kolom, int barisAwal) {
  final arsip = ZipDecoder().decodeBytes(bytes);
  XmlDocument? buka(String nama) {
    final f = arsip.findFile(nama);
    return f == null ? null : XmlDocument.parse(utf8.decode(f.content as List<int>));
  }

  final namaSheet = _sheetPertama(buka) ?? 'xl/worksheets/sheet1.xml';
  final sheet = buka(namaSheet)!, gaya = buka('xl/styles.xml')!;
  final daftar = gaya.findAllElements('cellXfs', namespace: '*').first;
  final xf = daftar.findElements('xf', namespace: '*').toList();
  final baru = <int, int>{}; // gaya asal -> salinannya yang berformat Teks
  for (final c in sheet.findAllElements('c', namespace: '*')) {
    final m = RegExp(r'^([A-Z]+)(\d+)$').firstMatch(c.getAttribute('r') ?? '');
    if (m == null || !kolom.contains(m[1]) || int.parse(m[2]!) < barisAwal) continue;
    final asal = int.tryParse(c.getAttribute('s') ?? '') ?? 0;
    final ke = baru.putIfAbsent(asal, () {
      daftar.children.add(xf[asal].copy()
        ..setAttribute('numFmtId', '49')
        ..setAttribute('applyNumberFormat', '1'));
      return xf.length + baru.length;
    });
    c.setAttribute('s', '$ke');
  }
  daftar.setAttribute('count', '${xf.length + baru.length}');

  final out = Archive();
  for (final f in arsip.files) {
    final isi = f.name == namaSheet
        ? utf8.encode(sheet.toXmlString())
        : f.name == 'xl/styles.xml'
            ? utf8.encode(gaya.toXmlString())
            : f.content as List<int>;
    out.addFile(ArchiveFile(f.name, isi.length, isi));
  }
  return ZipEncoder().encode(out)!;
}

/// Format angka dengan tepat 3 desimal (`#,##0.000`) atau akhiran ",000" yang ditempel (`#,##0",000"`).
/// `#,##0` dan `0,000` (pemisah ribuan biasa) bukan.
bool formatRibuan(String format) {
  final positif =
      format.split(';').first.replaceAllMapped(RegExp(r'"([^"]*)"|\\(.)'), (m) => (m[1] ?? m[2]!).replaceAll(',', '.'));
  return RegExp(r'[0#?]\.000(?![0#?])').hasMatch(positif);
}

/// Angka rupiah dari teks: "Rp 45.000", "45,000", "300.000,00". Desimal (1-2 angka di ujung) dibuang.
int? angkaDariTeks(String teks) {
  final t = teks.trim().replaceFirst(RegExp(r'[.,]\d{1,2}$'), '').replaceAll(RegExp(r'[^0-9]'), '');
  return t.isEmpty ? null : int.tryParse(t);
}

/// Isi kolom berpasangan nama + harga: "Bengkel 75000, Grosir 70.000" (pemisah koma, titik koma, atau baris baru).
/// Koma yang langsung diikuti angka dianggap bagian angka ("75,000" / "PTH 2,5").
/// Mengembalikan null kalau ada bagian yang tidak punya nama atau harga.
List<({String nama, int harga})>? bacaNamaHarga(String teks) {
  final out = <({String nama, int harga})>[];
  for (final bagian in teks.split(RegExp(r'[;\r\n]+|,(?!\d)'))) {
    final b = bagian.trim();
    if (b.isEmpty) continue;
    final m = RegExp(r'^(.*?\S)(?:\s*[=:]\s*|\s+)(?:rp\.?\s*)?(\d[\d.,]*)$', caseSensitive: false).firstMatch(b);
    final harga = m == null ? null : angkaDariTeks(m[2]!);
    if (harga == null) return null;
    out.add((nama: m![1]!.trim(), harga: harga));
  }
  return out;
}
