import 'package:flutter/material.dart';

class MenuEntry {
  final String label;
  final IconData icon;
  final String path;

  /// Sub-menu: kalau diisi, entri ini tampil sebagai grup yang bisa dibuka-tutup di sidebar.
  final List<MenuEntry> anak;

  const MenuEntry(this.label, this.icon, this.path, {this.anak = const []});
}

const operasionalMenu = [
  MenuEntry('Laporan', Icons.bar_chart_rounded, '/laporan'),
  MenuEntry('Pembukuan', Icons.menu_book_outlined, '/pembukuan'),
  MenuEntry('Transaksi', Icons.receipt_long_outlined, '/transaksi'),
  MenuEntry('Hutang Customer', Icons.account_balance_wallet_outlined, '/hutang-customer'),
  MenuEntry('Nota Sales', Icons.description_outlined, '/nota-sales'),
  MenuEntry('Katalog Produk', Icons.inventory_2_outlined, '/katalog'),
  MenuEntry('Order Produk', Icons.add_shopping_cart_outlined, '/order-produk'),
  MenuEntry('Sudah Diorder', Icons.fact_check_outlined, '/sudah-diorder'),
  MenuEntry('Antar Toko', Icons.local_shipping_outlined, '/antar-toko'),
];

/// Isi grup Pengaturan Umum: dibuka dulu di sidebar, lalu pilih setingnya.
const pengaturanUmumMenu = [
  MenuEntry('Umum', Icons.storefront_outlined, '/pengaturan'),
  MenuEntry('Setting Penjualan', Icons.point_of_sale_outlined, '/setting-penjualan'),
  MenuEntry('Setting Kode', Icons.qr_code_2_outlined, '/setting-kode'),
  MenuEntry('Setting Daftar Akun', Icons.manage_accounts_outlined, '/setting-akun'),
  MenuEntry('Setting Print', Icons.print_outlined, '/setting-print'),
];

const pengaturanMenu = [
  MenuEntry('Daftar Karyawan', Icons.badge_outlined, '/karyawan'),
  MenuEntry('Pengaturan Umum', Icons.tune_outlined, '/pengaturan', anak: pengaturanUmumMenu),
];

/// Semua halaman (grup diganti isinya) — dipakai router dan judul topbar.
const allMenu = [...operasionalMenu, MenuEntry('Daftar Karyawan', Icons.badge_outlined, '/karyawan'), ...pengaturanUmumMenu];

MenuEntry? menuForLocation(String location) {
  for (final m in allMenu) {
    if (location == m.path || location.startsWith('${m.path}/')) return m;
  }
  return null;
}
