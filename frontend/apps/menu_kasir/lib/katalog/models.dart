import 'package:flutter/material.dart';

int _i(Object? v) => (v as num?)?.toInt() ?? 0;
int? _ni(Object? v) => (v as num?)?.toInt();
String _s(Object? v) => v as String? ?? '';

String? _ns(Object? v) {
  final s = v as String?;
  return (s == null || s.isEmpty) ? null : s;
}

bool _b(Object? v) => v == true || v == 1;

List<T> _list<T>(Object? v, T Function(Map<String, dynamic>) f) =>
    (v as List? ?? const []).map((e) => f(e as Map<String, dynamic>)).toList();

enum JenisMaster {
  produk('produk', 'Produk', Icons.inventory_2),
  mobil('mobil', 'Mobil', Icons.directions_car),
  merk('merk', 'Merk', Icons.label),
  sales('sales', 'Sales', Icons.storefront),
  rak('rak', 'Rak', Icons.shelves),
  // Nama harga pasaran tambahan: pilihan "Lainnya" di isian Harga Pasaran Tambahan.
  pasaran('pasaran', 'Pasaran', Icons.sell_outlined);

  final String path;
  final String label;
  final IconData icon;

  const JenisMaster(this.path, this.label, this.icon);
}

class MasterItem {
  final String id;
  final String nama;
  final String kode;
  final String namaLayar;
  final String namaBarcode;
  final String kataKunci;

  const MasterItem({
    required this.id,
    required this.nama,
    this.kode = '',
    this.namaLayar = '',
    this.namaBarcode = '',
    this.kataKunci = '',
  });

  factory MasterItem.fromJson(Map<String, dynamic> j) => MasterItem(
        id: _s(j['id']),
        nama: _s(j['nama'] ?? j['kode']),
        kode: _s(j['kode_barcode'] ?? j['nama_barcode']),
        namaLayar: _s(j['nama_layar']),
        namaBarcode: _s(j['nama_barcode']),
        kataKunci: _s(j['kata_kunci']),
      );
}

class KatalogRow {
  final String produkId;
  final String? produkMerkId;
  final String nama;
  final String mobil;
  final String merk;
  final int totalStok;
  final int stokIdeal;
  final int persenKosong;
  final int jumlahMerk;
  final String rak;
  final String barcode;
  final int totalNilai;
  final String? kelompokId;
  final String? kelompok;
  final List<({String produkMerkId, String merk, int totalStok})> anggota;

  /// Sisa stok per toko satu regional (hanya saat tampilan "Stok per toko"): store id -> jumlah.
  final Map<String, int> stokToko;

  bool get isKelompok => kelompokId != null;

  KatalogRow.fromJson(Map<String, dynamic> j)
      : produkId = _s(j['produk_id']),
        kelompokId = _ns(j['kelompok_id']),
        kelompok = _ns(j['kelompok']),
        anggota = [
          for (final a in (j['anggota'] as List? ?? const []).cast<Map<String, dynamic>>())
            (produkMerkId: _s(a['produk_merk_id']), merk: _s(a['merk']), totalStok: _i(a['total_stok'])),
        ],
        produkMerkId = _ns(j['produk_merk_id']),
        nama = _s(j['nama']),
        mobil = _s(j['mobil']),
        merk = _s(j['merk']),
        totalStok = _i(j['total_stok']),
        stokIdeal = _i(j['stok_ideal']),
        persenKosong = _i(j['persen_kosong']),
        jumlahMerk = _i(j['jumlah_merk']),
        rak = _s(j['rak']),
        barcode = _s(j['barcode']),
        totalNilai = _i(j['total_nilai']),
        stokToko = {
          for (final e in ((j['stok_toko'] as Map?) ?? const {}).entries) e.key as String: (e.value as num).toInt(),
        };
}

class Ringkasan {
  final int totalItem;
  final int totalBarang;
  final int totalNilai;

  const Ringkasan({this.totalItem = 0, this.totalBarang = 0, this.totalNilai = 0});

  factory Ringkasan.fromJson(Map<String, dynamic>? j) => j == null
      ? const Ringkasan()
      : Ringkasan(
          totalItem: _i(j['total_item']),
          totalBarang: _i(j['total_barang']),
          totalNilai: _i(j['total_nilai']),
        );
}

class MobilProduk {
  final String mobilId;
  final String nama;
  final String namaLayar;
  final int? tahunDari;
  final int? tahunSampai;
  final String? tipe;

  MobilProduk.fromJson(Map<String, dynamic> j)
      : mobilId = _s(j['mobil_id']),
        nama = _s(j['nama']),
        namaLayar = _s(j['nama_layar']),
        tahunDari = _ni(j['tahun_dari']),
        tahunSampai = _ni(j['tahun_sampai']),
        tipe = _ns(j['tipe']);
}

/// Harga satu merk untuk satu mobil di daftar mobil produknya.
class HargaMobil {
  final String mobilId;
  final String mobil;
  final int harga;

  /// Waktu (tanggal + jam) harga terakhir diubah; null = data lama.
  final String? diubah;

  HargaMobil.fromJson(Map<String, dynamic> j)
      : mobilId = _s(j['mobil_id']),
        mobil = _s(j['mobil']),
        harga = _i(j['harga']),
        diubah = _ns(j['diubah']);
}

/// Harga pasaran tambahan bernama (mis. Bengkel, Grosir, Oper toko).
class HargaLain {
  final String nama;
  final int harga;

  /// Waktu (tanggal + jam) harga terakhir diubah; null = data lama.
  final String? diubah;

  const HargaLain(this.nama, this.harga, [this.diubah]);

  HargaLain.fromJson(Map<String, dynamic> j)
      : nama = _s(j['nama']),
        harga = _i(j['harga']),
        diubah = _ns(j['diubah']);
}

class StokBatch {
  final String id;
  final String? salesId;
  final String sales;
  final int hargaModal;
  final String modalKode;
  final int jumlah;
  final int sisa;
  final String? tanggalMasuk;
  final String barcode;
  final String? rak;

  StokBatch.fromJson(Map<String, dynamic> j)
      : id = _s(j['id']),
        salesId = _ns(j['sales_id']),
        sales = _s(j['sales']),
        hargaModal = _i(j['harga_modal']),
        modalKode = _s(j['modal_kode']),
        jumlah = _i(j['jumlah']),
        sisa = _i(j['sisa']),
        tanggalMasuk = _ns(j['tanggal_masuk']),
        barcode = _s(j['barcode']),
        rak = _ns(j['rak']);
}

class MerkDetail {
  final String id;
  final String merkId;
  final String nama;
  final String kodeBarcode;

  /// Kode produk + mobil pertama + merk (bagian depan barcode stok).
  final String barcode;
  final String? kelompokId;
  final int hargaPasaran;
  final String? hargaPasaranTanggal;

  /// Waktu (tanggal + jam) harga pasaran umum terakhir diubah; null = data lama (pakai tanggal saja).
  final String? hargaPasaranDiubah;

  /// Modal yang tampil di layar penjualan (modal acuan Setting Harga Modal); null = belum ada stok.
  final int? modalTampil;
  final String? modalTampilKode;

  /// Tanggal masuk batch acuan modal (sama dengan tanggal modal di layar penjualan).
  final String? modalTampilTanggal;
  final bool modalOtomatis;
  final bool hargaPasaranOtomatis;
  final int hargaBengkel;
  final int stokIdeal;
  final bool stokIdealOtomatis;
  final String? sku;
  final String? rak;
  final int totalStok;
  final int stokKosong;
  final int persenKosong;
  final int totalNilai;
  final List<HargaMobil> hargaMobil;
  final List<HargaLain> hargaLain;
  final List<StokBatch> stok;

  MerkDetail.fromJson(Map<String, dynamic> j)
      : id = _s(j['id']),
        merkId = _s(j['merk_id']),
        nama = _s(j['nama']),
        kodeBarcode = _s(j['kode_barcode']),
        barcode = _s(j['barcode']),
        kelompokId = _ns(j['kelompok_id']),
        hargaPasaran = _i(j['harga_pasaran']),
        hargaPasaranTanggal = _ns(j['harga_pasaran_tanggal']),
        hargaPasaranDiubah = _ns(j['harga_pasaran_diubah']),
        modalTampil = j['modal_tampil'] == null ? null : _i(j['modal_tampil']),
        modalTampilKode = _ns(j['modal_tampil_kode']),
        modalTampilTanggal = _ns(j['modal_tampil_tanggal']),
        modalOtomatis = j['modal_otomatis'] as bool? ?? true,
        hargaPasaranOtomatis = _b(j['harga_pasaran_otomatis']),
        hargaBengkel = _i(j['harga_bengkel']),
        stokIdeal = _i(j['stok_ideal']),
        stokIdealOtomatis = _b(j['stok_ideal_otomatis']),
        sku = _ns(j['sku']),
        rak = _ns(j['rak']),
        totalStok = _i(j['total_stok']),
        stokKosong = _i(j['stok_kosong']),
        persenKosong = _i(j['persen_kosong']),
        totalNilai = _i(j['total_nilai']),
        hargaMobil = _list(j['harga_mobil'], HargaMobil.fromJson),
        hargaLain = _list(j['harga_lain'], HargaLain.fromJson),
        stok = _list(j['stok'], StokBatch.fromJson);
}

class KelompokMerk {
  final String id;
  final String nama;
  final int stokIdeal;
  final bool stokIdealOtomatis;
  final int totalStok;
  final int persenKosong;
  final List<MerkDetail> merk;

  KelompokMerk.fromJson(Map<String, dynamic> j)
      : id = _s(j['id']),
        nama = _s(j['nama']),
        stokIdeal = _i(j['stok_ideal']),
        stokIdealOtomatis = _b(j['stok_ideal_otomatis']),
        totalStok = _i(j['total_stok']),
        persenKosong = _i(j['persen_kosong']),
        merk = _list(j['merk'], MerkDetail.fromJson);
}

class ProdukDetail {
  final String id;
  final String namaProdukId;
  final String nama;
  final String kodeBarcode;

  /// Kode produk + kode mobil pertama.
  final String barcode;
  final String note;
  final List<MobilProduk> mobil;
  final String mobilText;

  /// Teks mobil untuk stiker barcode, mis. "SGR 10, AVZ".
  final String mobilLabel;
  final String rak;
  final int totalNilai;
  final int totalStok;
  final int stokIdeal;
  final List<MerkDetail> merk;
  final List<KelompokMerk> kelompok;

  ProdukDetail.fromJson(Map<String, dynamic> j)
      : id = _s(j['id']),
        namaProdukId = _s(j['nama_produk_id']),
        nama = _s(j['nama']),
        kodeBarcode = _s(j['kode_barcode']),
        barcode = _s(j['barcode']),
        note = _s(j['note']),
        mobil = _list(j['mobil'], MobilProduk.fromJson),
        mobilText = _s(j['mobil_text']),
        mobilLabel = _s(j['mobil_label']),
        rak = _s(j['rak']),
        totalNilai = _i(j['total_nilai']),
        totalStok = _i(j['total_stok']),
        stokIdeal = _i(j['stok_ideal']),
        merk = _list(j['merk'], MerkDetail.fromJson),
        kelompok = _list(j['kelompok'], KelompokMerk.fromJson);

  Iterable<MerkDetail> get semuaMerk sync* {
    yield* merk;
    for (final k in kelompok) {
      yield* k.merk;
    }
  }
}

class HargaPasaranRow {
  final String produkMerkId;
  final String produkId;
  final String produk;
  final String mobil;
  final String merk;
  final int hargaPasaran;
  final String? hargaPasaranTanggal;
  final int hargaRataJual;
  final bool hargaPasaranOtomatis;
  final int hargaBengkel;

  /// Modal tertinggi batch toko ini yang masih ada sisa (kalau habis semua: tertinggi yang pernah masuk).
  final int hargaModal;

  /// Tanggal masuk batch yang modalnya ditampilkan.
  final String? hargaModalTanggal;
  final String modalKode;

  /// true = modal yang tampil dihitung otomatis (modal acuan); false = diisi manual (hargaModal = modal manual).
  final bool modalOtomatis;
  final List<MobilProduk> daftarMobil;
  final List<HargaMobil> hargaMobil;
  final List<HargaLain> hargaLain;

  /// Sisa stok toko ini dan nilainya (sisa × modal tiap batch).
  final int totalStok;
  final int totalNilai;

  HargaPasaranRow.fromJson(Map<String, dynamic> j)
      : produkMerkId = _s(j['produk_merk_id']),
        produkId = _s(j['produk_id']),
        produk = _s(j['produk']),
        mobil = _s(j['mobil']),
        merk = _s(j['merk']),
        hargaPasaran = _i(j['harga_pasaran']),
        hargaPasaranTanggal = _ns(j['harga_pasaran_tanggal']),
        hargaRataJual = _i(j['harga_rata_jual']),
        hargaPasaranOtomatis = _b(j['harga_pasaran_otomatis']),
        hargaBengkel = _i(j['harga_bengkel']),
        hargaModal = _i(j['harga_modal']),
        hargaModalTanggal = _ns(j['harga_modal_tanggal']),
        modalKode = _s(j['modal_kode']),
        modalOtomatis = j['modal_otomatis'] as bool? ?? true,
        daftarMobil = _list(j['daftar_mobil'], MobilProduk.fromJson),
        hargaMobil = _list(j['harga_mobil'], HargaMobil.fromJson),
        hargaLain = _list(j['harga_lain'], HargaLain.fromJson),
        totalStok = _i(j['total_stok']),
        totalNilai = _i(j['total_nilai']);
}

class StokIdealRow {
  final String jenis;
  final String id;
  final String produkId;
  final String produk;
  final String mobil;
  final String merk;
  final int stokIdeal;

  /// Stok Ideal Minimal, diisi manual per merk / kelompok.
  final int stokIdealMinimal;
  final bool otomatis;
  final int totalStok;
  final String barcode;
  final String rak;

  /// Tanggal terakhir stok ideal berubah (manual / otomatis), null = belum pernah.
  final String? stokIdealTanggal;

  /// Modal batch terakhir, dasar nilai stok kosong.
  final int modal;

  StokIdealRow.fromJson(Map<String, dynamic> j)
      : jenis = _s(j['jenis']),
        id = _s(j['id']),
        produkId = _s(j['produk_id']),
        produk = _s(j['produk']),
        mobil = _s(j['mobil']),
        merk = _s(j['merk']),
        stokIdeal = _i(j['stok_ideal']),
        stokIdealMinimal = _i(j['stok_ideal_minimal']),
        otomatis = _b(j['otomatis']),
        totalStok = _i(j['total_stok']),
        barcode = _s(j['barcode']),
        rak = _s(j['rak']),
        stokIdealTanggal = _ns(j['stok_ideal_tanggal']),
        modal = _i(j['modal']);

  bool get isKelompok => jenis == 'kelompok';

  int get kurang => stokIdeal > totalStok ? stokIdeal - totalStok : 0;

  /// Persentase stok terhadap ideal, dibatasi 0–100.
  int get persenTerisi => stokIdeal <= 0 ? 100 : (totalStok * 100 / stokIdeal).round().clamp(0, 100);
}

/// periodeBulan / perbaruiBulan = jumlah; satuannya periodeSatuan / perbaruiSatuan ('minggu' / 'bulan' / 'tahun').
class SettingStokIdeal {
  final int periodeBulan;
  final String periodeSatuan;
  final int persenCadangan;
  final int perbaruiBulan;
  final String perbaruiSatuan;

  /// Tanggal mulai jadwal pembaruan (YYYY-MM-DD); null = dihitung dari terakhir dihitung.
  final String? perbaruiMulai;
  final String? terakhirDihitung;

  /// Waktu hitung ulang berikutnya (hanya kalau ada tanggal mulai).
  final String? jadwalBerikut;

  SettingStokIdeal.fromJson(Map<String, dynamic> j)
      : periodeBulan = _i(j['periode_bulan']),
        periodeSatuan = _ns(j['periode_satuan']) ?? 'bulan',
        persenCadangan = _i(j['persen_cadangan']),
        perbaruiBulan = _i(j['perbarui_bulan']),
        perbaruiSatuan = _ns(j['perbarui_satuan']) ?? 'bulan',
        perbaruiMulai = _ns(j['perbarui_mulai']),
        terakhirDihitung = _ns(j['terakhir_dihitung']),
        jadwalBerikut = _ns(j['jadwal_berikut']);
}
