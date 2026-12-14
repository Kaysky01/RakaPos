import 'package:excel/excel.dart';

import '../util/angka_excel.dart';
import '../util/export_excel.dart';

/// Satu kolom template: judul (harus sama dengan yang dibaca import), lebar, grup warna, dan panduan.
class _Kolom {
  final String judul;
  final double lebar;
  final int grup;
  final String keterangan;
  final String contoh;

  const _Kolom(this.judul, this.lebar, this.grup, this.keterangan, this.contoh);
}

/// Grup kolom: label di atas judul, warna judul, dan warna pita grup (ARGB).
const _grup = [
  ('PRODUK', 'FF2563EB', 'FF1D4ED8'),
  ('STOK & HARGA', 'FF16A34A', 'FF15803D'),
  ('KODE & LOKASI', 'FFEA580C', 'FFC2410C'),
  ('CATATAN', 'FF64748B', 'FF475569'),
];

const _kolom = [
  _Kolom(
      'Nama',
      26,
      0,
      'WAJIB di baris pertama. Boleh dikosongkan kalau sama dengan nama barang di baris atasnya. Nama yang belum ada '
          'di Daftar Nama dibuat otomatis.',
      'Kampas Rem'),
  _Kolom(
      'Kata Kunci',
      34,
      0,
      'Nama lain untuk pencarian, pisahkan koma. Cukup diisi sekali per nama barang. Yang ditulis dalam kurung hanya ketemu kalau dicari sendiri, tidak '
          'bisa digabung dengan kata lain (mobil, merk, dll).',
      'Brake Pad, (Sepatu Rem), Kampas Ban'),
  _Kolom('Mobil', 28, 0, 'Nama mobil. Lebih dari satu: pisahkan koma.', 'Panther New, Avanza, Innova'),
  _Kolom(
      'Tahun',
      16,
      0,
      'Urut sesuai kolom Mobil, pisahkan koma. Bentuk 2015, 16-20, atau 2016-2020. Isi 0 kalau mobilnya tanpa tahun. '
          'Satu isi saja = berlaku untuk semua mobil.',
      '0, 2015, 16-20'),
  _Kolom(
      'Type',
      14,
      0,
      'Urut sesuai kolom Mobil, pisahkan koma. Isi 0 kalau mobilnya tanpa type. Satu isi saja = berlaku untuk semua '
          'mobil.',
      '2.5, 0, G'),
  _Kolom('Merk', 14, 0, 'Merk barang. Kosong = produk tanpa merk.', 'RCA'),
  _Kolom('Jumlah Stok', 13, 1, 'Jumlah barang masuk (pcs). Kosong = 0, tidak ada stok masuk.', '7'),
  _Kolom('Stok Ideal', 12, 1, 'Kosong = dihitung otomatis.', '10'),
  _Kolom('Stok Ideal Minimal', 19, 1, 'Batas bawah stok ideal. Kosong = tidak diubah.', '4'),
  _Kolom('Sales', 16, 1, 'Nama sales / supplier.', 'Andika'),
  _Kolom('Modal', 13, 1, 'Harga modal per pcs. Ketik angka penuh tanpa titik/koma.', '15000'),
  _Kolom('Harga Pasaran Umum', 21, 1, 'Harga jual pasaran umum per pcs. Ketik angka penuh tanpa titik/koma.', '25000'),
  _Kolom(
      'Harga Pasaran Lainnya',
      32,
      1,
      'Nama pasaran lalu harganya, pisahkan koma. Nama yang belum ada di Setting Nama dibuat otomatis.',
      'Bengkel 20000, Oper Toko 15000'),
  _Kolom(
      'Harga Pasaran Per Mobil',
      32,
      1,
      'Nama mobil lalu harganya, pisahkan koma. Mobilnya harus ada di kolom Mobil baris yang sama.',
      'Panther 35000, Innova 30000'),
  _Kolom('Kode Barcode', 15, 2, 'Kosong = dibuat otomatis.', ''),
  _Kolom('SKU', 13, 2, 'Kode SKU / part number.', '323235'),
  _Kolom('No Rak', 10, 2, 'Lokasi rak barang.', 'A1'),
  _Kolom('Note', 26, 3, 'Catatan bebas.', 'Depan'),
];

/// Contoh pengisian (ada di sheet Panduan, bukan di sheet isian, supaya tidak ikut ter-import).
const _contoh = [
  [
    'Kampas Rem', 'Brake Pad, (Sepatu Rem), Kampas Ban', 'Panther New, Avanza, Innova', '0, 2015, 16-20', //
    '2.5, 0, G', 'RCA', 7, 10, 4, 'Andika', 15000, 25000, 'Bengkel 20000, Oper Toko 15000', //
    'Panther 35000, Innova 30000', '', '323235', 'A1', 'Depan',
  ],
  [
    '',
    '',
    'Sigra',
    '2016-2020',
    '',
    'RCA',
    3,
    '',
    '',
    'Andika',
    14000,
    '',
    '',
    '',
    '',
    '',
    'A1',
    'Nama ikut baris atas'
  ],
  ['Lampu', '', 'Inova', '', '', 'YB', 5, '', '', 'KTB', 30000, '', '', '', '', '', 'EW', ''],
  ['Filter Oli', '', 'Avanza', '2012-2018', '', '', '', '', '', '', '', '', '', '', '', '', '', 'Belum ada stok'],
];

/// Jumlah baris isian kosong bergaris yang disiapkan di template.
const _barisIsian = 200;

Border _garis([String warna = 'FFCBD5E1']) => Border(borderStyle: BorderStyle.Thin, borderColorHex: warna);

CellStyle _gaya({
  String latar = 'none',
  String warnaTeks = 'FF0F172A',
  bool tebal = false,
  bool miring = false,
  int? ukuran,
  HorizontalAlign rata = HorizontalAlign.Left,
  bool bergaris = true,
  bool bungkus = false,
}) =>
    CellStyle(
      backgroundColorHex: latar,
      fontColorHex: warnaTeks,
      bold: tebal,
      italic: miring,
      fontSize: ukuran,
      horizontalAlign: rata,
      verticalAlign: VerticalAlign.Center,
      textWrapping: bungkus ? TextWrapping.WrapText : null,
      leftBorder: bergaris ? _garis() : null,
      rightBorder: bergaris ? _garis() : null,
      topBorder: bergaris ? _garis() : null,
      bottomBorder: bergaris ? _garis() : null,
    );

CellIndex _sel(int kolom, int baris) => CellIndex.indexByColumnRow(columnIndex: kolom, rowIndex: baris);

/// Judul besar selebar tabel (sel digabung).
void _judul(Sheet s, int baris, int lebarKolom, String teks, CellStyle gaya) {
  s.merge(_sel(0, baris), _sel(lebarKolom - 1, baris));
  s.updateCell(_sel(0, baris), teks, cellStyle: gaya);
}

/// Template import katalog yang rapi: judul, pita grup berwarna, judul kolom berwarna per grup, tabel isian
/// bergaris dengan baris belang, plus sheet "Panduan" berisi arti tiap kolom dan contoh pengisian.
/// Import membaca sheet pertama dan mencari baris judul kolom sendiri, jadi judul/pita di atas tidak mengganggu.
Future<String> unduhTemplateImportRapi() => simpanBerkasExcel(isiTemplateImport(), 'Template Import Katalog');

/// Isi file template: kolom Tahun & Type (D, E) berformat Teks supaya "10-15" tidak diubah Excel jadi tanggal.
List<int> isiTemplateImport() => kolomFormatTeks(buatTemplateImport().encode()!, const {'D', 'E'}, 5);

/// Workbook template (tanpa disimpan) — dipisah supaya bisa dites.
Excel buatTemplateImport() {
  final excel = Excel.createExcel();
  final s = excel[excel.getDefaultSheet()!];
  final n = _kolom.length;

  // Baris 1-2: judul & petunjuk singkat.
  _judul(
      s,
      0,
      n,
      'TEMPLATE IMPORT KATALOG  ·  RAKA POS',
      _gaya(
          latar: 'FF1E3A8A',
          warnaTeks: 'FFFFFFFF',
          tebal: true,
          ukuran: 16,
          rata: HorizontalAlign.Center,
          bergaris: false));
  _judul(
      s,
      1,
      n,
      'Isi mulai baris 5 (di bawah judul kolom). Hanya Nama yang wajib (kosong = sama dengan baris atasnya). '
      'Lihat sheet "Panduan" untuk arti tiap kolom & contoh.',
      _gaya(latar: 'FFDBEAFE', warnaTeks: 'FF1E3A8A', miring: true, rata: HorizontalAlign.Center, bergaris: false));

  // Baris 3: pita grup kolom.
  var mulai = 0;
  for (var g = 0; g < _grup.length; g++) {
    final jumlah = _kolom.where((k) => k.grup == g).length;
    if (jumlah == 0) continue;
    final gaya =
        _gaya(latar: _grup[g].$3, warnaTeks: 'FFFFFFFF', tebal: true, ukuran: 10, rata: HorizontalAlign.Center);
    // Gabung dulu (sel masih kosong), baru isi sel pertama: Excel mewarnai seluruh area gabungan dari sel pertama.
    // Jangan menulis sel lain di area gabungan — package excel 2.1.0 lalu menghapus label sel pertama.
    if (jumlah > 1) s.merge(_sel(mulai, 2), _sel(mulai + jumlah - 1, 2));
    s.updateCell(_sel(mulai, 2), _grup[g].$1, cellStyle: gaya);
    mulai += jumlah;
  }

  // Baris 4: judul kolom (teksnya dibaca import — jangan diubah). Nama merah = wajib.
  for (var c = 0; c < n; c++) {
    final k = _kolom[c];
    final latar = c == 0 ? 'FFDC2626' : _grup[k.grup].$2;
    s.updateCell(_sel(c, 3), k.judul,
        cellStyle: _gaya(latar: latar, warnaTeks: 'FFFFFFFF', tebal: true, ukuran: 11, rata: HorizontalAlign.Center));
    s.setColWidth(c, k.lebar);
  }

  // Baris isian kosong bergaris, belang supaya mudah dibaca.
  for (var r = 0; r < _barisIsian; r++) {
    final gaya = _gaya(latar: r.isOdd ? 'FFF1F5F9' : 'FFFFFFFF');
    for (var c = 0; c < n; c++) {
      s.updateCell(_sel(c, 4 + r), '', cellStyle: gaya);
    }
  }

  // Sheet Panduan: arti kolom + contoh pengisian.
  final p = excel['Panduan'];
  _judul(
      p,
      0,
      4,
      'PANDUAN KOLOM TEMPLATE IMPORT',
      _gaya(
          latar: 'FF1E3A8A',
          warnaTeks: 'FFFFFFFF',
          tebal: true,
          ukuran: 14,
          rata: HorizontalAlign.Center,
          bergaris: false));
  const judulPanduan = ['Kolom', 'Wajib?', 'Keterangan', 'Contoh'];
  for (var c = 0; c < judulPanduan.length; c++) {
    p.updateCell(_sel(c, 1), judulPanduan[c],
        cellStyle: _gaya(latar: 'FF334155', warnaTeks: 'FFFFFFFF', tebal: true, rata: HorizontalAlign.Center));
  }
  for (var i = 0; i < n; i++) {
    final k = _kolom[i];
    final wajib = i == 0;
    final belang = i.isOdd ? 'FFF8FAFC' : 'FFFFFFFF';
    p.updateCell(_sel(0, 2 + i), k.judul,
        cellStyle: _gaya(latar: _grup[k.grup].$2, warnaTeks: 'FFFFFFFF', tebal: true));
    p.updateCell(_sel(1, 2 + i), wajib ? 'WAJIB' : 'Boleh kosong',
        cellStyle: _gaya(
            latar: wajib ? 'FFFEE2E2' : belang,
            warnaTeks: wajib ? 'FFB91C1C' : 'FF64748B',
            tebal: wajib,
            rata: HorizontalAlign.Center));
    p.updateCell(_sel(2, 2 + i), k.keterangan, cellStyle: _gaya(latar: belang, bungkus: true));
    p.updateCell(_sel(3, 2 + i), k.contoh, cellStyle: _gaya(latar: belang, miring: true, warnaTeks: 'FF475569'));
  }
  p.setColWidth(0, 18);
  p.setColWidth(1, 14);
  p.setColWidth(2, 70);
  p.setColWidth(3, 30);

  final barisContoh = 2 + n + 2;
  _judul(p, barisContoh, 4, 'CONTOH PENGISIAN (salin ke sheet pertama kalau perlu)',
      _gaya(latar: 'FF0F766E', warnaTeks: 'FFFFFFFF', tebal: true, rata: HorizontalAlign.Center, bergaris: false));
  for (var c = 0; c < n; c++) {
    p.updateCell(_sel(c, barisContoh + 1), _kolom[c].judul,
        cellStyle: _gaya(latar: c == 0 ? 'FFDC2626' : _grup[_kolom[c].grup].$2, warnaTeks: 'FFFFFFFF', tebal: true));
  }
  for (var r = 0; r < _contoh.length; r++) {
    for (var c = 0; c < n; c++) {
      p.updateCell(_sel(c, barisContoh + 2 + r), _contoh[r][c],
          cellStyle: _gaya(latar: r.isOdd ? 'FFF0FDFA' : 'FFFFFFFF'));
    }
  }

  return excel;
}
