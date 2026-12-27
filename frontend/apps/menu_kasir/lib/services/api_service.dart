import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class ApiException implements Exception {
  final String message;
  final int? status;

  /// Request belum sampai ke server (gagal tersambung): aman dikirim ulang ke server lain.
  final bool belumSampai;

  ApiException(this.message, [this.status, bool? belumSampai]) : belumSampai = belumSampai ?? false;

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

  /// Panel yang dibutuhkan untuk membuka aplikasi ini (sama dengan BolehAplikasi di server):
  /// Kasir & Penjualan butuh panelnya sendiri; Menu Admin butuh minimal satu panel lain.
  bool bolehPanel(Iterable<String> panel) => switch (this) {
        Aplikasi.kasir => panel.contains('kasir'),
        Aplikasi.penjualan => panel.contains('penjualan'),
        Aplikasi.admin => panel.any((p) => p != 'kasir' && p != 'penjualan'),
      };
}

class ApiService {
  /// Diisi di main() tiap aplikasi sebelum runApp.
  static Aplikasi aplikasi = Aplikasi.admin;

  /// Token disimpan per aplikasi supaya login admin di satu komputer tidak terbawa ke aplikasi lain.
  static String get tokenKey => 'auth_token_${aplikasi.name}';
  static String get _tokenCadanganKey => 'auth_token_cadangan_${aplikasi.name}';
  static const String _serverKey = 'server';
  static const String _cadanganKey = 'server_cadangan';

  /// Server online (VPS). Dipakai kalau komputer ini belum pernah memilih server lain di layar login.
  static const String serverBawaan = 'https://rakapos.my.id';

  /// Server di komputer ini sendiri (instalasi Admin + Server di toko).
  static const String serverLokal = '127.0.0.1:8080';

  /// Alamat server: IP:port di LAN (mis. 192.168.1.10:8080, memakai http), atau alamat lengkap
  /// server internet/VPS (mis. https://pos.domain.com). Tanpa skema dianggap http.
  static String server = serverBawaan;
  static String get baseUrl => '${akar(server)}/api/v1';

  /// Server cadangan saat internet mati: server lokal di komputer kasir toko ini (mis. 192.168.1.20:8080).
  /// null = belum diatur (tidak ada mode offline).
  static String? cadangan;
  static bool get adaCadangan => (cadangan ?? '').trim().isNotEmpty;

  /// true = sedang memakai server cadangan (MODE OFFLINE). Dipantau bar atas ketiga aplikasi.
  static final ValueNotifier<bool> offline = ValueNotifier(false);

  /// Sedang offline tapi server online sudah tersambung lagi: perlu login ulang untuk kembali online
  /// (login terakhir dilakukan saat offline, jadi belum punya token server online).
  static final ValueNotifier<bool> perluLoginUlang = ValueNotifier(false);

  static String akar(String alamat) {
    var a = alamat.trim();
    while (a.endsWith('/')) {
      a = a.substring(0, a.length - 1);
    }
    return a.startsWith('http://') || a.startsWith('https://') ? a : 'http://$a';
  }

  static const _storageStatic = FlutterSecureStorage();

  /// Toko terakhir yang dibuka aplikasi ini di komputer ini (dipakai lagi saat login berikutnya).
  static String get _tokoKey => 'toko_terakhir_${aplikasi.name}';
  static Future<String?> tokoTerakhir() => _storageStatic.read(key: _tokoKey);
  static Future<void> simpanTokoTerakhir(String? id) =>
      id == null ? _storageStatic.delete(key: _tokoKey) : _storageStatic.write(key: _tokoKey, value: id);

  /// Dipanggil sebelum jendela aplikasi tampil, jadi tidak boleh melempar error atau menunggu selamanya:
  /// kalau berkas setelan di komputer ini rusak (mis. listrik mati saat menulis), aplikasi dulu berjalan tanpa
  /// jendela ("diklik tidak terbuka"). Sekarang tetap terbuka memakai alamat server bawaan.
  static Future<void> muatServer() async {
    server = await _bacaAman(_serverKey) ?? serverBawaan;
    cadangan = await _bacaAman(_cadanganKey);
  }

  static Future<String?> _bacaAman(String key) async {
    // Berkas rusak dihapus oleh plugin saat pembacaan pertama gagal, jadi percobaan kedua biasanya berhasil.
    for (var i = 0; i < 2; i++) {
      try {
        return await _storageStatic.read(key: key).timeout(const Duration(seconds: 5));
      } catch (e) {
        debugPrint('Gagal membaca setelan $key: $e');
      }
    }
    return null;
  }

  static Future<void> simpanServer(String alamat) async {
    server = alamat;
    await _storageStatic.write(key: _serverKey, value: alamat);
  }

  /// Simpan alamat server cadangan (null / kosong = matikan mode offline di komputer ini).
  static Future<void> simpanCadangan(String? alamat) async {
    final a = (alamat ?? '').trim();
    cadangan = a.isEmpty ? null : a;
    if (cadangan == null) {
      await _storageStatic.delete(key: _cadanganKey);
      await _storageStatic.delete(key: _tokenCadanganKey);
      _tokenCadangan = null;
      _setOffline(false);
    } else {
      await _storageStatic.write(key: _cadanganKey, value: a);
    }
  }

  /// Cek apakah server RAKA POS menjawab di alamat itu.
  static Future<bool> cekServer(String alamat) async {
    try {
      final res =
          await Dio(BaseOptions(connectTimeout: const Duration(seconds: 3), receiveTimeout: const Duration(seconds: 3)))
              .get('${akar(alamat)}/health');
      return res.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  /// Cek server cadangan: harus server lokal RAKA POS (MODE=lokal). Mengembalikan nama toko & sinkron terakhir.
  static Future<Map<String, dynamic>?> cekCadangan(String alamat) async {
    try {
      final res =
          await Dio(BaseOptions(connectTimeout: const Duration(seconds: 3), receiveTimeout: const Duration(seconds: 3)))
              .get('${akar(alamat)}/api/v1/lokal/status');
      final d = (res.data as Map<String, dynamic>)['data'] as Map<String, dynamic>;
      return d['mode'] == 'lokal' ? d : null;
    } catch (_) {
      return null;
    }
  }

  // ---------------------------------------------------------------- mode offline

  static Timer? _cekOnline;

  static void _setOffline(bool v) {
    if (offline.value == v) return;
    offline.value = v;
    _cekOnline?.cancel();
    _cekOnline = null;
    if (!v) {
      perluLoginUlang.value = false;
      return;
    }
    // Selama offline: cek server online tiap 15 detik, kembali otomatis kalau sudah tersambung.
    _cekOnline = Timer.periodic(const Duration(seconds: 15), (_) async {
      if (!await cekServer(server)) return;
      if (_token == null) {
        perluLoginUlang.value = true;
        return;
      }
      _setOffline(false);
    });
  }

  final _storage = const FlutterSecureStorage();
  late final Dio _dio;

  /// "NAMA-KOMPUTER - Aplikasi", dikirim di setiap request (header X-Perangkat).
  /// Header HTTP hanya boleh berisi ASCII: karakter lain (mis. "·" atau huruf beraksen di nama komputer)
  /// membuat SEMUA request gagal, jadi dibuang.
  static final String perangkat = buatPerangkat(() {
    try {
      return Platform.localHostname;
    } catch (_) {
      return '';
    }
  }(), aplikasi.label);

  @visibleForTesting
  static String buatPerangkat(String namaKomputer, String app) {
    final nama = namaKomputer.replaceAll(RegExp(r'[^ -~]'), '').trim();
    return '${nama.isEmpty ? 'Komputer' : nama} - $app';
  }

  ApiService() {
    _dio = Dio(BaseOptions(
      baseUrl: baseUrl,
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 20),
      contentType: 'application/json',
    ));
    _dio.interceptors.add(InterceptorsWrapper(
      onRequest: (options, handler) async {
        // Nama komputer & aplikasi untuk Riwayat Perubahan (siapa mengubah dari komputer mana).
        options.headers['X-Perangkat'] = perangkat;
        final keCadangan = options.extra['cadangan'] == true;
        options.baseUrl = keCadangan ? '${akar(cadangan!)}/api/v1' : baseUrl;
        final token = keCadangan ? await _bacaTokenCadangan() : await getToken();
        if (token != null) options.headers['Authorization'] = 'Bearer $token';
        handler.next(options);
      },
    ));
  }

  Future<dynamic> get(String path, {Map<String, dynamic>? query}) =>
      _send((o) => _dio.get(path, queryParameters: _clean(query), options: o));

  /// [batasWaktu]: lama menunggu jawaban server untuk request berat (mis. import ratusan baris); default 20 detik.
  Future<dynamic> post(String path, [Object? body, Duration? batasWaktu]) => _send(
      (o) => _dio.post(path, data: body, options: batasWaktu == null ? o : o.copyWith(receiveTimeout: batasWaktu)));

  Future<dynamic> put(String path, [Object? body]) => _send((o) => _dio.put(path, data: body, options: o));

  Future<dynamic> delete(String path, [Object? body]) => _send((o) => _dio.delete(path, data: body, options: o));

  /// Login ke satu toko (storeId kosong = toko asal akun). Respons memuat semua toko yang boleh dibuka.
  /// Kalau server online tidak terjangkau dan server cadangan diatur, login ke server cadangan (MODE OFFLINE).
  /// Saat online, aplikasi sekaligus login ke server cadangan supaya bisa pindah otomatis bila internet mati.
  Future<LoginResponse> login(String username, String password, {String? storeId}) async {
    Map<String, dynamic> body(String? toko) => {
          'username': username,
          'password': password,
          'aplikasi': aplikasi.name,
          if (toko != null) 'store_id': toko,
        };
    try {
      final data = await _sendKe(false, (o) => _dio.post('/auth/login', data: body(storeId), options: o));
      final resp = LoginResponse.fromJson(data as Map<String, dynamic>);
      await _simpanToken(resp.token);
      _setOffline(false);
      if (adaCadangan) _loginCadangan(body(resp.storeId));
      return resp;
    } on ApiException catch (e) {
      if (!e.belumSampai || !adaCadangan) rethrow;
      final data = await _sendKe(true, (o) => _dio.post('/auth/login', data: body(storeId), options: o));
      final resp = LoginResponse.fromJson(data as Map<String, dynamic>);
      await _simpanTokenCadangan(resp.token);
      _setOffline(true);
      return resp;
    }
  }

  /// Login di belakang layar ke server cadangan (gagal = diam saja; mode offline belum siap di komputer ini).
  Future<void> _loginCadangan(Map<String, dynamic> body) async {
    try {
      final data = await _sendKe(true, (o) => _dio.post('/auth/login', data: body, options: o));
      await _simpanTokenCadangan((data as Map<String, dynamic>)['token'] as String);
    } catch (_) {}
  }

  /// Pindah toko tanpa login ulang: server mengecek akses lalu memberi token baru untuk toko itu.
  Future<LoginResponse> gantiToko(String storeId) async {
    final data = await post('/auth/toko', {'store_id': storeId, 'aplikasi': aplikasi.name});
    final resp = LoginResponse.fromJson(data as Map<String, dynamic>);
    offline.value ? await _simpanTokenCadangan(resp.token) : await _simpanToken(resp.token);
    return resp;
  }

  /// Semua toko yang boleh dibuka akun ini (semua aplikasi), dengan panelnya.
  Future<List<TokoAkses>> daftarToko() async {
    final data = await get('/auth/toko') as List;
    return [for (final t in data) TokoAkses.fromJson(t as Map<String, dynamic>)];
  }

  /// Ada sesi tersimpan? Kalau hanya ada token server cadangan (login terakhir saat offline), langsung MODE OFFLINE.
  Future<bool> adaSesi() async {
    if ((await getToken() ?? '').isNotEmpty) return true;
    if (adaCadangan && (await _bacaTokenCadangan() ?? '').isNotEmpty) {
      _setOffline(true);
      return true;
    }
    return false;
  }

  Future<UserResponse> getMe() async {
    final data = await get('/auth/me');
    return UserResponse.fromJson(data as Map<String, dynamic>);
  }

  Future<void> logout() async {
    _token = null;
    _tokenDimuat = true;
    _tokenCadangan = null;
    _tokenCadanganDimuat = true;
    _setOffline(false);
    await _storage.delete(key: tokenKey);
    await _storage.delete(key: _tokenCadanganKey);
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
  static String? _tokenCadangan;
  static bool _tokenCadanganDimuat = false;

  Future<String?> getToken() async {
    if (!_tokenDimuat) {
      _token = await _storage.read(key: tokenKey);
      _tokenDimuat = true;
    }
    return _token;
  }

  Future<String?> _bacaTokenCadangan() async {
    if (!_tokenCadanganDimuat) {
      _tokenCadangan = await _storage.read(key: _tokenCadanganKey);
      _tokenCadanganDimuat = true;
    }
    return _tokenCadangan;
  }

  /// Baca ulang token dari penyimpanan (dipakai Layar Pelanggan: proses terpisah yang berbagi token dengan
  /// aplikasi Penjualan). true kalau token berubah, mis. karena komputer penjualan pindah toko.
  Future<bool> bacaUlangToken() async {
    final baru = await _storage.read(key: tokenKey);
    final berubah = baru != _token;
    _token = baru;
    _tokenDimuat = true;
    _tokenCadangan = await _storage.read(key: _tokenCadanganKey);
    _tokenCadanganDimuat = true;
    return berubah;
  }

  Future<void> _simpanToken(String token) async {
    _token = token;
    _tokenDimuat = true;
    await _storage.write(key: tokenKey, value: token);
  }

  Future<void> _simpanTokenCadangan(String token) async {
    _tokenCadangan = token;
    _tokenCadanganDimuat = true;
    await _storage.write(key: _tokenCadanganKey, value: token);
  }

  Map<String, dynamic>? _clean(Map<String, dynamic>? q) {
    if (q == null) return null;
    return {
      for (final e in q.entries)
        if (e.value != null && e.value.toString().isNotEmpty) e.key: e.value,
    };
  }

  /// Kirim ke server online; kalau server online tidak terjangkau (request belum sampai) dan server cadangan
  /// siap, kirim ulang ke server cadangan dan masuk MODE OFFLINE. Request yang mungkin sudah sampai ke server
  /// online (koneksi putus saat menunggu jawaban) TIDAK diulang supaya transaksi tidak dobel.
  Future<dynamic> _send(Future<Response<dynamic>> Function(Options o) call) async {
    final keCadangan = offline.value && adaCadangan;
    try {
      return await _sendKe(keCadangan, call);
    } on ApiException catch (e) {
      if (!e.belumSampai) rethrow;
      if (!keCadangan && adaCadangan && await _bacaTokenCadangan() != null) {
        _setOffline(true);
        return _sendKe(true, call);
      }
      if (keCadangan && _token != null && await cekServer(server)) {
        // Server cadangan mati tapi internet sudah kembali: pakai server online lagi.
        _setOffline(false);
        return _sendKe(false, call);
      }
      rethrow;
    }
  }

  Future<dynamic> _sendKe(bool keCadangan, Future<Response<dynamic>> Function(Options o) call) async {
    try {
      final res = await call(Options(extra: {'cadangan': keCadangan}));
      final body = res.data;
      return body is Map<String, dynamic> ? body['data'] : null;
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      final body = e.response?.data;
      if (body is Map && body['error'] is String) {
        throw ApiException(body['error'] as String, status);
      }
      final alamat = keCadangan ? 'cadangan ${cadangan ?? ''}' : server;
      // Belum sampai = aman dikirim ulang ke server lain: gagal tersambung, atau koneksi lama (keep-alive) yang
      // ternyata sudah putus. Untuk GET selalu aman; POST/PUT yang mungkin sudah sampai tidak diulang.
      final belumSampai = e.type == DioExceptionType.connectionError ||
          e.type == DioExceptionType.connectionTimeout ||
          (e.type == DioExceptionType.unknown && (e.error is SocketException || e.requestOptions.method == 'GET'));
      if (belumSampai) {
        throw ApiException(
            'Tidak bisa terhubung ke server $alamat. Pastikan server RAKA POS menyala dan alamatnya benar.',
            null,
            true);
      }
      if (e.type == DioExceptionType.receiveTimeout || e.type == DioExceptionType.sendTimeout) {
        throw ApiException('Koneksi ke server $alamat terputus saat menunggu jawaban. Cek dulu apakah data '
            'sudah tersimpan sebelum mengulang.');
      }
      throw ApiException('Terjadi kesalahan (${status ?? '-'})', status);
    }
  }
}

/// Toko yang boleh dibuka akun, dengan panelnya di toko itu.
class TokoAkses {
  final String id;
  final String kode;
  final String nama;
  final String tipe; // pusat | cabang
  final String kelompokId;
  final String kelompokNama;
  final String peran; // admin | kasir | penjualan | khusus | pemilik
  final List<String> panel;

  /// false: toko nonaktif (hanya muncul untuk pemilik, yang tetap bisa membukanya).
  final bool aktif;

  const TokoAkses({
    required this.id,
    required this.kode,
    required this.nama,
    required this.tipe,
    required this.kelompokId,
    required this.kelompokNama,
    required this.peran,
    required this.panel,
    this.aktif = true,
  });

  bool get pusat => tipe == 'pusat';

  factory TokoAkses.fromJson(Map<String, dynamic> j) => TokoAkses(
        id: j['id'] as String,
        kode: j['kode'] as String? ?? '',
        nama: j['nama'] as String? ?? '',
        tipe: j['tipe'] as String? ?? 'pusat',
        kelompokId: j['kelompok_id'] as String? ?? '',
        kelompokNama: j['kelompok_nama'] as String? ?? '',
        peran: j['peran'] as String? ?? '',
        panel: [for (final p in (j['panel'] as List? ?? const [])) p as String],
        aktif: j['aktif'] as bool? ?? true,
      );
}

class LoginResponse {
  final String token;
  final String userId;
  final String username;
  final String storeId;
  final int expiresAt;

  /// Toko yang boleh dibuka di aplikasi ini.
  final List<TokoAkses> toko;

  LoginResponse({
    required this.token,
    required this.userId,
    required this.username,
    required this.storeId,
    required this.expiresAt,
    this.toko = const [],
  });

  factory LoginResponse.fromJson(Map<String, dynamic> json) => LoginResponse(
        token: json['token'] as String,
        userId: json['user_id'] as String,
        username: json['username'] as String,
        storeId: json['store_id'] as String,
        expiresAt: json['expires_at'] as int,
        toko: [for (final t in (json['toko'] as List? ?? const [])) TokoAkses.fromJson(t as Map<String, dynamic>)],
      );
}

class UserResponse {
  final String id;
  final String username;
  final String nama;

  /// Toko yang sedang dibuka (bukan toko asal akun).
  final String storeId;
  final String tokoNama;
  final String tipeToko;
  final String role;
  final bool pemilik;

  /// Panel akun di toko yang sedang dibuka (pemilik: semua).
  final Set<String> panel;

  UserResponse({
    required this.id,
    required this.username,
    required this.nama,
    required this.storeId,
    required this.role,
    this.tokoNama = '',
    this.tipeToko = 'pusat',
    this.pemilik = false,
    this.panel = const {},
  });

  bool punya(String p) => pemilik || panel.contains(p);

  /// Label peran di bar atas / sidebar.
  String get labelPeran {
    if (pemilik) return 'Pemilik';
    if (role.isEmpty) return '';
    return role[0].toUpperCase() + role.substring(1);
  }

  factory UserResponse.fromJson(Map<String, dynamic> json) => UserResponse(
        id: json['id'] as String,
        username: json['username'] as String,
        nama: json['nama'] as String? ?? json['username'] as String,
        storeId: json['store_id'] as String,
        role: json['role'] as String? ?? '',
        tokoNama: json['toko_nama'] as String? ?? '',
        tipeToko: json['tipe_toko'] as String? ?? 'pusat',
        pemilik: json['pemilik'] as bool? ?? false,
        panel: {for (final p in (json['panel'] as List? ?? const [])) p as String},
      );
}
