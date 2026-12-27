import 'dart:math' as math;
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

  /// Setting Penjualan: jumlah (pcs) di layar penjualan tidak bisa diketik, bertambah hanya lewat scan.
  final bool kunciPcs;

  /// Setting Penjualan: layar penjualan membacakan total transaksi / total retur.
  final bool suaraTotal;
  final bool suaraRetur;

  /// Batas bon per customer: total hutang (Rupiah) dan jumlah nota bon belum lunas. 0 = tanpa batas.
  final int batasBon;
  final int batasNotaBon;

  /// Saklar tampilan Pengaturan Umum (PDF hal. 61): total nilai di katalog / di Transaksi, kolom stok ideal di
  /// Order Produk, dan stok sistem disembunyikan saat stok opname.
  final bool tampilNilaiKatalog;
  final bool tampilNilaiTransaksi;
  final bool tampilStokIdealOrder;
  final bool opnameSembunyiStok;

  /// Pengaturan Tampilan Penjualan: lama tampil per gambar iklan (detik); modal ditutup bintang (bukan blur).
  final int iklanDetik;
  final bool modalBintang;

  const Toko({
    required this.nama,
    this.alamat = '',
    this.telp = '',
    this.jumlahKomputer = 4,
    this.adaLogo = false,
    this.logoVersi = 0,
    this.sembunyikanModal = true,
    this.kunciPcs = false,
    this.suaraTotal = false,
    this.suaraRetur = false,
    this.batasBon = 0,
    this.batasNotaBon = 0,
    this.tampilNilaiKatalog = true,
    this.tampilNilaiTransaksi = true,
    this.tampilStokIdealOrder = true,
    this.opnameSembunyiStok = true,
    this.iklanDetik = 30,
    this.modalBintang = false,
  });

  factory Toko.fromJson(Map<String, dynamic> j) => Toko(
        nama: j['nama'] as String? ?? 'Toko',
        alamat: j['alamat'] as String? ?? '',
        telp: j['telp'] as String? ?? '',
        jumlahKomputer: (j['jumlah_komputer'] as num?)?.toInt() ?? 4,
        adaLogo: j['ada_logo'] as bool? ?? false,
        logoVersi: (j['logo_versi'] as num?)?.toInt() ?? 0,
        sembunyikanModal: j['sembunyikan_modal'] as bool? ?? true,
        kunciPcs: j['kunci_pcs'] as bool? ?? false,
        suaraTotal: j['suara_total'] as bool? ?? false,
        suaraRetur: j['suara_retur'] as bool? ?? false,
        batasBon: (j['batas_bon'] as num?)?.toInt() ?? 0,
        batasNotaBon: (j['batas_nota_bon'] as num?)?.toInt() ?? 0,
        tampilNilaiKatalog: j['tampil_nilai_katalog'] as bool? ?? true,
        tampilNilaiTransaksi: j['tampil_nilai_transaksi'] as bool? ?? true,
        tampilStokIdealOrder: j['tampil_stok_ideal_order'] as bool? ?? true,
        opnameSembunyiStok: j['opname_sembunyi_stok'] as bool? ?? true,
        iklanDetik: (j['iklan_detik'] as num?)?.toInt() ?? 30,
        modalBintang: j['modal_bintang'] as bool? ?? false,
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

/// Kirim PDF ke printer tersimpan. Kalau belum dipilih: [pakaiDefault] langsung ke printer default Windows
/// (nota kasir: Enter langsung tercetak tanpa dialog), selain itu buka dialog cetak Windows.
/// [kertasDriver]: ukuran kertas diambil dari setelan driver printer, bukan dari PDF. Wajib untuk printer label:
/// plugin cetak Windows mengirim halaman yang lebih lebar dari tingginya sebagai landscape, sehingga driver
/// label (Zebra, dll.) memutar isi stiker 90°.
/// Hasil: nama printer yang menerima pekerjaan, [lewatDialogCetak] kalau dicetak lewat dialog Windows, atau null
/// kalau dialog cetak dibatalkan.
Future<String?> _cetak(Uint8List bytes,
    {required String nama,
    required PdfPageFormat format,
    required Future<String?> printer,
    bool pakaiDefault = false,
    bool kertasDriver = false}) async {
  final namaPrinter = await printer;
  if (namaPrinter != null || pakaiDefault) {
    final daftar = await Printing.listPrinters();
    for (final p in daftar) {
      final cocok = namaPrinter != null ? p.name == namaPrinter : p.isDefault;
      if (cocok && p.isAvailable) {
        // Driver yang macet (printer mati / kabel lepas / antrean error) bisa membuat panggilan ini tidak pernah
        // selesai: tanpa batas waktu tombol cetak tampak tidak bereaksi sama sekali.
        final ok = await Future.value(Printing.directPrintPdf(
                printer: p, name: nama, format: format, usePrinterSettings: kertasDriver, onLayout: (_) async => bytes))
            .timeout(const Duration(seconds: 45),
                onTimeout: () => throw Exception('Printer "${p.name}" tidak merespons. Cek printer menyala, kabel USB '
                    'tersambung, lalu kosongkan antrean printer di Windows (Settings > Printers > Open queue > '
                    'Cancel all).'));
        if (ok) return p.name;
        throw Exception('Printer "${p.name}" menolak pekerjaan cetak');
      }
    }
  }
  final ok = await Printing.layoutPdf(
      name: nama, format: format, usePrinterSettings: kertasDriver, onLayout: (_) async => bytes);
  return ok ? lewatDialogCetak : null;
}

/// Penanda hasil [_cetak]: dicetak lewat dialog cetak Windows (printer dipilih pengguna).
const lewatDialogCetak = '';

/// Setelan nota (struk) untuk printer nota komputer ini.
class SetelanNota {
  /// Lebar kertas struk dalam mm (58 atau 80).
  final double lebarKertas;

  /// Lebar yang benar-benar bisa dicetak printer: kertas 80 mm umumnya hanya 72 mm, kertas 58 mm ±48 mm.
  /// Nota dibuat selebar ini; kalau dibuat selebar kertas, sisi kanan terpotong dan isi tampak bergeser.
  final double lebarCetak;

  /// Jarak kosong kiri & kanan di dalam area cetak.
  final double tepi;

  /// Geser isi nota: positif = ke kanan, negatif = ke kiri.
  final double geserX;

  final double ukuranJudul;
  final double ukuranIsi;
  final bool tampilLogo;
  final double tinggiLogo;
  final bool tampilAlamat;
  final bool tampilBarcode;
  final String teksPenutup;

  /// Teks tambahan paling bawah, mis. "Barang yang sudah dibeli tidak dapat ditukar".
  final String catatanBawah;

  /// Kertas kosong di bawah supaya nota tidak terpotong di tulisan terakhir.
  final double jarakBawah;
  final int salinan;

  /// Cetak otomatis setelah kasir mengesahkan pembayaran (Enter).
  final bool cetakOtomatis;

  /// Buka laci uang (tersambung ke printer nota) saat Enter pembayaran / retur yang memakai uang cash.
  final bool bukaLaci;

  /// Colokan laci di printer: 0 = pin 2 (paling umum), 1 = pin 5.
  final int pinLaci;

  const SetelanNota({
    this.lebarKertas = 80,
    this.lebarCetak = 72,
    this.tepi = 1,
    this.geserX = 0,
    this.ukuranJudul = 13,
    this.ukuranIsi = 8.5,
    this.tampilLogo = true,
    this.tinggiLogo = 14,
    this.tampilAlamat = true,
    this.tampilBarcode = true,
    this.teksPenutup = 'Terima Kasih',
    this.catatanBawah = '',
    this.jarakBawah = 12,
    this.salinan = 1,
    this.cetakOtomatis = true,
    this.bukaLaci = true,
    this.pinLaci = 0,
  });

  static const bawaan = SetelanNota();

  factory SetelanNota.fromJson(Map<String, dynamic> j) {
    double d(String k, double awal) => (j[k] as num?)?.toDouble() ?? awal;
    bool b(String k, bool awal) => j[k] as bool? ?? awal;
    final kertas = d('lebar_kertas', 80).clamp(40, 120).toDouble();
    return SetelanNota(
      lebarKertas: kertas,
      lebarCetak: d('lebar_cetak', kertas <= 58 ? 48 : 72).clamp(30, kertas),
      tepi: d('tepi', 1).clamp(0, 15),
      geserX: d('geser_x', 0).clamp(-15, 15),
      ukuranJudul: d('ukuran_judul', 13).clamp(6, 30),
      ukuranIsi: d('ukuran_isi', 8.5).clamp(5, 20),
      tampilLogo: b('tampil_logo', true),
      tinggiLogo: d('tinggi_logo', 14).clamp(5, 40),
      tampilAlamat: b('tampil_alamat', true),
      tampilBarcode: b('tampil_barcode', true),
      teksPenutup: j['teks_penutup'] as String? ?? 'Terima Kasih',
      catatanBawah: j['catatan_bawah'] as String? ?? '',
      jarakBawah: d('jarak_bawah', 12).clamp(0, 60),
      salinan: d('salinan', 1).round().clamp(1, 5),
      cetakOtomatis: b('cetak_otomatis', true),
      bukaLaci: b('buka_laci', true),
      pinLaci: d('pin_laci', 0).round() == 1 ? 1 : 0,
    );
  }

  Map<String, dynamic> toJson() => {
        'lebar_kertas': lebarKertas,
        'lebar_cetak': lebarCetak,
        'tepi': tepi,
        'geser_x': geserX,
        'ukuran_judul': ukuranJudul,
        'ukuran_isi': ukuranIsi,
        'tampil_logo': tampilLogo,
        'tinggi_logo': tinggiLogo,
        'tampil_alamat': tampilAlamat,
        'tampil_barcode': tampilBarcode,
        'teks_penutup': teksPenutup,
        'catatan_bawah': catatanBawah,
        'jarak_bawah': jarakBawah,
        'salinan': salinan,
        'cetak_otomatis': cetakOtomatis,
        'buka_laci': bukaLaci,
        'pin_laci': pinLaci,
      };

  SetelanNota salin(Map<String, dynamic> ubah) => SetelanNota.fromJson({...toJson(), ...ubah});

  /// Halaman selebar area cetak printer; geser kanan menambah tepi kiri dan mengurangi tepi kanan (minimal 0).
  PdfPageFormat get format => PdfPageFormat(lebarCetak * PdfPageFormat.mm, double.infinity,
      marginLeft: (tepi + geserX).clamp(0, 30) * PdfPageFormat.mm,
      marginRight: (tepi - geserX).clamp(0, 30) * PdfPageFormat.mm,
      marginTop: 2 * PdfPageFormat.mm);
}

/// PDF nota termal (PDF hal. 54: logo/nama toko, alamat, telp, kasir, customer, waktu, barang, total, kembalian)
/// sesuai setelan nota.
Future<Uint8List> pdfNota(Map<String, dynamic> nota, Toko toko, SetelanNota s,
    {bool salinan = false, Uint8List? logo}) async {
  final items = (nota['items'] as List? ?? const []).cast<Map<String, dynamic>>();
  final metode = (nota['metode'] as String? ?? 'cash');
  // Nota putih: bon yang sudah dilunasi dicetak sebagai nota biasa (tanpa tanda NOTA BON).
  final lunasBon = nota['lunas_bon'] == true;
  final bon = !lunasBon && (nota['status'] == 'bon' || metode == 'bon');
  int n(String k) => (nota[k] as num?)?.toInt() ?? 0;

  final kecil = pw.TextStyle(fontSize: s.ukuranIsi - 1);
  final biasa = pw.TextStyle(fontSize: s.ukuranIsi);
  final tebal = pw.TextStyle(fontSize: s.ukuranIsi + 0.5, fontWeight: pw.FontWeight.bold);

  pw.Widget baris(String kiri, String kanan, {pw.TextStyle? style}) => pw.Row(children: [
        pw.Expanded(child: pw.Text(kiri, style: style ?? biasa)),
        pw.Text(kanan, style: style ?? biasa),
      ]);

  final doc = pw.Document();
  doc.addPage(pw.Page(
    pageFormat: s.format,
    build: (_) => pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        if (salinan) pw.Center(child: pw.Text('-- SALINAN --', style: tebal)),
        // Kepala nota: logo (tinggi sesuai setelan) dan nama toko, alamat, telp toko, akun penjualan yang membuat
        // nota, waktu, lalu nama customer tanpa label. No nota & nama kasir tidak dicetak.
        if (logo != null && s.tampilLogo)
          pw.Center(
              child: pw.Image(pw.MemoryImage(logo), height: s.tinggiLogo * PdfPageFormat.mm, fit: pw.BoxFit.contain)),
        pw.Center(
            child: pw.Text(toko.nama,
                textAlign: pw.TextAlign.center,
                style: pw.TextStyle(fontSize: s.ukuranJudul, fontWeight: pw.FontWeight.bold))),
        if (s.tampilAlamat && toko.alamat.isNotEmpty)
          pw.Center(child: pw.Text(toko.alamat, style: kecil, textAlign: pw.TextAlign.center)),
        if (s.tampilAlamat && toko.telp.isNotEmpty) pw.Center(child: pw.Text(toko.telp, style: kecil)),
        pw.Divider(thickness: 0.5),
        if (bon) ...[_spanduk('NOTA BON / HUTANG', s), pw.SizedBox(height: 4)],
        _barisInfo('${nota['karyawan'] ?? ''}', waktu(nota['dibayar_at'] ?? nota['waktu']),
            '${nota['customer'] ?? 'Reguler'}', kecil, tebal),
        pw.Divider(thickness: 0.5),
        for (final it in items) ...[
          // Kode barcode di sebelah nama barang; kalau tidak muat, otomatis turun ke baris berikutnya.
          pw.RichText(
            text: pw.TextSpan(children: [
              pw.TextSpan(text: '${it['nama']} ${it['merk']}'.trim(), style: tebal),
              if (s.tampilBarcode && (it['barcode'] as String? ?? '').isNotEmpty)
                pw.TextSpan(text: '  ${it['barcode']}', style: kecil),
            ]),
          ),
          baris('${it['qty']} x ${angka((it['harga_satuan'] as num).toInt())}', angka((it['total'] as num).toInt())),
          pw.SizedBox(height: 2),
        ],
        pw.Divider(thickness: 0.5),
        baris('Subtotal', angka(n('subtotal'))),
        if (n('jasa') > 0)
          baris('Jasa${nota['jasa_keterangan'] != null ? ' (${nota['jasa_keterangan']})' : ''}', angka(n('jasa'))),
        baris('Total Belanja', angka(n('total')), style: tebal),
        if (lunasBon) ...[
          if (n('bayar') > 0) baris(nota['metode_dp'] == 'transfer' ? 'DP (Transfer)' : 'DP', angka(n('bayar'))),
          baris('Pelunasan', angka(n('total') - n('bayar'))),
          baris('Status', 'LUNAS', style: tebal),
        ] else if (bon) ...[
          // Nota bon: DP (0 = bon utuh) dan sisa bon.
          baris(nota['metode_dp'] == 'transfer' ? 'DP (Transfer)' : 'DP', angka(n('bayar'))),
          baris('Sisa Bon', angka(n('sisa_hutang')), style: tebal),
          if (nota['jatuh_tempo'] != null) baris('Jatuh tempo', tanggal(nota['jatuh_tempo'])),
        ] else ...[
          baris(metode == 'transfer' ? 'Transfer' : 'Cash', angka(n('bayar'))),
          baris('Kembalian', angka(n('kembalian')), style: tebal),
        ],
        if ((nota['keterangan'] as String? ?? '').isNotEmpty) ...[
          pw.SizedBox(height: 4),
          pw.Text('Catatan: ${nota['keterangan']}', style: kecil),
        ],
        if (s.teksPenutup.trim().isNotEmpty) ...[
          pw.SizedBox(height: 8),
          pw.Center(child: pw.Text(s.teksPenutup.trim(), style: tebal, textAlign: pw.TextAlign.center)),
        ],
        if (s.catatanBawah.trim().isNotEmpty) ...[
          pw.SizedBox(height: 4),
          pw.Center(child: pw.Text(s.catatanBawah.trim(), style: kecil, textAlign: pw.TextAlign.center)),
        ],
        pw.SizedBox(height: s.jarakBawah * PdfPageFormat.mm),
      ],
    ),
  ));
  return doc.save();
}

/// Struk pembayaran bon (dicetak di komputer kasir walau bon dibayar dari layar penjualan).
/// Data dari GET /kasir/cetak-bon: customer, tanggal_bon, total, jumlah, metode, sisa_hutang, karyawan, waktu, items.
Future<Uint8List> pdfBayarBon(Map<String, dynamic> d, Toko toko, SetelanNota s, {Uint8List? logo}) async {
  int n(String k) => (d[k] as num?)?.toInt() ?? 0;
  final items = (d['items'] as List? ?? const []).cast<Map<String, dynamic>>();
  final lunas = n('sisa_hutang') <= 0;
  final kecil = pw.TextStyle(fontSize: s.ukuranIsi - 1);
  final biasa = pw.TextStyle(fontSize: s.ukuranIsi);
  final tebal = pw.TextStyle(fontSize: s.ukuranIsi + 0.5, fontWeight: pw.FontWeight.bold);

  pw.Widget baris(String kiri, String kanan, {pw.TextStyle? style}) => pw.Row(children: [
        pw.Expanded(child: pw.Text(kiri, style: style ?? biasa)),
        pw.Text(kanan, style: style ?? biasa),
      ]);

  final doc = pw.Document();
  doc.addPage(pw.Page(
    pageFormat: s.format,
    build: (_) => pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        ..._kepalaToko(toko, s, logo, kecil),
        pw.Divider(thickness: 0.5),
        _spanduk(lunas ? 'PELUNASAN BON' : 'PEMBAYARAN BON', s),
        pw.SizedBox(height: 4),
        _barisInfo('${d['karyawan'] ?? ''}', waktu(d['waktu']), '${d['customer'] ?? 'Reguler'}', kecil, tebal),
        pw.Text('Bon tanggal ${tanggal(d['tanggal_bon'])}', style: kecil),
        pw.Divider(thickness: 0.5),
        for (final it in items)
          baris('${it['qty']} x ${it['nama']} ${it['merk']}'.trim(), angka((it['total'] as num).toInt()), style: kecil),
        if (items.isNotEmpty) pw.Divider(thickness: 0.5),
        baris('Total Bon', angka(n('total'))),
        if (n('dp') > 0) baris('DP', angka(n('dp'))),
        baris('Dibayar (${d['metode'] == 'transfer' ? 'Transfer' : 'Cash'})', angka(n('jumlah')), style: tebal),
        baris('Sisa Hutang', lunas ? 'LUNAS' : angka(n('sisa_hutang')), style: tebal),
        if (s.teksPenutup.trim().isNotEmpty) ...[
          pw.SizedBox(height: 8),
          pw.Center(child: pw.Text(s.teksPenutup.trim(), style: tebal, textAlign: pw.TextAlign.center)),
        ],
        pw.SizedBox(height: s.jarakBawah * PdfPageFormat.mm),
      ],
    ),
  ));
  return doc.save();
}

/// Cetak struk pembayaran bon di printer nota komputer ini.
Future<void> cetakBayarBon(Map<String, dynamic> d, Toko toko, {Uint8List? logo}) async {
  final s = await Perangkat.setelanNota();
  await _cetak(await pdfBayarBon(d, toko, s, logo: logo),
      nama: 'Bayar bon ${d['customer'] ?? ''}', format: s.format, printer: Perangkat.printerNota(), pakaiDefault: true);
}

/// Satu baris: akun penjualan (kiri) · waktu (tengah) · customer (kanan, tebal) — hemat kertas daripada 3 baris.
pw.Widget _barisInfo(String akun, String waktu, String customer, pw.TextStyle kecil, pw.TextStyle tebal) => pw.Row(
      crossAxisAlignment: pw.CrossAxisAlignment.end,
      children: [
        pw.Expanded(child: pw.Text(akun, style: kecil, maxLines: 1, overflow: pw.TextOverflow.clip)),
        pw.Text(waktu, style: kecil),
        pw.Expanded(
            child: pw.Text(customer,
                style: tebal, maxLines: 1, overflow: pw.TextOverflow.clip, textAlign: pw.TextAlign.right)),
      ],
    );

/// Logo, nama toko, alamat, dan telp di kepala nota/struk.
List<pw.Widget> _kepalaToko(Toko toko, SetelanNota s, Uint8List? logo, pw.TextStyle kecil) => [
      if (logo != null && s.tampilLogo)
        pw.Center(
            child: pw.Image(pw.MemoryImage(logo), height: s.tinggiLogo * PdfPageFormat.mm, fit: pw.BoxFit.contain)),
      pw.Center(
          child: pw.Text(toko.nama,
              textAlign: pw.TextAlign.center,
              style: pw.TextStyle(fontSize: s.ukuranJudul, fontWeight: pw.FontWeight.bold))),
      if (s.tampilAlamat && toko.alamat.isNotEmpty)
        pw.Center(child: pw.Text(toko.alamat, style: kecil, textAlign: pw.TextAlign.center)),
      if (s.tampilAlamat && toko.telp.isNotEmpty) pw.Center(child: pw.Text(toko.telp, style: kecil)),
    ];

/// Tulisan putih di kotak hitam selebar nota, supaya nota bon / struk bon langsung terlihat beda.
pw.Widget _spanduk(String teks, SetelanNota s) => pw.Container(
      color: PdfColors.black,
      padding: const pw.EdgeInsets.symmetric(vertical: 3),
      alignment: pw.Alignment.center,
      child: pw.Text(teks,
          style: pw.TextStyle(fontSize: s.ukuranIsi + 3, fontWeight: pw.FontWeight.bold, color: PdfColors.white)),
    );

/// Contoh nota untuk cetak tes & pratinjau setelan nota.
Map<String, dynamic> notaContoh() => {
      'no_nota': 'TES',
      'waktu': DateTime.now().toIso8601String(),
      'karyawan': 'Adit',
      'customer': 'Reguler',
      'metode': 'cash',
      'items': [
        {
          'nama': 'Kampas Rem Depan',
          'merk': 'Aspira',
          'barcode': 'KY4H4J8',
          'qty': 2,
          'harga_satuan': 75000,
          'total': 150000
        },
        {'nama': 'Busi', 'merk': 'NGK', 'barcode': 'BS1N2K3', 'qty': 1, 'harga_satuan': 25000, 'total': 25000},
      ],
      'subtotal': 175000,
      'total': 175000,
      'bayar': 200000,
      'kembalian': 25000,
    };

/// Cetak nota memakai setelan nota komputer ini (atau [setelan] untuk cetak tes sebelum disimpan).
Future<void> cetakNota(Map<String, dynamic> nota, Toko toko,
    {bool salinan = false, Uint8List? logo, SetelanNota? setelan}) async {
  final s = setelan ?? await Perangkat.setelanNota();
  final bytes = await pdfNota(nota, toko, s, salinan: salinan, logo: logo);
  // Salinan nota hanya dicetak satu kali; nota asli sebanyak setelan.
  for (var i = 0; i < (salinan ? 1 : s.salinan); i++) {
    await _cetak(bytes,
        nama: 'Nota ${nota['no_nota'] ?? ''}', format: s.format, printer: Perangkat.printerNota(), pakaiDefault: true);
  }
}

/// Tulisan kode di stiker diberi spasi supaya mudah dibaca: bagian nota (produk+mobil+merk) lalu 4 karakter
/// sales+acak, mis. "KY4H4J88J57" → "KY4H4J8 8J57". Garis barcode tetap memakai kode tanpa spasi.
String barcodeTerbaca(String kode) => kode.length >= 8 && !kode.contains(' ')
    ? '${kode.substring(0, kode.length - 4)} ${kode.substring(kode.length - 4)}'
    : kode;

/// Bagian isi stiker yang bisa disusun ulang (Setting Print → Print Barcode, PDF hal. 60).
const isiStiker = {
  'nama': 'Nama produk',
  'kode': 'Kode barcode (tulisan)',
  'barcode': 'Garis barcode',
  'mobil': 'Nama mobil',
};

/// Susunan bawaan (PDF hal. 54): nama produk, kode barcode, barcode, nama mobil.
const susunanStikerBawaan = ['nama', 'kode', 'barcode', 'mobil'];

/// Susunan dari data tersimpan: hanya bagian yang dikenal, tanpa dobel; garis barcode wajib ada (ditambahkan di
/// posisi bawaannya kalau hilang). Data lama tanpa susunan → bawaan.
List<String> bacaSusunanStiker(Object? v) {
  if (v is! List) return susunanStikerBawaan;
  final out = <String>[];
  for (final x in v) {
    if (x is String && isiStiker.containsKey(x) && !out.contains(x)) out.add(x);
  }
  if (!out.contains('barcode')) out.insert(out.length.clamp(0, 2), 'barcode');
  return List.unmodifiable(out);
}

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

  /// Putaran isi stiker searah jarum jam: 0, 90, 180, atau 270 derajat.
  /// 90/270: tulisan memanjang mengikuti sisi tinggi stiker. 180: stiker keluar terbalik.
  final int putaran;

  /// Urutan bagian isi stiker dari atas ke bawah; bagian yang tidak ada di daftar tidak dicetak.
  final List<String> susunan;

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
    this.putaran = 0,
    this.susunan = susunanStikerBawaan,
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
      // Setingan lama menyimpan 'putar' (true = 180°).
      putaran: switch ((j['putaran'] as num?)?.round() ?? (j['putar'] == true ? 180 : 0)) {
        90 => 90,
        180 => 180,
        270 => 270,
        _ => 0,
      },
      susunan: bacaSusunanStiker(j['susunan']),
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
        'putaran': putaran,
        'susunan': susunan,
      };

  /// Salinan dengan sebagian nilai diganti; nilai dibatasi ke rentang wajar lewat fromJson.
  KalibrasiLabel salin(Map<String, dynamic> ubah) => KalibrasiLabel.fromJson({...toJson(), ...ubah});

  /// Lebar satu baris gulungan: semua stiker yang berjajar + jarak di antaranya.
  double get lebarBaris => lebar * kolom + jarakKolom * (kolom - 1);

  PdfPageFormat get format => PdfPageFormat(lebarBaris * PdfPageFormat.mm, tinggi * PdfPageFormat.mm, marginAll: 0);
}

/// PDF stiker barcode sesuai setingan: satu halaman = satu baris gulungan berisi [KalibrasiLabel.kolom] stiker.
/// Urutan isi mengikuti [KalibrasiLabel.susunan] (bawaan PDF hal. 54: nama produk, kode barcode, barcode,
/// nama mobil). Merk dan no rak tidak dicetak.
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
  // 90/270: isi disusun di kotak tinggi x lebar lalu diputar, jadi lebar isinya mengikuti tinggi stiker.
  final miring = k.putaran == 90 || k.putaran == 270;
  final lebarKotak = miring ? k.tinggi : k.lebar;
  final tinggiKotak = miring ? k.lebar : k.tinggi;
  final lebarIsi = (lebarKotak - 2 * k.tepi).clamp(5, 200) * mm;
  // Ruang isi sebenarnya (pt) setelah tepi + geser, dipakai untuk mengukur apakah tulisan muat.
  final lebarTeks = lebarKotak * mm - padding.left - padding.right;
  final tinggiIsi = tinggiKotak * mm - padding.top - padding.bottom;
  final ukurDok = PdfDocument();
  final hurufBiasa = PdfFont.helvetica(ukurDok);
  final hurufTebal = PdfFont.helveticaBold(ukurDok);

  // Nama produk & mobil boleh 2 baris (rata tengah) kalau kepanjangan; bagian lain tetap 1 baris.
  pw.Widget teks(String s, double ukuran, {bool tebal = false, double spasi = 0, int baris = 1}) => pw.Text(s,
      maxLines: baris,
      textAlign: pw.TextAlign.center,
      overflow: pw.TextOverflow.clip,
      style: pw.TextStyle(fontSize: ukuran, fontWeight: tebal ? pw.FontWeight.bold : null, letterSpacing: spasi));

  final ukuranCache = Map<LabelBarcode, Map<String, double>>.identity();
  Map<String, double> ukuran(LabelBarcode l) => ukuranCache[l] ??= ukuranMuat(
        [
          for (final e in k.susunan)
            switch (e) {
              'nama' => BagianStiker.teks('nama', l.nama, hurufTebal, k.ukuranNama, baris: 2),
              'kode' => BagianStiker.teks('kode', barcodeTerbaca(l.barcode), hurufTebal, k.ukuranKode, spasi: 0.5),
              'mobil' when l.mobil.isNotEmpty =>
                BagianStiker.teks('mobil', l.mobil, hurufBiasa, k.ukuranMobil, baris: 2),
              'barcode' =>
                BagianStiker.barcode(k.tinggiBarcode > 0 ? k.tinggiBarcode * mm : math.max(5 * mm, tinggiIsi * 0.3)),
              _ => null,
            },
        ].whereType<BagianStiker>().toList(),
        lebar: lebarTeks,
        tinggi: tinggiIsi,
      );

  pw.Widget isi(LabelBarcode l) {
    final otomatis = k.tinggiBarcode <= 0;
    final pas = ukuran(l);
    final garis = pw.BarcodeWidget(
      barcode: pw.Barcode.code128(),
      data: l.barcode,
      drawText: false,
      width: lebarIsi * k.lebarBarcode / 100,
      height: otomatis ? null : k.tinggiBarcode * mm,
    );
    final bagian = <pw.Widget>[];
    for (final e in k.susunan) {
      final w = switch (e) {
        'nama' => teks(l.nama, pas['nama']!, tebal: true, baris: 2),
        'kode' => teks(barcodeTerbaca(l.barcode), pas['kode']!, tebal: true, spasi: 0.5 * pas['kode']! / k.ukuranKode),
        'barcode' => otomatis ? pw.Expanded(child: pw.Center(child: garis)) : garis,
        'mobil' => l.mobil.isEmpty ? null : teks(l.mobil, pas['mobil']!, baris: 2),
        _ => null,
      };
      if (w == null) continue;
      if (bagian.isNotEmpty) bagian.add(pw.SizedBox(height: 1));
      bagian.add(w);
    }
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.center,
      mainAxisAlignment: otomatis ? pw.MainAxisAlignment.start : pw.MainAxisAlignment.spaceEvenly,
      children: bagian,
    );
  }

  pw.Widget stiker(LabelBarcode? l) {
    pw.Widget w = l == null ? pw.SizedBox() : pw.Padding(padding: padding, child: isi(l));
    if (miring) {
      // unconstrained: rotateBox meneruskan batas ukuran stiker apa adanya (tidak ditukar), sehingga isi dulu
      // tersusun selebar stiker lalu diputar → tulisan keluar pinggir & bagian bawah hilang.
      w = pw.Transform.rotateBox(
        angle: k.putaran == 90 ? -3.141592653589793 / 2 : 3.141592653589793 / 2,
        unconstrained: true,
        child: pw.SizedBox(width: lebarKotak * mm, height: tinggiKotak * mm, child: w),
      );
    }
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
    if (k.putaran == 180) w = pw.Transform.rotateBox(angle: 3.141592653589793, child: w);
    doc.addPage(pw.Page(pageFormat: k.format, build: (_) => w));
  }
  return doc.save();
}

/// Satu bagian isi stiker untuk perhitungan muat: teks (bisa mengecil) atau barcode (tinggi tetap).
class BagianStiker {
  final String kunci;
  final String isi;
  final PdfFont? huruf;
  final double ukuran;
  final int baris;
  final double spasi;

  /// Tinggi barcode (pt); hanya untuk bagian barcode.
  final double tinggi;

  const BagianStiker.teks(this.kunci, this.isi, PdfFont this.huruf, this.ukuran, {this.baris = 1, this.spasi = 0})
      : tinggi = 0;

  const BagianStiker.barcode(this.tinggi)
      : kunci = 'barcode',
        isi = '',
        huruf = null,
        ukuran = 0,
        baris = 1,
        spasi = 0;
}

/// Ukuran huruf terkecil yang masih dipakai saat tulisan dikecilkan otomatis.
const ukuranHurufMin = 3.0;

/// Tinggi (pt) teks [s] bila dipecah per kata selebar [lebar] pt, atau null kalau tidak muat [baris] baris
/// (butuh baris lebih banyak, atau ada satu kata yang lebih lebar dari stiker sehingga terpotong).
/// Meniru cara paket pdf memecah baris: kata pindah ke baris baru kalau melewati lebar.
double? tinggiTeks(String s, PdfFont huruf, double ukuran, double lebar, {int baris = 1, double spasi = 0}) {
  final batas = lebar + 0.00001;
  try {
    final jarakKata = huruf.stringMetrics(' ').advanceWidth * ukuran;
    var x = 0.0;
    var jumlahBaris = 1;
    for (final kata in s.split(RegExp(r'\s'))) {
      if (kata.isEmpty) {
        x += jarakKata + spasi;
        continue;
      }
      final m = huruf.stringMetrics(kata, letterSpacing: spasi / ukuran) * ukuran;
      if (m.width > batas) return null;
      if (x > 0 && x + m.width > batas) {
        if (++jumlahBaris > baris) return null;
        x = 0;
      }
      x += m.advanceWidth + jarakKata + spasi;
    }
    return jumlahBaris * (huruf.ascent - huruf.descent) * ukuran;
  } catch (_) {
    // Huruf di luar Latin-1 tidak bisa diukur; anggap muat di ukuran yang diminta.
    return baris * (huruf.ascent - huruf.descent) * ukuran;
  }
}

/// Ukuran huruf tiap bagian teks supaya semua isi stiker muat (tulisan otomatis mengecil kalau tidak cukup).
/// Langkah 1: tiap teks dikecilkan seperlunya sampai muat selebar stiker (nama & mobil maks. 2 baris).
/// Langkah 2: kalau total tinggi masih melebihi stiker, semua teks dikecilkan bersama sampai muat, sehingga
/// bagian bawah (mis. nama mobil) tidak hilang. Ukuran yang muat tidak diubah. Hasil: kunci → ukuran (pt).
Map<String, double> ukuranMuat(List<BagianStiker> bagian, {required double lebar, required double tinggi}) {
  const langkah = 0.04;
  // Ukuran terbesar ≤ ukuran × [faktor] yang muat lebar; null kalau sampai ukuran minimum pun tidak muat.
  (double, double) pas(BagianStiker b, double faktor) {
    for (var f = faktor;; f -= langkah) {
      final u = math.max(b.ukuran * f, math.min(b.ukuran, ukuranHurufMin));
      final t = tinggiTeks(b.isi, b.huruf!, u, lebar, baris: b.baris, spasi: b.spasi * u / b.ukuran);
      if (t != null) return (u, t);
      if (u <= ukuranHurufMin || u <= b.ukuran * langkah) {
        return (u, b.baris * (b.huruf!.ascent - b.huruf!.descent) * u);
      }
    }
  }

  final jarak = math.max(0, bagian.length - 1) * 1.0; // SizedBox(height: 1) di antara bagian.
  var hasil = <String, double>{};
  for (var faktor = 1.0; faktor > 0; faktor -= langkah) {
    hasil = {};
    var total = jarak;
    for (final b in bagian) {
      if (b.huruf == null) {
        total += b.tinggi;
        continue;
      }
      final (u, t) = pas(b, faktor);
      hasil[b.kunci] = u;
      total += t;
    }
    if (total <= tinggi + 0.00001) break;
    // Semua teks sudah di ukuran minimum: tidak bisa lebih kecil lagi.
    if (bagian.every((b) => b.huruf == null || (hasil[b.kunci] ?? 0) <= math.min(b.ukuran, ukuranHurufMin))) break;
  }
  return hasil;
}

/// Contoh stiker untuk cetak tes dan pratinjau kalibrasi.
const labelContoh = LabelBarcode(
  nama: 'Kampas Rem Depan',
  merk: 'Aspira',
  mobil: 'SGR 10, AVZ',
  barcode: 'KY4H4J88J57',
  jumlah: 1,
);

/// Cetak stiker barcode memakai setingan aktif komputer ini. Hasil seperti [_cetak]; null juga kalau tidak ada
/// stiker yang perlu dicetak.
Future<String?> cetakLabel(List<LabelBarcode> labels) async {
  if (labels.every((l) => l.jumlah <= 0)) return null;
  final k = await Perangkat.kalibrasiLabel();
  return _cetak(await pdfLabel(labels, k),
      nama: 'Label barcode', format: k.format, printer: Perangkat.printerLabel(), kertasDriver: true);
}

/// Cetak satu baris stiker tes (bingkai di tepi tiap stiker) untuk mengecek setingan.
Future<void> cetakTesLabel(KalibrasiLabel k) async {
  await _cetak(await pdfLabel(const [labelContoh], k, tes: true),
      nama: 'Tes label barcode', format: k.format, printer: Perangkat.printerLabel(), kertasDriver: true);
}

/// Daftar nama printer Windows untuk dipilih.
Future<List<String>> daftarPrinter() async => [for (final p in await Printing.listPrinters()) p.name];
