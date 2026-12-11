import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:printing/printing.dart';
import 'package:win32/win32.dart';

import 'perangkat.dart';

/// Laci uang kasir (PDF hal. 5: "Jika diklik Enter otomatis laci kasir terbuka").
///
/// Laci tersambung ke printer nota (kabel RJ11 di belakang printer). Printer termal membuka laci saat menerima
/// perintah ESC/POS `ESC p m t1 t2`; perintah ini dikirim mentah (RAW) lewat antrian printer Windows, jadi
/// berjalan dengan driver printer apa pun tanpa mencetak kertas.
List<int> perintahLaci(int pin) => [0x1B, 0x70, pin == 1 ? 1 : 0, 0x19, 0xFA];

/// Kirim perintah buka laci ke printer nota komputer ini. Melempar error kalau printer belum dipilih
/// atau Windows menolak (printer mati / offline).
/// [pin] mengganti colokan dari setelan tersimpan (dipakai tombol tes sebelum disimpan).
Future<void> bukaLaci({int? pin}) async {
  if (!Platform.isWindows) return;
  // Sama dengan cetak nota: kalau printer nota belum dipilih, dipakai printer default Windows.
  var printer = await Perangkat.printerNota();
  if (printer == null || printer.isEmpty) {
    final daftar = await Printing.listPrinters();
    printer = daftar.where((p) => p.isDefault).firstOrNull?.name;
  }
  if (printer == null) throw 'Printer nota belum dipilih (Setting Print). Laci terhubung ke printer nota.';
  final s = await Perangkat.setelanNota();
  kirimRaw(printer, perintahLaci(pin ?? s.pinLaci));
}

/// Kirim byte mentah ke printer [printer] lewat spooler Windows (datatype RAW).
void kirimRaw(String printer, List<int> data) {
  final nama = printer.toNativeUtf16();
  final hPrinter = calloc<IntPtr>();
  final doc = calloc<DOC_INFO_1>();
  final namaDok = 'RAKA POS - Laci'.toNativeUtf16();
  final tipe = 'RAW'.toNativeUtf16();
  final buf = calloc<Uint8>(data.length);
  final ditulis = calloc<Uint32>();
  try {
    if (OpenPrinter(nama, hPrinter, nullptr) == 0) throw 'Printer "$printer" tidak bisa dibuka';
    final h = hPrinter.value;
    try {
      doc.ref
        ..pDocName = namaDok
        ..pOutputFile = nullptr
        ..pDatatype = tipe;
      if (StartDocPrinter(h, 1, doc) == 0) throw 'Printer "$printer" menolak perintah buka laci';
      try {
        StartPagePrinter(h);
        for (var i = 0; i < data.length; i++) {
          buf[i] = data[i];
        }
        WritePrinter(h, buf, data.length, ditulis);
        EndPagePrinter(h);
      } finally {
        EndDocPrinter(h);
      }
    } finally {
      ClosePrinter(h);
    }
  } finally {
    calloc.free(nama);
    calloc.free(hPrinter);
    calloc.free(doc);
    calloc.free(namaDok);
    calloc.free(tipe);
    calloc.free(buf);
    calloc.free(ditulis);
  }
}
