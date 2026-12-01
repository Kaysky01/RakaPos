import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../util/perangkat.dart';

/// Mode Gelap / Terang layar penjualan, disimpan per komputer.
final modeGelapProvider = StateNotifierProvider<ModeGelapNotifier, bool>((ref) => ModeGelapNotifier());

class ModeGelapNotifier extends StateNotifier<bool> {
  ModeGelapNotifier() : super(false) {
    Perangkat.modeGelap().then((g) => state = g);
  }

  void ganti() {
    state = !state;
    Perangkat.setModeGelap(state);
  }
}
