import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import 'format.dart';
import 'perangkat.dart';

class Toko {
  final String nama;
  final String alamat;
  final String telp;
  final int jumlahKomputer;
  final bool adaLogo;
  final int logoVersi;
  final bool sembunyikanModal;

  const Toko({
    required this.nama,
    this.alamat = '',
    this.telp = '',
    this.jumlahKomputer = 4,
    this.adaLogo = false,
    this.logoVersi = 0,
    this.sembunyikanModal = true,
  });

  factory Toko.fromJson(Map<String, dynamic> j) => Toko(
        nama: j['nama'] as String? ?? 'Toko',
        alamat: j['alamat'] as String? ?? '',
        telp: j['telp'] as String? ?? '',
        jumlahKomputer: (j['jumlah_komputer'] as num?)?.toInt() ?? 4,
        adaLogo: j['ada_logo'] as bool? ?? false,
        logoVersi: (j['logo_versi'] as num?)?.toInt() ?? 0,
        sembunyikanModal: j['sembunyikan_modal'] as bool? ?? true,
      );
}

class LabelBarcode {
  final String nama;
  final String mobil;
  final String merk;
  final String barcode;
  final String rak;
  final int jumlah;

  const LabelBarcode({
    required this.nama,
    required this.mobil,
    required this.merk,
    required this.barcode,
    this.rak = '',
    required this.jumlah,
  });
}

/// Kirim PDF ke printer tersimpan; kalau belum dipilih atau tidak ketemu, buka dialog cetak Windows.
Future<void> _cetak(Uint8List bytes, {required String nama, required PdfPageFormat format, required Future<String?> printer}) async {
  final namaPrinter = await printer;
  if (namaPrinter != null) {
    final daftar = await Printing.listPrinters();
    for (final p in daftar) {
      if (p.name == namaPrinter && p.isAvailable) {
        final ok = await Printing.directPrintPdf(printer: p, name: nama, format: format, onLayout: (_) async => bytes);
        if (ok) return;
        throw Exception('Printer "$namaPrinter" menolak pekerjaan cetak');
      }
    }
  }
  await Printing.layoutPdf(name: nama, format: format, onLayout: (_) async => bytes);
}

/// Nota termal 80 mm (PDF hal. 54: logo/nama toko, alamat, telp, kasir, customer, waktu, barang, total, kembalian).
Future<void> cetakNota(Map<String, dynamic> nota, Toko toko, {bool salinan = false, Uint8List? logo}) async {
  final items = (nota['items'] as List? ?? const []).cast<Map<String, dynamic>>();
  final metode = (nota['metode'] as String? ?? 'cash');
  final bon = nota['status'] == 'bon' || metode == 'bon';
  int n(String k) => (nota[k] as num?)?.toInt() ?? 0;

  const kecil = pw.TextStyle(fontSize: 7.5);
  const biasa = pw.TextStyle(fontSize: 8.5);
  final tebal = pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold);

  pw.Widget baris(String kiri, String kanan, {pw.TextStyle? style}) => pw.Row(children: [
        pw.Expanded(child: pw.Text(kiri, style: style ?? biasa)),
        pw.Text(kanan, style: style ?? biasa),
      ]);

  final doc = pw.Document();
  doc.addPage(pw.Page(
    pageFormat: PdfPageFormat.roll80.copyWith(marginLeft: 4 * PdfPageFormat.mm, marginRight: 4 * PdfPageFormat.mm),
    build: (_) => pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        if (salinan) pw.Center(child: pw.Text('-- SALINAN --', style: tebal)),
        if (logo != null)
          pw.Center(child: pw.Image(pw.MemoryImage(logo), height: 14 * PdfPageFormat.mm, fit: pw.BoxFit.contain)),
        pw.Center(child: pw.Text(toko.nama, style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold))),
        if (toko.alamat.isNotEmpty) pw.Center(child: pw.Text(toko.alamat, style: kecil, textAlign: pw.TextAlign.center)),
        if (toko.telp.isNotEmpty) pw.Center(child: pw.Text('Telp ${toko.telp}', style: kecil)),
        pw.Divider(thickness: 0.5),
        baris('No: ${nota['no_nota'] ?? '-'}', waktu(nota['dibayar_at'] ?? nota['waktu']), style: kecil),
        baris('Kasir: ${nota['kasir'] ?? nota['karyawan'] ?? '-'}', 'Customer: ${nota['customer'] ?? 'Reguler'}', style: kecil),
        pw.Divider(thickness: 0.5),
        for (final it in items) ...[
          pw.Text('${it['nama']} ${it['merk']}', style: tebal),
          if ((it['barcode'] as String? ?? '').isNotEmpty) pw.Text('${it['barcode']}', style: kecil),
          baris('${it['qty']} x ${angka((it['harga_satuan'] as num).toInt())}', angka((it['total'] as num).toInt())),
          pw.SizedBox(height: 2),
        ],
        pw.Divider(thickness: 0.5),
        baris('Subtotal', angka(n('subtotal'))),
        if (n('jasa') > 0) baris('Jasa${nota['jasa_keterangan'] != null ? ' (${nota['jasa_keterangan']})' : ''}', angka(n('jasa'))),
        baris('Total Belanja', angka(n('total')), style: tebal),
        baris(bon ? 'DP (Bon)' : (metode == 'transfer' ? 'Transfer' : 'Cash'), angka(n('bayar'))),
        if (bon) ...[
          baris('Sisa Hutang', angka(n('sisa_hutang')), style: tebal),
          if (nota['jatuh_tempo'] != null) baris('Jatuh tempo', tanggal(nota['jatuh_tempo'])),
        ] else
          baris('Kembalian', angka(n('kembalian')), style: tebal),
        if ((nota['keterangan'] as String? ?? '').isNotEmpty) ...[
          pw.SizedBox(height: 4),
          pw.Text('Catatan: ${nota['keterangan']}', style: kecil),
        ],
        pw.SizedBox(height: 8),
        pw.Center(child: pw.Text('Terima Kasih', style: tebal)),
        pw.SizedBox(height: 12),
      ],
    ),
  ));
  await _cetak(await doc.save(),
      nama: 'Nota ${nota['no_nota'] ?? ''}', format: PdfPageFormat.roll80, printer: Perangkat.printerNota());
}

/// Tulisan kode di stiker diberi spasi supaya mudah dibaca: bagian nota (produk+mobil+merk) lalu 4 karakter
/// sales+acak, mis. "KY4H4J88J57" → "KY4H4J8 8J57". Garis barcode tetap memakai kode tanpa spasi.
String barcodeTerbaca(String kode) => kode.length >= 8 && !kode.contains(' ')
    ? '${kode.substring(0, kode.length - 4)} ${kode.substring(kode.length - 4)}'
    : kode;

/// Setingan stiker barcode untuk printer di komputer ini (bisa banyak, mis. "5x4" dan "4x3", supaya ganti
/// ukuran stiker tidak perlu menyetel ulang). Semua ukuran dalam mm, ukuran tulisan dalam pt (seperti di Word).
class KalibrasiLabel {
  final String nama;
  final double lebar;
  final double tinggi;

  /// Jumlah stiker berjajar dalam satu baris gulungan (1 line, 2 line, 3 line, ...).
  final int kolom;

  /// Jarak kosong antar stiker yang berjajar.
  final double jarakKolom;

  /// Geser isi stiker: positif = ke kanan / ke bawah.
  final double geserX;
  final double geserY;

  /// Jarak kosong di tepi stiker.
  final double tepi;

  final double ukuranNama;
  final double ukuranKode;
  final double ukuranMobil;

  /// Tinggi garis barcode (0 = otomatis mengisi sisa tempat) dan lebarnya (% dari lebar isi stiker).
  final double tinggiBarcode;
  final double lebarBarcode;

  /// Putar 180° untuk printer yang mengeluarkan stiker terbalik.
  final bool putar;

  const KalibrasiLabel({
    this.nama = '6x3',
    this.lebar = 60,
    this.tinggi = 30,
    this.kolom = 1,
    this.jarakKolom = 2,
    this.geserX = 0,
    this.geserY = 0,
    this.tepi = 2,
    this.ukuranNama = 7.5,
    this.ukuranKode = 6.5,
    this.ukuranMobil = 6,
    this.tinggiBarcode = 0,
    this.lebarBarcode = 100,
    this.putar = false,
  });

  static const bawaan = KalibrasiLabel();

  factory KalibrasiLabel.fromJson(Map<String, dynamic> j) {
    double d(String k, double awal) => (j[k] as num?)?.toDouble() ?? awal;
    // Data lama (satu skala untuk semua tulisan) tetap terbaca.
    final skala = d('skala_tulisan', 1);
    final nama = (j['nama'] as String? ?? '').trim();
    return KalibrasiLabel(
      nama: nama.isEmpty ? 'Setingan' : nama,
      lebar: d('lebar', 60).clamp(10, 200),
      tinggi: d('tinggi', 30).clamp(10, 200),
      kolom: d('kolom', 1).round().clamp(1, 6),
      jarakKolom: d('jarak_kolom', 2).clamp(0, 20),
      geserX: d('geser_x', 0).clamp(-10, 10),
      geserY: d('geser_y', 0).clamp(-10, 10),
      tepi: d('tepi', 2).clamp(0, 10),
      ukuranNama: d('ukuran_nama', 7.5 * skala).clamp(3, 40),
      ukuranKode: d('ukuran_kode', 6.5 * skala).clamp(3, 40),
      ukuranMobil: d('ukuran_mobil', 6 * skala).clamp(3, 40),
      tinggiBarcode: d('tinggi_barcode', 0).clamp(0, 150),
      lebarBarcode: d('lebar_barcode', 100).clamp(20, 100),
      putar: j['putar'] as bool? ?? false,
    );
  }

  Map<String, dynamic> toJson() => {
        'nama': nama,
        'lebar': lebar,
        'tinggi': tinggi,
        'kolom': kolom,
        'jarak_kolom': jarakKolom,
        'geser_x': geserX,
        'geser_y': geserY,
        'tepi': tepi,
        'ukuran_nama': ukuranNama,
        'ukuran_kode': ukuranKode,
        'ukuran_mobil': ukuranMobil,
        'tinggi_barcode': tinggiBarcode,
        'lebar_barcode': lebarBarcode,
        'putar': putar,
      };

  /// Salinan dengan sebagian nilai diganti; nilai dibatasi ke rentang wajar lewat fromJson.
  KalibrasiLabel salin(Map<String, dynamic> ubah) => KalibrasiLabel.fromJson({...toJson(), ...ubah});

  /// Lebar satu baris gulungan: semua stiker yang berjajar + jarak di antaranya.
  double get lebarBaris => lebar * kolom + jarakKolom * (kolom - 1);

  PdfPageFormat get format => PdfPageFormat(lebarBaris * PdfPageFormat.mm, tinggi * PdfPageFormat.mm, marginAll: 0);
}

/// PDF stiker barcode sesuai setingan: satu halaman = satu baris gulungan berisi [KalibrasiLabel.kolom] stiker.
/// Urutan isi (PDF hal. 54): nama produk, kode barcode, barcode, nama mobil. No rak tidak dicetak.
/// [tes] mengisi semua kolom dengan contoh dan menambahkan bingkai + tanda tengah untuk mengecek posisi.
Future<Uint8List> pdfLabel(List<LabelBarcode> labels, KalibrasiLabel k, {bool tes = false}) async {
  const mm = PdfPageFormat.mm;
  // Geser dibuat lewat jarak tepi: kanan +x → tepi kiri bertambah, tepi kanan berkurang (minimal 0).
  double tepi(double v) => v < 0 ? 0 : v * mm;
  final padding = pw.EdgeInsets.fromLTRB(
    tepi(k.tepi + k.geserX),
    tepi(k.tepi + k.geserY),
    tepi(k.tepi - k.geserX),
    tepi(k.tepi - k.geserY),
  );
  final lebarIsi = (k.lebar - 2 * k.tepi).clamp(5, 200) * mm;

  pw.Widget teks(String s, double ukuran, {bool tebal = false, double spasi = 0}) => pw.Text(s,
      maxLines: 1,
      overflow: pw.TextOverflow.clip,
      style: pw.TextStyle(fontSize: ukuran, fontWeight: tebal ? pw.FontWeight.bold : null, letterSpacing: spasi));

  pw.Widget isi(LabelBarcode l) {
    final otomatis = k.tinggiBarcode <= 0;
    final garis = pw.BarcodeWidget(
      barcode: pw.Barcode.code128(),
      data: l.barcode,
      drawText: false,
      width: lebarIsi * k.lebarBarcode / 100,
      height: otomatis ? null : k.tinggiBarcode * mm,
    );
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.center,
      mainAxisAlignment: otomatis ? pw.MainAxisAlignment.start : pw.MainAxisAlignment.spaceEvenly,
      children: [
        teks('${l.nama} ${l.merk}', k.ukuranNama, tebal: true),
        pw.SizedBox(height: 1),
        teks(barcodeTerbaca(l.barcode), k.ukuranKode, spasi: 0.5),
        pw.SizedBox(height: 1),
        if (otomatis) pw.Expanded(child: pw.Center(child: garis)) else garis,
        if (l.mobil.isNotEmpty) ...[
          pw.SizedBox(height: 1),
          teks(l.mobil, k.ukuranMobil),
        ],
      ],
    );
  }

  pw.Widget stiker(LabelBarcode? l) {
    pw.Widget w = l == null ? pw.SizedBox() : pw.Padding(padding: padding, child: isi(l));
    if (tes) {
      w = pw.Stack(children: [
        // Bingkai tepat di tepi stiker dan garis tengah: harus pas dengan kertas setelah dikalibrasi.
        pw.Positioned.fill(
          child: pw.Container(decoration: pw.BoxDecoration(border: pw.Border.all(width: 0.6))),
        ),
        pw.Positioned.fill(
          child: pw.Center(child: pw.Container(width: 3 * mm, height: 0.4, color: PdfColors.black)),
        ),
        pw.Positioned.fill(child: w),
      ]);
    }
    return pw.SizedBox(width: k.lebar * mm, height: k.tinggi * mm, child: w);
  }

  // Semua salinan diratakan lalu dibagi per baris gulungan; baris terakhir boleh tidak penuh.
  final semua = [
    for (final l in labels)
      for (var i = 0; i < l.jumlah; i++) l,
  ];
  final doc = pw.Document();
  for (var i = 0; i < semua.length; i += k.kolom) {
    final baris = [
      for (var c = 0; c < k.kolom; c++) tes ? labelContoh : (i + c < semua.length ? semua[i + c] : null),
    ];
    pw.Widget w = pw.Row(children: [
      for (var c = 0; c < k.kolom; c++) ...[
        if (c > 0) pw.SizedBox(width: k.jarakKolom * mm),
        stiker(baris[c]),
      ],
    ]);
    if (k.putar) w = pw.Transform.rotateBox(angle: 3.141592653589793, child: w);
    doc.addPage(pw.Page(pageFormat: k.format, build: (_) => w));
  }
  return doc.save();
}

/// Contoh stiker untuk cetak tes dan pratinjau kalibrasi.
const labelContoh = LabelBarcode(
  nama: 'Kampas Rem Depan',
  merk: 'Aspira',
  mobil: 'SGR 10, AVZ',
  barcode: 'KY4H4J88J57',
  jumlah: 1,
);

/// Cetak stiker barcode memakai setingan aktif komputer ini.
Future<void> cetakLabel(List<LabelBarcode> labels) async {
  if (labels.every((l) => l.jumlah <= 0)) return;
  final k = await Perangkat.kalibrasiLabel();
  await _cetak(await pdfLabel(labels, k), nama: 'Label barcode', format: k.format, printer: Perangkat.printerLabel());
}

/// Cetak satu baris stiker tes (bingkai di tepi tiap stiker) untuk mengecek setingan.
Future<void> cetakTesLabel(KalibrasiLabel k) async {
  await _cetak(await pdfLabel(const [labelContoh], k, tes: true),
      nama: 'Tes label barcode', format: k.format, printer: Perangkat.printerLabel());
}

/// Daftar nama printer Windows untuk dipilih.
Future<List<String>> daftarPrinter() async => [for (final p in await Printing.listPrinters()) p.name];
