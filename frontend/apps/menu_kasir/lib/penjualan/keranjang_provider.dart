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
  /// jumlah = Pcs yang ditambahkan (popup jumlah per barcode), bawaan 1.
  String? tambahItem(ItemJual item, {int jumlah = 1}) {
    final k = state.sekarang;
    // Barang sama dengan barcode identik lain: satu baris, barcode yang dipilih disatukan (GM7A7A3M5J4, M5H7).
    final idx = k.baris.indexWhere((b) => b.item.produkMerkId == item.produkMerkId);
    if (idx >= 0) {
      final b = k.baris[idx];
      final baru = item;
      item = b.item.gabung(item);
      if (b.qty + jumlah > item.stok) return 'Stok ${item.nama} ${item.merk} hanya ${item.stok}';
      // Pcs per barcode ikut dicatat selama semua barang di baris ini dipilih per barcode.
      var perBarcode = <String, int>{};
      if (item.barcodeDipilih.isNotEmpty && baru.barcodeDipilih.length == 1) {
        perBarcode = {...b.qtyBarcode};
        if (perBarcode.isEmpty && b.item.barcodeDipilih.length == 1) perBarcode[b.item.barcodeDipilih.first] = b.qty;
        final bc = baru.barcodeDipilih.first;
        perBarcode[bc] = (perBarcode[bc] ?? 0) + jumlah;
        final sisa = baru.batch.where((x) => x.$1 == bc).firstOrNull?.$2;
        if (sisa != null && perBarcode[bc]! > sisa) return 'Stok ${item.nama} ${item.merk} barcode $bc hanya $sisa';
      }
      final baris = [...k.baris];
      baris[idx] = BarisKeranjang(uid: b.uid, item: item, qty: b.qty + jumlah, harga: b.harga, qtyBarcode: perBarcode);
      _ubah((k) => k.copyWith(baris: baris));
      return null;
    }
    if (item.stok <= 0) return 'Stok ${item.nama} ${item.merk} habis';
    if (jumlah > item.stok) return 'Stok ${item.nama} ${item.merk} hanya ${item.stok}';
    final perBarcode = item.barcodeDipilih.length == 1 ? {item.barcodeDipilih.first: jumlah} : <String, int>{};
    _ubah((k) => k.copyWith(baris: [
          ...k.baris,
          BarisKeranjang(uid: ++_uid, item: item, qty: jumlah, harga: 0, qtyBarcode: perBarcode),
        ]));
    return null;
  }

  void ubahQty(int uid, int qty) =>
      _ubahBaris(uid, (b) => b.copyWith(qty: qty, qtyBarcode: BarisKeranjang.sesuaikanQty(b.qtyBarcode, qty)));

  void ubahHarga(int uid, int harga) => _ubahBaris(uid, (b) => b.copyWith(harga: harga));

  /// Total Harga diketik: harga satuan = total ÷ pcs (dibulatkan), totalnya tetap persis seperti diketik.
  void ubahTotal(int uid, int total) => _ubahBaris(uid, (b) {
        if (b.qty <= 0) return b;
        return b.copyWith(harga: (total / b.qty).round(), totalDiketik: total);
      });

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

  /// Pcs / harga satuan jasa diubah langsung di baris keranjang.
  /// total: Total jasa diketik (harga = total ÷ pcs dibulatkan, total tetap seperti diketik).
  void ubahJasa(int i, {int? qty, int? harga, int? total}) => _ubah((k) {
        if (i < 0 || i >= k.jasa.length) return k;
        final jasa = [...k.jasa];
        final j = jasa[i];
        if (total != null) {
          jasa[i] = Jasa(j.keterangan, (total / j.qty).round(), qty: j.qty, totalDiketik: total);
        } else {
          jasa[i] = Jasa(j.keterangan, harga ?? j.harga, qty: qty ?? j.qty);
        }
        return k.copyWith(jasa: jasa);
      });

  void hapusJasa(int i) => _ubah((k) => k.copyWith(jasa: [...k.jasa]..removeAt(i)));

  void setUang(int uang) => _ubah((k) => k.copyWith(uang: uang));
  void setDp(int dp) => _ubah((k) => k.copyWith(dp: dp));

  void setKeterangan(String s) => _ubah((k) => k.copyWith(keterangan: s));

  void selesai() => _ubah((k) => Keranjang(no: k.no));
}
