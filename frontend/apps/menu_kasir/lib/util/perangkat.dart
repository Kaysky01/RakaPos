import 'dart:convert';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../providers/auth_provider.dart';
import 'cetak.dart';

/// Pengaturan yang melekat pada komputer ini (bukan akun): nomor terminal penjualan dan printer.
class Perangkat {
  static const _storage = FlutterSecureStorage();

  static Future<String> terminal() async => await _storage.read(key: 'terminal') ?? '1';
  static Future<void> setTerminal(String t) => _storage.write(key: 'terminal', value: t);

  static Future<String?> printerNota() => _storage.read(key: 'printer_nota');
  static Future<void> setPrinterNota(String? nama) =>
      nama == null ? _storage.delete(key: 'printer_nota') : _storage.write(key: 'printer_nota', value: nama);

  static Future<double> zoom() async => double.tryParse(await _storage.read(key: 'zoom') ?? '') ?? 1;
  static Future<void> setZoom(double z) => _storage.write(key: 'zoom', value: '$z');

  static Future<String?> printerLabel() => _storage.read(key: 'printer_label');
  static Future<void> setPrinterLabel(String? nama) =>
      nama == null ? _storage.delete(key: 'printer_label') : _storage.write(key: 'printer_label', value: nama);

  /// Kalibrasi stiker barcode (ukuran, geser posisi, tulisan) untuk printer barcode komputer ini.
  static Future<KalibrasiLabel> kalibrasiLabel() async {
    final s = await _storage.read(key: 'kalibrasi_label');
    if (s == null) return KalibrasiLabel.bawaan;
    try {
      return KalibrasiLabel.fromJson(jsonDecode(s) as Map<String, dynamic>);
    } catch (_) {
      return KalibrasiLabel.bawaan;
    }
  }

  static Future<void> setKalibrasiLabel(KalibrasiLabel k) =>
      _storage.write(key: 'kalibrasi_label', value: jsonEncode(k.toJson()));
}

final terminalProvider = StateNotifierProvider<TerminalNotifier, String>((ref) => TerminalNotifier());

class TerminalNotifier extends StateNotifier<String> {
  TerminalNotifier() : super('1') {
    Perangkat.terminal().then((t) => state = t);
  }

  Future<void> set(String t) async {
    state = t;
    await Perangkat.setTerminal(t);
  }
}

final _rng = Random.secure();

/// Kunci acak untuk mencegah nota dobel saat kirim ulang.
String kunciUnik() => List.generate(16, (_) => _rng.nextInt(256).toRadixString(16).padLeft(2, '0')).join();

/// Jumlah komputer penjualan yang diatur owner di layar Kasir (disimpan di server per toko).
final jumlahKomputerProvider = FutureProvider<int>((ref) async {
  final d = await ref.read(apiServiceProvider).get('/toko') as Map<String, dynamic>;
  return (d['jumlah_komputer'] as num?)?.toInt() ?? 4;
});
/// Identitas toko (nama, alamat, telp) untuk header aplikasi Kasir/Penjualan.
final tokoProvider = FutureProvider<Toko>((ref) async {
  final d = await ref.read(apiServiceProvider).get('/toko') as Map<String, dynamic>;
  return Toko.fromJson(d);
});
