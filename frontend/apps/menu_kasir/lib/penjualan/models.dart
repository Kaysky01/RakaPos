class ItemJual {
  final String produkMerkId;
  final String nama;
  final String barcode;

  /// Bagian barcode yang boleh dilihat customer (tanpa kode sales & acak).
  final String barcodeNota;
  final String merk;
  final String mobil;
  final int stok;
  final int hargaPasaran;
  final String? hargaPasaranTanggal;
  final String? modalKode;
  final String? modalTanggal;
  final int hargaBengkel;
  final String? rak;
  final String? note;

  /// Harga per mobil (mobil, harga) sebagai acuan harga jual selain harga pasaran.
  final List<(String, int)> hargaMobil;

  /// Harga pasaran tambahan bernama (nama, harga), mis. Bengkel / Grosir / Oper toko.
  final List<(String, int)> hargaLain;

  const ItemJual({
    required this.produkMerkId,
    required this.nama,
    required this.barcode,
    this.barcodeNota = '',
    required this.merk,
    required this.mobil,
    required this.stok,
    required this.hargaPasaran,
    this.hargaPasaranTanggal,
    this.modalKode,
    this.modalTanggal,
    this.hargaBengkel = 0,
    this.rak,
    this.note,
    this.hargaMobil = const [],
    this.hargaLain = const [],
  });

  factory ItemJual.fromJson(Map<String, dynamic> j) => ItemJual(
        produkMerkId: j['produk_merk_id'] as String,
        nama: j['nama'] as String? ?? '',
        barcode: j['barcode'] as String? ?? '',
        barcodeNota: j['barcode_nota'] as String? ?? j['barcode'] as String? ?? '',
        merk: j['merk'] as String? ?? '',
        mobil: j['mobil'] as String? ?? '',
        stok: (j['stok'] as num?)?.toInt() ?? 0,
        hargaPasaran: (j['harga_pasaran'] as num?)?.toInt() ?? 0,
        hargaPasaranTanggal: j['harga_pasaran_tanggal'] as String?,
        modalKode: j['modal_kode'] as String?,
        modalTanggal: j['modal_tanggal'] as String?,
        hargaBengkel: (j['harga_bengkel'] as num?)?.toInt() ?? 0,
        rak: j['rak'] as String?,
        note: j['note'] as String?,
        hargaMobil: [
          for (final h in (j['harga_mobil'] as List? ?? const []).cast<Map<String, dynamic>>())
            (h['mobil'] as String? ?? '', (h['harga'] as num?)?.toInt() ?? 0),
        ],
        hargaLain: [
          for (final h in (j['harga_lain'] as List? ?? const []).cast<Map<String, dynamic>>())
            (h['nama'] as String? ?? '', (h['harga'] as num?)?.toInt() ?? 0),
        ],
      );

  /// Harga tambahan untuk ditampilkan; server lama (tanpa harga_lain) → harga bengkel saja.
  List<(String, int)> get hargaTambahan =>
      hargaLain.isNotEmpty ? hargaLain : [if (hargaBengkel > 0) ('Bengkel', hargaBengkel)];
}

class Customer {
  final String id;
  final String nama;
  final String noMember;
  final String? alamat;
  final String? telp;
  final String? catatan;

  /// umum / bengkel / toko.
  final String kategori;

  const Customer({
    required this.id,
    required this.nama,
    required this.noMember,
    this.alamat,
    this.telp,
    this.catatan,
    this.kategori = 'umum',
  });

  factory Customer.fromJson(Map<String, dynamic> j) => Customer(
        id: j['id'] as String,
        nama: j['nama'] as String? ?? '',
        noMember: j['no_member'] as String? ?? '',
        alamat: j['alamat'] as String?,
        telp: j['telp'] as String?,
        catatan: j['catatan'] as String?,
        kategori: j['kategori'] as String? ?? 'umum',
      );
}

class Jasa {
  final String keterangan;
  final int nominal;

  const Jasa(this.keterangan, this.nominal);
}

enum Metode { cash, transfer, bon }

extension MetodeLabel on Metode {
  String get label => switch (this) {
        Metode.cash => 'Cash',
        Metode.transfer => 'Transfer',
        Metode.bon => 'Bon',
      };
}

class BarisKeranjang {
  final int uid;
  final ItemJual item;
  final int qty;
  final int harga;

  const BarisKeranjang({required this.uid, required this.item, required this.qty, required this.harga});

  int get total => qty * harga;

  BarisKeranjang copyWith({int? qty, int? harga}) =>
      BarisKeranjang(uid: uid, item: item, qty: qty ?? this.qty, harga: harga ?? this.harga);
}

class Keranjang {
  final int no;
  final List<BarisKeranjang> baris;
  final Customer? customer;
  final Metode metode;
  final int bonHari;
  final List<Jasa> jasa;
  final int uang;
  final String keterangan;

  const Keranjang({
    required this.no,
    this.baris = const [],
    this.customer,
    this.metode = Metode.cash,
    this.bonHari = 30,
    this.jasa = const [],
    this.uang = 0,
    this.keterangan = '',
  });

  int get subtotal => baris.fold(0, (s, b) => s + b.total);
  int get totalJasa => jasa.fold(0, (s, j) => s + j.nominal);
  int get total => subtotal + totalJasa;

  Keranjang copyWith({
    List<BarisKeranjang>? baris,
    Customer? customer,
    bool hapusCustomer = false,
    Metode? metode,
    int? bonHari,
    List<Jasa>? jasa,
    int? uang,
    String? keterangan,
  }) =>
      Keranjang(
        no: no,
        baris: baris ?? this.baris,
        customer: hapusCustomer ? null : customer ?? this.customer,
        metode: metode ?? this.metode,
        bonHari: bonHari ?? this.bonHari,
        jasa: jasa ?? this.jasa,
        uang: uang ?? this.uang,
        keterangan: keterangan ?? this.keterangan,
      );
}

/// Label kategori customer: umum → Umum, bengkel → Bengkel, toko → Toko.
String labelKategoriCustomer(String? k) => switch (k) {
      'bengkel' => 'Bengkel',
      'toko' => 'Toko',
      _ => 'Umum',
    };
