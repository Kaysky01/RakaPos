import 'package:flutter_riverpod/flutter_riverpod.dart';

class ItemOrder {
  final String produkMerkId;
  final String nama;
  final String mobil;
  final String merk;
  final int qty;
  final int harga;

  const ItemOrder({
    required this.produkMerkId,
    required this.nama,
    required this.mobil,
    required this.merk,
    required this.qty,
    required this.harga,
  });

  int get total => qty * harga;

  ItemOrder copyWith({int? qty, int? harga}) => ItemOrder(
      produkMerkId: produkMerkId,
      nama: nama,
      mobil: mobil,
      merk: merk,
      qty: qty ?? this.qty,
      harga: harga ?? this.harga);
}

/// Keranjang orderan per sales (PDF hal. 33-34), bertahan selama aplikasi terbuka.
final keranjangOrderProvider =
    StateNotifierProvider<KeranjangOrderNotifier, Map<String, List<ItemOrder>>>((ref) => KeranjangOrderNotifier());

class KeranjangOrderNotifier extends StateNotifier<Map<String, List<ItemOrder>>> {
  KeranjangOrderNotifier() : super(const {});

  void simpan(String salesId, ItemOrder item) {
    final list = [...?state[salesId]];
    final i = list.indexWhere((x) => x.produkMerkId == item.produkMerkId);
    i >= 0 ? list[i] = item : list.add(item);
    state = {...state, salesId: list};
  }

  void hapus(String salesId, String produkMerkId) {
    final list = [...?state[salesId]]..removeWhere((x) => x.produkMerkId == produkMerkId);
    state = {...state, salesId: list};
  }

  void kosongkan(String salesId) => state = {...state}..remove(salesId);
}
