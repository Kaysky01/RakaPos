import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../services/api_service.dart';

final apiServiceProvider = Provider((ref) => ApiService());

final authProvider = StateNotifierProvider<AuthNotifier, AuthState>((ref) {
  final apiService = ref.watch(apiServiceProvider);
  return AuthNotifier(apiService);
});

class AuthState {
  final bool isLoggedIn;
  final UserResponse? user;
  final String? error;
  final bool isLoading;
  final bool isCheckingLogin;

  AuthState({
    this.isLoggedIn = false,
    this.user,
    this.error,
    this.isLoading = false,
    this.isCheckingLogin = true,
  });

  AuthState copyWith({
    bool? isLoggedIn,
    UserResponse? user,
    String? error,
    bool? isLoading,
    bool? isCheckingLogin,
  }) {
    return AuthState(
      isLoggedIn: isLoggedIn ?? this.isLoggedIn,
      user: user ?? this.user,
      error: error,
      isLoading: isLoading ?? this.isLoading,
      isCheckingLogin: isCheckingLogin ?? this.isCheckingLogin,
    );
  }
}

class AuthNotifier extends StateNotifier<AuthState> {
  final ApiService _apiService;

  AuthNotifier(this._apiService) : super(AuthState()) {
    // Check login status on init
    _checkInitialLoginStatus();
  }

  Future<void> _checkInitialLoginStatus() async {
    try {
      final token = await _apiService.getToken();
      if (token != null && token.isNotEmpty) {
        try {
          final user = await _apiService.getMe();
          if (!ApiService.aplikasi.boleh(user.role)) throw ApiException('peran tidak sesuai');
          state = state.copyWith(
            isLoggedIn: true,
            user: user,
            error: null,
            isCheckingLogin: false,
          );
        } catch (e) {
          // Token exists but getMe failed - clear token
          await _apiService.logout();
          state = state.copyWith(
            isLoggedIn: false,
            user: null,
            error: null,
            isCheckingLogin: false,
          );
        }
      } else {
        state = state.copyWith(
          isLoggedIn: false,
          user: null,
          error: null,
          isCheckingLogin: false,
        );
      }
    } catch (e) {
      state = state.copyWith(
        isLoggedIn: false,
        user: null,
        error: null,
        isCheckingLogin: false,
      );
    }
  }

  Future<bool> login(String username, String password) async {
    state = state.copyWith(isLoading: true, error: null);

    try {
      await _apiService.login(username, password);
      final user = await _apiService.getMe();

      state = state.copyWith(
        isLoggedIn: true,
        user: user,
        isLoading: false,
        error: null,
        isCheckingLogin: false,
      );

      return true;
    } catch (e) {
      final errorMsg = e.toString();
      state = state.copyWith(
        isLoading: false,
        error: errorMsg,
        isCheckingLogin: false,
      );
      return false;
    }
  }

  Future<void> logout() async {
    await _apiService.logout();
    state = AuthState(isCheckingLogin: false);
  }
}

