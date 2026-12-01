import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class ApiException implements Exception {
  final String message;
  final int? status;

  ApiException(this.message, [this.status]);

  @override
  String toString() => message;
}

/// Tiga aplikasi (installer) memakai kode yang sama; masing-masing login dengan perannya sendiri.
enum Aplikasi {
  admin('Admin', 'Menu Utama'),
  kasir('Kasir', 'Komputer Kasir'),
  penjualan('Penjualan', 'Komputer Penjualan');

  final String label;
  final String subjudul;
  const Aplikasi(this.label, this.subjudul);

  /// Admin boleh membuka ketiga aplikasi; kasir & penjualan hanya aplikasinya sendiri (dicek juga di server).
  bool boleh(String role) => role == 'admin' || role == name;
}

class ApiService {
  /// Diisi di main() tiap aplikasi sebelum runApp.
  static Aplikasi aplikasi = Aplikasi.admin;

  /// Token disimpan per aplikasi supaya login admin di satu komputer tidak terbawa ke aplikasi lain.
  static String get tokenKey => 'auth_token_${aplikasi.name}';
  static const String _serverKey = 'server';
  /// Server online (VPS). Dipakai kalau komputer ini belum pernah memilih server lain di layar login.
  static const String serverBawaan = 'https://rakapos.my.id';

  /// Server di komputer ini sendiri (instalasi Admin + Server di toko).
  static const String serverLokal = '127.0.0.1:8080';

  /// Alamat server: IP:port di LAN (mis. 192.168.1.10:8080, memakai http), atau alamat lengkap
  /// server internet/VPS (mis. https://pos.domain.com). Tanpa skema dianggap http.
  static String server = serverBawaan;
  static String get baseUrl => '${akar(server)}/api/v1';

  static String akar(String alamat) {
    var a = alamat.trim();
    while (a.endsWith('/')) {
      a = a.substring(0, a.length - 1);
    }
    return a.startsWith('http://') || a.startsWith('https://') ? a : 'http://$a';
  }

  static const _storageStatic = FlutterSecureStorage();

  static Future<void> muatServer() async {
    server = await _storageStatic.read(key: _serverKey) ?? serverBawaan;
  }

  static Future<void> simpanServer(String alamat) async {
    server = alamat;
    await _storageStatic.write(key: _serverKey, value: alamat);
  }

  /// Cek apakah server RAKA POS menjawab di alamat itu.
  static Future<bool> cekServer(String alamat) async {
    try {
      final res = await Dio(BaseOptions(connectTimeout: const Duration(seconds: 3), receiveTimeout: const Duration(seconds: 3)))
          .get('${akar(alamat)}/health');
      return res.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  final _storage = const FlutterSecureStorage();
  late final Dio _dio;

  ApiService() {
    _dio = Dio(BaseOptions(
      baseUrl: baseUrl,
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 20),
      contentType: 'application/json',
    ));
    _dio.interceptors.add(InterceptorsWrapper(
      onRequest: (options, handler) async {
        options.baseUrl = baseUrl;
        final token = await getToken();
        if (token != null) options.headers['Authorization'] = 'Bearer $token';
        handler.next(options);
      },
    ));
  }

  Future<dynamic> get(String path, {Map<String, dynamic>? query}) =>
      _send(() => _dio.get(path, queryParameters: _clean(query)));

  Future<dynamic> post(String path, [Object? body]) => _send(() => _dio.post(path, data: body));

  Future<dynamic> put(String path, [Object? body]) => _send(() => _dio.put(path, data: body));

  Future<dynamic> delete(String path) => _send(() => _dio.delete(path));

  Future<LoginResponse> login(String username, String password) async {
    final data = await post('/auth/login', {'username': username, 'password': password, 'aplikasi': aplikasi.name});
    final resp = LoginResponse.fromJson(data as Map<String, dynamic>);
    await _simpanToken(resp.token);
    return resp;
  }

  Future<UserResponse> getMe() async {
    final data = await get('/auth/me');
    return UserResponse.fromJson(data as Map<String, dynamic>);
  }

  Future<void> logout() async {
    _token = null;
    _tokenDimuat = true;
    await _storage.delete(key: tokenKey);
  }

  /// Ganti password sendiri. Server mencabut semua sesi lama akun ini dan memberi token baru untuk perangkat ini.
  Future<void> gantiPassword(String lama, String baru) async {
    final data = await put('/auth/password', {'lama': lama, 'baru': baru});
    final token = (data as Map<String, dynamic>?)?['token'] as String?;
    if (token != null && token.isNotEmpty) await _simpanToken(token);
  }

  // Token disimpan di memori setelah dibaca sekali: membaca secure storage Windows (DPAPI + file) di setiap
  // request memperlambat semua layar, apalagi polling Kasir/Layar Pelanggan tiap 1-2 detik.
  static String? _token;
  static bool _tokenDimuat = false;

  Future<String?> getToken() async {
    if (!_tokenDimuat) {
      _token = await _storage.read(key: tokenKey);
      _tokenDimuat = true;
    }
    return _token;
  }

  Future<void> _simpanToken(String token) async {
    _token = token;
    _tokenDimuat = true;
    await _storage.write(key: tokenKey, value: token);
  }

  Map<String, dynamic>? _clean(Map<String, dynamic>? q) {
    if (q == null) return null;
    return {
      for (final e in q.entries)
        if (e.value != null && e.value.toString().isNotEmpty) e.key: e.value,
    };
  }

  Future<dynamic> _send(Future<Response<dynamic>> Function() call) async {
    try {
      final res = await call();
      final body = res.data;
      return body is Map<String, dynamic> ? body['data'] : null;
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      final body = e.response?.data;
      if (body is Map && body['error'] is String) {
        throw ApiException(body['error'] as String, status);
      }
      if (e.type == DioExceptionType.connectionError ||
          e.type == DioExceptionType.connectionTimeout ||
          e.type == DioExceptionType.receiveTimeout) {
        throw ApiException('Tidak bisa terhubung ke server $server. Pastikan server RAKA POS menyala dan alamatnya benar.');
      }
      throw ApiException('Terjadi kesalahan (${status ?? '-'})', status);
    }
  }
}

class LoginResponse {
  final String token;
  final String userId;
  final String username;
  final String storeId;
  final int expiresAt;

  LoginResponse({
    required this.token,
    required this.userId,
    required this.username,
    required this.storeId,
    required this.expiresAt,
  });

  factory LoginResponse.fromJson(Map<String, dynamic> json) => LoginResponse(
        token: json['token'] as String,
        userId: json['user_id'] as String,
        username: json['username'] as String,
        storeId: json['store_id'] as String,
        expiresAt: json['expires_at'] as int,
      );
}

class UserResponse {
  final String id;
  final String username;
  final String nama;
  final String storeId;
  final String role;

  UserResponse({
    required this.id,
    required this.username,
    required this.nama,
    required this.storeId,
    required this.role,
  });

  factory UserResponse.fromJson(Map<String, dynamic> json) => UserResponse(
        id: json['id'] as String,
        username: json['username'] as String,
        nama: json['nama'] as String? ?? json['username'] as String,
        storeId: json['store_id'] as String,
        role: json['role'] as String? ?? '',
      );
}
