import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/auth_provider.dart';
import 'models.dart';

class KeranjangState {
  final List<Keranjang> tabs;
  final int aktif;
  final int nomorBerikut;

  const KeranjangState({required this.tabs, required this.aktif, required this.nomorBerikut});

  Keranjang get sekarang => tabs[aktif];
}

/// Keranjang dikosongkan saat pindah toko (barang & harga milik toko lain).
final keranjangProvider = StateNotifierProvider<KeranjangNotifier, KeranjangState>((ref) {
  ref.watch(tokoAktifProvider);
  return KeranjangNotifier();
});

class KeranjangNotifier extends StateNotifier<KeranjangState> {
  KeranjangNotifier() : super(const KeranjangState(tabs: [Keranjang(no: 1)], aktif: 0, nomorBerikut: 2));

  int _uid = 0;

  void _ubah(Keranjang Function(Keranjang k) f) {
    final tabs = [...state.tabs];
    tabs[state.aktif] = f(tabs[state.aktif]);
    state = KeranjangState(tabs: tabs, aktif: state.aktif, nomorBerikut: state.nomorBerikut);
  }

  void tambahTab() {
    state = KeranjangState(
      tabs: [...state.tabs, Keranjang(no: state.nomorBerikut)],
      aktif: state.tabs.length,
      nomorBerikut: state.nomorBerikut + 1,
    );
  }

  void pilihTab(int i) {
    state = KeranjangState(tabs: state.tabs, aktif: i, nomorBerikut: state.nomorBerikut);
  }

  void tutupTab(int i) {
    if (state.tabs.length == 1) {
      state = KeranjangState(tabs: [Keranjang(no: state.tabs.first.no)], aktif: 0, nomorBerikut: state.nomorBerikut);
      return;
    }
    final tabs = [...state.tabs]..removeAt(i);
    var aktif = state.aktif;
    if (i < aktif || aktif >= tabs.length) aktif = aktif - 1;
    state = KeranjangState(tabs: tabs, aktif: aktif.clamp(0, tabs.length - 1), nomorBerikut: state.nomorBerikut);
  }

  /// Mengembalikan pesan kalau barang tidak bisa ditambah.
  String? tambahItem(ItemJual item) {
    final k = state.sekarang;
    final idx = k.baris.indexWhere((b) => b.item.produkMerkId == item.produkMerkId);
    if (idx >= 0) {
      final b = k.baris[idx];
      if (b.qty + 1 > item.stok) return 'Stok ${item.nama} ${item.merk} hanya ${item.stok}';
      final baris = [...k.baris];
      baris[idx] = BarisKeranjang(uid: b.uid, item: item, qty: b.qty + 1, harga: b.harga);
      _ubah((k) => k.copyWith(baris: baris));
      return null;
    }
    if (item.stok <= 0) return 'Stok ${item.nama} ${item.merk} habis';
    _ubah((k) => k.copyWith(baris: [...k.baris, BarisKeranjang(uid: ++_uid, item: item, qty: 1, harga: 0)]));
    return null;
  }

  void ubahQty(int uid, int qty) => _ubahBaris(uid, (b) => b.copyWith(qty: qty));

  void ubahHarga(int uid, int harga) => _ubahBaris(uid, (b) => b.copyWith(harga: harga));

  void hapusBaris(int uid) => _ubah((k) => k.copyWith(baris: k.baris.where((b) => b.uid != uid).toList()));

  void _ubahBaris(int uid, BarisKeranjang Function(BarisKeranjang b) f) =>
      _ubah((k) => k.copyWith(baris: [for (final b in k.baris) b.uid == uid ? f(b) : b]));

  void hapusSemuaBarang() => _ubah((k) => k.copyWith(baris: const [], jasa: const []));

  void setCustomer(Customer? c) => _ubah((k) {
        final metode = c == null && k.metode == Metode.bon ? Metode.cash : k.metode;
        return c == null ? k.copyWith(hapusCustomer: true, metode: metode) : k.copyWith(customer: c);
      });

  void setMetode(Metode m) => _ubah((k) => k.copyWith(metode: m));

  void setBonHari(int hari) => _ubah((k) => k.copyWith(bonHari: hari));

  void tambahJasa(Jasa j) => _ubah((k) => k.copyWith(jasa: [...k.jasa, j]));

  void hapusJasa(int i) => _ubah((k) => k.copyWith(jasa: [...k.jasa]..removeAt(i)));

  void setUang(int uang) => _ubah((k) => k.copyWith(uang: uang));

  void setKeterangan(String s) => _ubah((k) => k.copyWith(keterangan: s));

  void selesai() => _ubah((k) => Keranjang(no: k.no));
}
