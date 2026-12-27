import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:menu_kasir/services/api_service.dart';

void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const channel = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  // Harus tes pertama: setMockInitialValues mengganti plugin secara permanen untuk berkas tes ini.
  test('berkas setelan rusak: aplikasi tetap terbuka memakai server bawaan', () async {
    var dibaca = 0;
    messenger.setMockMethodCallHandler(channel, (_) async {
      dibaca++;
      throw PlatformException(code: 'rusak');
    });
    ApiService.server = 'x';
    ApiService.cadangan = 'x';
    await ApiService.muatServer();
    expect(dibaca, greaterThan(0));
    expect(ApiService.server, ApiService.serverBawaan);
    expect(ApiService.cadangan, isNull);
  });

  test('setelan sehat tetap dibaca', () async {
    FlutterSecureStorage.setMockInitialValues({});
    await ApiService.simpanServer('10.0.0.5:8080');
    await ApiService.muatServer();
    expect(ApiService.server, '10.0.0.5:8080');
  });
}
