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

  /// Mode gelap layar penjualan (per komputer).
  static Future<bool> modeGelap() async => await _storage.read(key: 'mode_gelap') == '1';
  static Future<void> setModeGelap(bool gelap) => _storage.write(key: 'mode_gelap', value: gelap ? '1' : '0');

  static Future<String?> printerLabel() => _storage.read(key: 'printer_label');
  static Future<void> setPrinterLabel(String? nama) =>
      nama == null ? _storage.delete(key: 'printer_label') : _storage.write(key: 'printer_label', value: nama);

  /// Setingan stiker barcode komputer ini: daftar setingan bernama (mis. "5x4", "4x3") dan yang sedang dipakai.
  static Future<SetinganLabel> setinganLabel() async {
    final s = await _storage.read(key: 'setingan_label');
    if (s != null) {
      try {
        return SetinganLabel.fromJson(jsonDecode(s) as Map<String, dynamic>);
      } catch (_) {}
    }
    // Pindahan dari versi lama yang hanya punya satu kalibrasi.
    final lama = await _storage.read(key: 'kalibrasi_label');
    if (lama != null) {
      try {
        final k = KalibrasiLabel.fromJson(jsonDecode(lama) as Map<String, dynamic>);
        return SetinganLabel([
          k.salin({'nama': '${_cm(k.lebar)}x${_cm(k.tinggi)}'})
        ], 0);
      } catch (_) {}
    }
    return const SetinganLabel([KalibrasiLabel.bawaan], 0);
  }

  static Future<void> setSetinganLabel(SetinganLabel s) =>
      _storage.write(key: 'setingan_label', value: jsonEncode(s.toJson()));

  /// Setelan nota (lebar kertas, tulisan, logo, salinan, cetak otomatis) untuk printer nota komputer ini.
  static Future<SetelanNota> setelanNota() async {
    final s = await _storage.read(key: 'setelan_nota');
    if (s == null) return SetelanNota.bawaan;
    try {
      return SetelanNota.fromJson(jsonDecode(s) as Map<String, dynamic>);
    } catch (_) {
      return SetelanNota.bawaan;
    }
  }

  static Future<void> setSetelanNota(SetelanNota s) =>
      _storage.write(key: 'setelan_nota', value: jsonEncode(s.toJson()));

  /// Setingan stiker yang sedang dipakai untuk mencetak.
  static Future<KalibrasiLabel> kalibrasiLabel() async => (await setinganLabel()).aktif;

  static String _cm(double mm) {
    final cm = mm / 10;
    return cm == cm.roundToDouble() ? cm.toStringAsFixed(0) : cm.toStringAsFixed(1);
  }
}

/// Kumpulan setingan stiker bernama dan indeks yang sedang dipakai.
class SetinganLabel {
  final List<KalibrasiLabel> daftar;
  final int indeksAktif;

  const SetinganLabel(this.daftar, this.indeksAktif);

  KalibrasiLabel get aktif => daftar[indeksAktif.clamp(0, daftar.length - 1)];

  factory SetinganLabel.fromJson(Map<String, dynamic> j) {
    final daftar = [
      for (final e in (j['daftar'] as List? ?? const [])) KalibrasiLabel.fromJson(e as Map<String, dynamic>),
    ];
    if (daftar.isEmpty) daftar.add(KalibrasiLabel.bawaan);
    return SetinganLabel(daftar, ((j['aktif'] as num?)?.toInt() ?? 0).clamp(0, daftar.length - 1));
  }

  Map<String, dynamic> toJson() => {
        'aktif': indeksAktif,
        'daftar': [for (final k in daftar) k.toJson()],
      };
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
  ref.watch(tokoAktifProvider);
  final d = await ref.read(apiServiceProvider).get('/toko') as Map<String, dynamic>;
  return (d['jumlah_komputer'] as num?)?.toInt() ?? 4;
});

/// Identitas toko (nama, alamat, telp) untuk header aplikasi Kasir/Penjualan.
final tokoProvider = FutureProvider<Toko>((ref) async {
  ref.watch(tokoAktifProvider);
  final d = await ref.read(apiServiceProvider).get('/toko') as Map<String, dynamic>;
  return Toko.fromJson(d);
});
