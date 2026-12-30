import '../util/format.dart';

class ItemJual {
  final String produkMerkId;
  final String nama;
  final String barcode;

  /// Bagian barcode yang boleh dilihat customer (tanpa kode sales & acak).
  final String barcodeNota;
  final String merk;
  final String mobil;

  /// Nama mobil asli + tahun penuh (popup saat kotak nama dipilih panah); kosong = pakai [mobil].
  final String mobilLengkap;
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

  /// Batch (barcode, sisa) yang masih ada stoknya, urut FIFO; satu barang bisa punya beberapa barcode.
  final List<(String, int)> batch;

  /// Barcode batch yang dipilih (popup / hasil scan), bisa beberapa barcode identik dalam satu baris; kosong = FIFO.
  final List<String> barcodeDipilih;

  /// Kode modal & tanggal masuk asli per barcode, untuk popup modal.
  final Map<String, (String?, String?)> modalBarcode;

  /// Harga pasaran (umum, per mobil, lainnya) → kodenya dari Setting Kode.
  final Map<int, String> kodePasaran;

  List<String> get barcodeBatch => [for (final b in batch) b.$1];

  const ItemJual({
    required this.produkMerkId,
    required this.nama,
    required this.barcode,
    this.barcodeNota = '',
    required this.merk,
    required this.mobil,
    this.mobilLengkap = '',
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
    this.batch = const [],
    this.barcodeDipilih = const [],
    this.modalBarcode = const {},
    this.kodePasaran = const {},
  });

  /// Barang yang sama dengan barcode batch tertentu (kosong = FIFO semua batch):
  /// stok = jumlah sisa batch yang dipilih.
  ItemJual denganBarcode(List<String> pilih) {
    final stokPilih = pilih.isEmpty
        ? (batch.isEmpty ? stok : batch.fold(0, (s, b) => s + b.$2))
        : batch.where((b) => pilih.contains(b.$1)).fold(0, (s, b) => s + b.$2);
    return ItemJual(
      produkMerkId: produkMerkId,
      nama: nama,
      barcode: pilih.isEmpty ? (batch.isEmpty ? barcode : batch.first.$1) : pilih.first,
      barcodeNota: barcodeNota,
      merk: merk,
      mobil: mobil,
      mobilLengkap: mobilLengkap,
      stok: pilih.isNotEmpty && batch.isEmpty ? stok : stokPilih,
      hargaPasaran: hargaPasaran,
      hargaPasaranTanggal: hargaPasaranTanggal,
      modalKode: modalKode,
      modalTanggal: modalTanggal,
      hargaBengkel: hargaBengkel,
      rak: rak,
      note: note,
      hargaMobil: hargaMobil,
      hargaLain: hargaLain,
      batch: batch,
      barcodeDipilih: pilih,
      modalBarcode: modalBarcode,
      kodePasaran: kodePasaran,
    );
  }

  /// Barang sama yang ditambahkan lagi dengan barcode lain: digabung ke satu baris (barcode dipilih disatukan).
  /// Salah satunya FIFO (tanpa pilihan) → baris jadi FIFO.
  ItemJual gabung(ItemJual lain) {
    if (barcodeDipilih.isEmpty || lain.barcodeDipilih.isEmpty) return denganBarcode(const []);
    return denganBarcode([...barcodeDipilih, ...lain.barcodeDipilih.where((b) => !barcodeDipilih.contains(b))]);
  }

  factory ItemJual.fromJson(Map<String, dynamic> j) => ItemJual(
        produkMerkId: j['produk_merk_id'] as String,
        nama: j['nama'] as String? ?? '',
        barcode: j['barcode'] as String? ?? '',
        barcodeNota: j['barcode_nota'] as String? ?? j['barcode'] as String? ?? '',
        merk: j['merk'] as String? ?? '',
        mobil: j['mobil'] as String? ?? '',
        mobilLengkap: j['mobil_lengkap'] as String? ?? '',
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
        batch: [
          for (final b in (j['batch'] as List? ?? const []).cast<Map<String, dynamic>>())
            if ((b['barcode'] as String? ?? '').isNotEmpty) (b['barcode'] as String, (b['sisa'] as num?)?.toInt() ?? 0),
        ],
        barcodeDipilih: [if (j['batch_dipilih'] is String) j['batch_dipilih'] as String],
        modalBarcode: {
          for (final b in (j['batch'] as List? ?? const []).cast<Map<String, dynamic>>())
            if ((b['barcode'] as String? ?? '').isNotEmpty)
              b['barcode'] as String: (b['modal_kode'] as String?, b['tanggal'] as String?),
        },
        kodePasaran: {
          for (final (harga, kode) in [
            (j['harga_pasaran'], j['harga_pasaran_kode']),
            for (final h in [...?(j['harga_mobil'] as List?), ...?(j['harga_lain'] as List?)]) (h['harga'], h['kode']),
          ])
            if (harga is num && kode is String && kode.isNotEmpty) harga.toInt(): kode,
        },
      );

  /// Barcode untuk ditampilkan: barcode utama, lalu 4 kode belakang barcode batch lain yang identik
  /// (beda belakangnya saja), dipisah koma. Mis. GM7A7A3M5J4, M5Q2, M5H7.
  String get barcodeGabung => [for (final b in _barcodeTampil) b.$2].join(', ');

  /// (barcode lengkap, teks tampil): barcode utama lengkap, barcode identik lain cukup 4 kode belakang.
  List<(String, String)> get _barcodeTampil {
    // Barcode utama: 4 kode belakang dipisah 1 spasi (GM7A7A3 M5J4) supaya terlihat bagian yang berbeda.
    final utama = barcode.length > 4
        ? '${barcode.substring(0, barcode.length - 4)} ${barcode.substring(barcode.length - 4)}'
        : barcode;
    final hasil = <(String, String)>[(barcode, utama)];
    for (final b in _barcodeDijual) {
      if (b == barcode) continue;
      final kembar = b.length == barcode.length &&
          b.length > 4 &&
          b.substring(0, b.length - 4) == barcode.substring(0, barcode.length - 4);
      final teks = kembar ? b.substring(b.length - 4) : b;
      if (!hasil.any((x) => x.$2 == teks)) hasil.add((b, teks));
    }
    return hasil;
  }

  /// Harga pasaran untuk ditampilkan: selalu berbentuk kode. Angka hanya kalau kode pasaran belum diatur di Setting Kode.
  String teksPasaran(int harga) => harga <= 0 ? '-' : kodePasaran[harga] ?? rupiah(harga);

  /// Barcode yang dijual di baris ini: yang dipilih / di-scan, atau semua batch kalau FIFO.
  List<String> get _barcodeDijual => barcodeDipilih.isNotEmpty ? barcodeDipilih : barcodeBatch;

  /// Popup modal: (kode modal, tanggal masuk) asli dari barcode yang dijual, bukan modal acuan merk ([modalKode]).
  /// Stok habis atau server lama (tanpa modal per barcode) → modal acuan.
  (String?, String?) get modalAsli {
    final m = _barcodeDijual.isEmpty ? null : modalBarcode[_barcodeDijual.first];
    return m?.$1 == null ? (modalKode, modalTanggal) : m!;
  }

  /// Popup modal kalau beberapa barcode dijual dalam satu baris: (teks barcode, kode modal, tanggal) per barcode.
  /// Kosong kalau cuma satu barcode, atau server belum mengirim modal per barcode (server lama) → pakai [modalAsli].
  List<(String, String?, String?)> get modalPerBarcode => [
        if (_barcodeDijual.length > 1 && _barcodeDijual.every((b) => modalBarcode[b]?.$1 != null))
          for (final (i, b) in _barcodeTampil.indexed)
            // Popup modal: cukup 4 kode belakang untuk semua barcode.
            (
              i == 0 && b.$1.length > 4 ? b.$1.substring(b.$1.length - 4) : b.$2,
              modalBarcode[b.$1]?.$1,
              modalBarcode[b.$1]?.$2,
            ),
      ];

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

/// pcs × harga, atau total yang diketik kalau selisihnya kurang dari 1 rupiah per pcs (sama dengan server).
int totalSesuai(int qty, int harga, int? diketik) {
  final hitung = qty * harga;
  if (diketik == null || diketik <= 0 || qty <= 0) return hitung;
  return (diketik - hitung).abs() < qty ? diketik : hitung;
}

class Jasa {
  final String keterangan;

  /// Harga satuan jasa; nominal (total) = harga × pcs.
  final int harga;
  final int qty;

  /// Total jasa yang diketik sendiri; null = harga × pcs.
  final int? totalDiketik;

  const Jasa(this.keterangan, this.harga, {this.qty = 1, this.totalDiketik});

  int get nominal => totalSesuai(qty, harga, totalDiketik);

  /// Keterangan di nota: "Pasang ban (2 pcs)" kalau lebih dari 1.
  String get keteranganNota => qty > 1 ? '$keterangan ($qty pcs)' : keterangan;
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

  /// Pcs per barcode yang dipilih (popup jumlah per barcode), urut pilihan; kosong = FIFO.
  final Map<String, int> qtyBarcode;

  /// Total Harga yang diketik sendiri (harga satuan = total ÷ pcs dibulatkan); null = pcs × harga.
  final int? totalDiketik;

  const BarisKeranjang(
      {required this.uid,
      required this.item,
      required this.qty,
      required this.harga,
      this.qtyBarcode = const {},
      this.totalDiketik});

  /// Total diketik dipakai apa adanya selama masih cocok dengan pembulatan harga satuannya
  /// (mis. 100.000 untuk 3 pcs → harga 33.333, total tetap 100.000, bukan 99.999).
  int get total => totalSesuai(qty, harga, totalDiketik);

  BarisKeranjang copyWith({int? qty, int? harga, Map<String, int>? qtyBarcode, int? totalDiketik}) {
    final q = qty ?? this.qty, h = harga ?? this.harga;
    return BarisKeranjang(
        uid: uid,
        item: item,
        qty: q,
        harga: h,
        qtyBarcode: qtyBarcode ?? this.qtyBarcode,
        // Pcs / harga diubah = total diketik tidak berlaku lagi.
        totalDiketik: totalDiketik ?? (q == this.qty && h == this.harga ? this.totalDiketik : null));
  }

  /// Pcs diketik manual: selisihnya ditambahkan ke / dikurangi dari barcode terakhir (mundur kalau habis).
  static Map<String, int> sesuaikanQty(Map<String, int> asal, int qtyBaru) {
    if (asal.isEmpty) return asal;
    final hasil = Map<String, int>.of(asal);
    var selisih = qtyBaru - hasil.values.fold<int>(0, (s, n) => s + n);
    final kunci = hasil.keys.toList();
    if (selisih > 0) {
      hasil[kunci.last] = hasil[kunci.last]! + selisih;
    } else {
      for (final k in kunci.reversed) {
        if (selisih == 0) break;
        final kurang = selisih.abs() < hasil[k]! ? selisih.abs() : hasil[k]!;
        hasil[k] = hasil[k]! - kurang;
        selisih += kurang;
        if (hasil[k] == 0) hasil.remove(k);
      }
    }
    return hasil;
  }
}

class Keranjang {
  final int no;
  final List<BarisKeranjang> baris;
  final Customer? customer;
  final Metode metode;
  final int bonHari;
  final List<Jasa> jasa;
  final int uang;

  /// Uang muka (DP) bon; 0 = bon utuh.
  final int dp;
  final String keterangan;

  const Keranjang({
    required this.no,
    this.baris = const [],
    this.customer,
    this.metode = Metode.cash,
    this.bonHari = 30,
    this.jasa = const [],
    this.uang = 0,
    this.dp = 0,
    this.keterangan = '',
  });

  int get subtotal => baris.fold(0, (s, b) => s + b.total);
  int get totalJasa => jasa.fold(0, (s, j) => s + j.nominal);
  int get total => subtotal + totalJasa;

  /// Uang yang dibayar: bawaan mengikuti total; uang > 0 = diisi sendiri.
  int get bayar => uang > 0 ? uang : total;

  /// Sisa bon setelah DP.
  int get sisaBon => total - dp;

  Keranjang copyWith({
    List<BarisKeranjang>? baris,
    Customer? customer,
    bool hapusCustomer = false,
    Metode? metode,
    int? bonHari,
    List<Jasa>? jasa,
    int? uang,
    int? dp,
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
        dp: dp ?? this.dp,
        keterangan: keterangan ?? this.keterangan,
      );
}

/// Label kategori customer: umum → Umum; selain itu nama harga pasaran lainnya (huruf depan besar).
String labelKategoriCustomer(String? k) {
  final t = (k ?? '').trim();
  if (t.isEmpty || t.toLowerCase() == 'umum') return 'Umum';
  return t[0].toUpperCase() + t.substring(1);
}
