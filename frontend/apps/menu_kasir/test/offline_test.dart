import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:menu_kasir/services/api_service.dart';

/// Server HTTP tiruan: mencatat path & token setiap request, menjawab {"data": {...}}.
class _ServerTiruan {
  late final HttpServer http;
  final permintaan = <String>[];

  Future<void> mulai(String nama) async {
    http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    http.listen((req) async {
      permintaan.add('${req.method} ${req.uri.path} ${req.headers.value('authorization')}');
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode({
        'data': req.uri.path.endsWith('/health') ? {} : {'dari': nama}
      }));
      await req.response.close();
    });
  }

  String get alamat => '127.0.0.1:${http.port}';
}

/// Port yang pasti menolak koneksi (server online mati / internet putus).
Future<String> _portMati() async {
  final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = s.port;
  await s.close();
  return '127.0.0.1:$port';
}

void main() {
  // Tanpa TestWidgetsFlutterBinding: binding itu memalsukan semua HTTP, sedangkan tes ini butuh koneksi sungguhan
  // ke server tiruan. Penyimpanan token memakai mock FlutterSecureStorage (tidak butuh binding).

  test('server online mati: pindah ke server cadangan dengan token cadangan, lalu kembali online', () async {
    ApiService.aplikasi = Aplikasi.kasir;
    FlutterSecureStorage.setMockInitialValues({
      'auth_token_kasir': 'token-online',
      'auth_token_cadangan_kasir': 'token-lokal',
    });
    final cadangan = _ServerTiruan();
    await cadangan.mulai('lokal');
    addTearDown(() => cadangan.http.close(force: true));
    ApiService.server = await _portMati();
    ApiService.cadangan = cadangan.alamat;
    ApiService.offline.value = false;
    final api = ApiService();
    await api.bacaUlangToken();

    // Request pertama gagal tersambung ke online -> diulang ke cadangan, MODE OFFLINE.
    final d = await api.get('/auth/me') as Map<String, dynamic>;
    expect(d['dari'], 'lokal');
    expect(ApiService.offline.value, isTrue);
    expect(cadangan.permintaan.single, 'GET /api/v1/auth/me Bearer token-lokal');

    // Selama offline langsung ke cadangan.
    await api.post('/pengeluaran', {'jumlah': 1});
    expect(cadangan.permintaan.last, 'POST /api/v1/pengeluaran Bearer token-lokal');

    // Cadangan mati tapi online sudah kembali -> pakai online lagi dengan token online.
    final online = _ServerTiruan();
    await online.mulai('online');
    addTearDown(() => online.http.close(force: true));
    ApiService.server = online.alamat;
    await cadangan.http.close(force: true);
    final d2 = await api.get('/auth/me') as Map<String, dynamic>;
    expect(d2['dari'], 'online');
    expect(ApiService.offline.value, isFalse);
    expect(online.permintaan.last, 'GET /api/v1/auth/me Bearer token-online');
  }, timeout: const Timeout(Duration(seconds: 60)));

  test('tanpa server cadangan: error koneksi biasa, tidak masuk mode offline', () async {
    ApiService.aplikasi = Aplikasi.penjualan;
    FlutterSecureStorage.setMockInitialValues({'auth_token_penjualan': 'token-online'});
    ApiService.server = await _portMati();
    ApiService.cadangan = null;
    ApiService.offline.value = false;
    final api = ApiService();
    await api.bacaUlangToken();
    await expectLater(
        api.get('/auth/me'), throwsA(isA<ApiException>().having((e) => e.belumSampai, 'belumSampai', isTrue)));
    expect(ApiService.offline.value, isFalse);
  }, timeout: const Timeout(Duration(seconds: 60)));

  test('header X-Perangkat hanya ASCII (karakter lain membuat semua request gagal)', () {
    expect(ApiService.buatPerangkat('KaiSky', 'Kasir'), 'KaiSky - Kasir');
    expect(ApiService.buatPerangkat('Kómputér·1', 'Penjualan'), 'Kmputr1 - Penjualan');
    expect(ApiService.buatPerangkat('', 'Admin'), 'Komputer - Admin');
  });
}
