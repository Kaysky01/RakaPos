import 'package:flutter/material.dart';

class MenuEntry {
  final String label;
  final IconData icon;
  final String path;

  const MenuEntry(this.label, this.icon, this.path);
}

const operasionalMenu = [
  MenuEntry('Laporan', Icons.bar_chart_rounded, '/laporan'),
  MenuEntry('Pembukuan', Icons.menu_book_outlined, '/pembukuan'),
  MenuEntry('Transaksi', Icons.receipt_long_outlined, '/transaksi'),
  MenuEntry('Hutang Customer', Icons.account_balance_wallet_outlined, '/hutang-customer'),
  MenuEntry('Katalog Produk', Icons.inventory_2_outlined, '/katalog'),
  MenuEntry('Order Produk', Icons.add_shopping_cart_outlined, '/order-produk'),
  MenuEntry('Sudah Diorder', Icons.fact_check_outlined, '/sudah-diorder'),
  MenuEntry('Nota Sales', Icons.description_outlined, '/nota-sales'),
  MenuEntry('Antar Toko', Icons.local_shipping_outlined, '/antar-toko'),
];

const pengaturanMenu = [
  MenuEntry('Setting Kode', Icons.qr_code_2_outlined, '/setting-kode'),
  MenuEntry('Setting Daftar Akun', Icons.manage_accounts_outlined, '/setting-akun'),
  MenuEntry('Daftar Karyawan', Icons.badge_outlined, '/karyawan'),
  MenuEntry('Setting Print', Icons.print_outlined, '/setting-print'),
  MenuEntry('Pengaturan Umum', Icons.tune_outlined, '/pengaturan'),
];

const allMenu = [...operasionalMenu, ...pengaturanMenu];

MenuEntry? menuForLocation(String location) {
  for (final m in allMenu) {
    if (location == m.path || location.startsWith('${m.path}/')) return m;
  }
  return null;
}
