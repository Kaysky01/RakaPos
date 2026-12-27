import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../services/api_service.dart';

final apiServiceProvider = Provider((ref) => ApiService());

final authProvider = StateNotifierProvider<AuthNotifier, AuthState>((ref) {
  final apiService = ref.watch(apiServiceProvider);
  return AuthNotifier(apiService);
});

/// Id toko yang sedang dibuka. Provider data per toko (identitas toko, logo, keranjang, ...) memantau ini
/// supaya otomatis dimuat ulang saat pindah toko.
final tokoAktifProvider = Provider<String?>((ref) => ref.watch(authProvider.select((s) => s.user?.storeId)));

class AuthState {
  final bool isLoggedIn;
  final UserResponse? user;
  final String? error;
  final bool isLoading;
  final bool isCheckingLogin;

  /// Toko yang boleh dibuka di aplikasi ini (untuk pemilih toko di bar atas).
  final List<TokoAkses> daftarToko;

  /// Diisi setelah password benar kalau akun punya beberapa toko dan komputer ini belum pernah memilih:
  /// layar login menampilkan pilihan toko dulu.
  final List<TokoAkses>? pilihanToko;

  AuthState({
    this.isLoggedIn = false,
    this.user,
    this.error,
    this.isLoading = false,
    this.isCheckingLogin = true,
    this.daftarToko = const [],
    this.pilihanToko,
  });

  AuthState copyWith({
    bool? isLoggedIn,
    UserResponse? user,
    String? error,
    bool? isLoading,
    bool? isCheckingLogin,
    List<TokoAkses>? daftarToko,
    List<TokoAkses>? pilihanToko,
    bool hapusPilihan = false,
  }) {
    return AuthState(
      isLoggedIn: isLoggedIn ?? this.isLoggedIn,
      user: user ?? this.user,
      error: error,
      isLoading: isLoading ?? this.isLoading,
      isCheckingLogin: isCheckingLogin ?? this.isCheckingLogin,
      daftarToko: daftarToko ?? this.daftarToko,
      pilihanToko: hapusPilihan ? null : (pilihanToko ?? this.pilihanToko),
    );
  }
}

class AuthNotifier extends StateNotifier<AuthState> {
  final ApiService _apiService;

  AuthNotifier(this._apiService) : super(AuthState()) {
    _checkInitialLoginStatus();
  }

  Future<void> _checkInitialLoginStatus() async {
    try {
      if (!await _apiService.adaSesi()) {
        state = AuthState(isCheckingLogin: false);
        return;
      }
      final user = await _apiService.getMe();
      if (!ApiService.aplikasi.bolehPanel(user.panel)) throw ApiException('akses tidak sesuai');
      final daftar = await _daftarAplikasi();
      state = AuthState(isLoggedIn: true, user: user, isCheckingLogin: false, daftarToko: daftar);
    } catch (_) {
      // Token tidak berlaku / akses dicabut: kembali ke login (walau penyimpanan token di komputer ini error).
      try {
        await _apiService.logout();
      } catch (_) {}
      state = AuthState(isCheckingLogin: false);
    }
  }

  /// Toko yang boleh dibuka di aplikasi ini saja.
  Future<List<TokoAkses>> _daftarAplikasi() async =>
      (await _apiService.daftarToko()).where((t) => ApiService.aplikasi.bolehPanel(t.panel)).toList();

  Future<bool> login(String username, String password) async {
    state = state.copyWith(isLoading: true, error: null, hapusPilihan: true);
    try {
      final ingat = await ApiService.tokoTerakhir();
      LoginResponse r;
      try {
        r = await _apiService.login(username, password, storeId: ingat);
      } on ApiException catch (e) {
        // Toko yang diingat sudah tidak boleh dibuka (akses dicabut / toko nonaktif): masuk ke toko lain.
        if (ingat == null || e.status != 403) rethrow;
        await ApiService.simpanTokoTerakhir(null);
        r = await _apiService.login(username, password);
      }
      if (ingat == null && r.toko.length > 1) {
        state = state.copyWith(isLoading: false, pilihanToko: r.toko, isCheckingLogin: false);
        return true;
      }
      await _masuk(r);
      return true;
    } catch (e) {
      await _apiService.logout();
      state = state.copyWith(isLoading: false, error: e.toString(), isCheckingLogin: false, hapusPilihan: true);
      return false;
    }
  }

  /// Langkah pilih toko setelah login (akun dengan beberapa toko).
  Future<void> pilihToko(TokoAkses t) async {
    state = state.copyWith(isLoading: true, error: null);
    try {
      final r = await _apiService.gantiToko(t.id);
      await _masuk(r);
    } catch (e) {
      state = state.copyWith(isLoading: false, error: e.toString());
    }
  }

  Future<void> _masuk(LoginResponse r) async {
    await ApiService.simpanTokoTerakhir(r.storeId);
    final user = await _apiService.getMe();
    state = AuthState(isLoggedIn: true, user: user, isCheckingLogin: false, daftarToko: r.toko);
  }

  /// Pindah toko dari bar atas. Data per toko dimuat ulang lewat tokoAktifProvider.
  Future<void> gantiToko(String storeId) async {
    final r = await _apiService.gantiToko(storeId);
    await _masuk(r);
  }

  /// Muat ulang akun & daftar toko (mis. setelah pemilik menambah toko atau akses diubah).
  Future<void> segarkan() async {
    try {
      final user = await _apiService.getMe();
      final daftar = await _daftarAplikasi();
      state = state.copyWith(user: user, daftarToko: daftar);
    } catch (_) {}
  }

  Future<void> logout() async {
    await _apiService.logout();
    state = AuthState(isCheckingLogin: false);
  }
}
