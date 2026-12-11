import 'package:flutter/material.dart';

import '../services/api_service.dart';

class MenuEntry {
  final String label;
  final IconData icon;
  final String path;

  /// Panel yang membuka menu ini (lihat internal/auth/panel.go di server). null = semua akun Menu Admin;
  /// [panelPemilik] = hanya pemilik.
  final String? panel;

  /// Panel lain yang juga membuka menu ini (cukup salah satu).
  final List<String> panelJuga;

  /// Sub-menu: kalau diisi, entri ini membuka halaman daftar yang berisi sub-menu ini.
  final List<MenuEntry> anak;

  const MenuEntry(this.label, this.icon, this.path, {this.panel, this.panelJuga = const [], this.anak = const []});

  bool boleh(UserResponse? u) {
    if (u == null) return false;
    if (anak.isNotEmpty) return anak.any((m) => m.boleh(u));
    if (panel == null) return true;
    if (panel == panelPemilik) return u.pemilik;
    return u.punya(panel!) || panelJuga.any(u.punya);
  }
}

/// Penanda menu khusus pemilik.
const panelPemilik = '#pemilik';

/// Data seluruh toko pusat & cabang (keuangan, stok, kiriman) — khusus pemilik.
/// Dibuka dari pemilih toko di bar atas, bukan dari sidebar.
const semuaTokoMenu = MenuEntry('Semua Toko', Icons.space_dashboard_outlined, '/semua-toko', panel: panelPemilik);

const operasionalMenu = [
  MenuEntry('Laporan', Icons.bar_chart_rounded, '/laporan', panel: 'laporan'),
  MenuEntry('Pembukuan', Icons.menu_book_outlined, '/pembukuan', panel: 'pembukuan'),
  MenuEntry('Transaksi', Icons.receipt_long_outlined, '/transaksi', panel: 'transaksi'),
  MenuEntry('Hutang Customer', Icons.account_balance_wallet_outlined, '/hutang-customer', panel: 'hutang_customer'),
  MenuEntry('Nota Sales', Icons.description_outlined, '/nota-sales', panel: 'nota_sales'),
  MenuEntry('Katalog Produk', Icons.inventory_2_outlined, '/katalog', panel: 'katalog'),
  MenuEntry('Order Produk', Icons.add_shopping_cart_outlined, '/order-produk', panel: 'order'),
  MenuEntry('Sudah Diorder', Icons.fact_check_outlined, '/sudah-diorder', panel: 'order'),
  MenuEntry('Antar Toko', Icons.local_shipping_outlined, '/antar-toko', panel: 'antar_toko'),
];

/// Isi halaman Pengaturan Umum: klik Pengaturan Umum di sidebar, lalu pilih setingnya di halaman itu.
const pengaturanUmumMenu = [
  MenuEntry('Umum', Icons.storefront_outlined, '/pengaturan', panel: 'pengaturan'),
  MenuEntry('Kelola Toko', Icons.store_mall_directory_outlined, '/kelola-toko', panel: panelPemilik),
  MenuEntry('Setting Penjualan', Icons.point_of_sale_outlined, '/setting-penjualan', panel: 'pengaturan'),
  MenuEntry('Setting Kode', Icons.qr_code_2_outlined, '/setting-kode', panel: 'pengaturan'),
  MenuEntry('Setting Daftar Akun', Icons.manage_accounts_outlined, '/setting-akun', panel: 'kelola_akun'),
  MenuEntry('Riwayat Perubahan', Icons.history, '/riwayat', panel: 'kelola_akun'),
  MenuEntry('History Login', Icons.login, '/history-login', panel: 'pengaturan', panelJuga: ['kelola_akun']),
  MenuEntry('Recycle Bin', Icons.delete_sweep_outlined, '/recycle-bin', panel: 'pengaturan'),
  MenuEntry('Hapus Data Penjualan', Icons.delete_forever_outlined, '/hapus-penjualan', panel: 'pengaturan'),
  MenuEntry('Server Lokal', Icons.dns_outlined, '/server-lokal', panel: 'pengaturan'),
  // Transaksi offline yang ditolak server online & stok minus (juga dibuka dari tombol oranye di bar atas).
  MenuEntry('Data Offline', Icons.sync_problem_outlined, '/data-offline', panel: 'kelola_akun', panelJuga: ['katalog']),
  // Printer & stiker diatur per komputer, jadi siapa pun yang memakai komputer ini boleh.
  MenuEntry('Setting Print', Icons.print_outlined, '/setting-print'),
];

/// Halaman daftar Pengaturan Umum (sidebar hanya menampilkan entri ini, isinya dipilih di halamannya).
const pengaturanUmumHub =
    MenuEntry('Pengaturan Umum', Icons.tune_outlined, '/pengaturan-umum', anak: pengaturanUmumMenu);

const pengaturanMenu = [
  MenuEntry('Daftar Karyawan', Icons.badge_outlined, '/karyawan', panel: 'karyawan'),
  pengaturanUmumHub,
];

/// Semua halaman (grup diganti isinya) — dipakai router dan judul topbar.
const allMenu = [
  semuaTokoMenu,
  ...operasionalMenu,
  MenuEntry('Daftar Karyawan', Icons.badge_outlined, '/karyawan', panel: 'karyawan'),
  ...pengaturanUmumMenu,
  pengaturanUmumHub,
];

/// Halaman induk (mis. Pengaturan Umum) kalau [m] adalah salah satu isinya.
MenuEntry? indukDari(MenuEntry? m) =>
    m != null && pengaturanUmumMenu.any((a) => a.path == m.path) ? pengaturanUmumHub : null;

MenuEntry? menuForLocation(String location) {
  for (final m in allMenu) {
    if (location == m.path || location.startsWith('${m.path}/')) return m;
  }
  return null;
}

/// Halaman pertama yang boleh dibuka akun ini (halaman awal setelah login / pindah toko).
String halamanAwal(UserResponse? u) {
  const utama = '/transaksi';
  if (menuForLocation(utama)?.boleh(u) ?? false) return utama;
  for (final m in allMenu) {
    if (m.boleh(u)) return m.path;
  }
  return '/setting-print';
}
