import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../providers/auth_provider.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../tampilan/logo.dart';
import '../tampilan/zoom.dart';
import '../util/perangkat.dart';
import 'menu.dart';
import 'pemilih_toko.dart';
import '../pengaturan/data_offline_screen.dart';

class AppShell extends ConsumerStatefulWidget {
  final String location;
  final Widget child;

  const AppShell({super.key, required this.location, required this.child});

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> with SingleTickerProviderStateMixin {
  late final AnimationController _sidebar = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 200),
    value: 1,
  );

  void _toggleSidebar() {
    _sidebar.isCompleted ? _sidebar.reverse() : _sidebar.forward();
  }

  Future<void> _logout() async {
    final ya = await konfirmasiKeluar(context);
    if (ya) ref.read(authProvider.notifier).logout();
  }

  @override
  void dispose() {
    _sidebar.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final active = menuForLocation(widget.location);
    final user = ref.watch(authProvider).user;

    return Scaffold(
      body: Row(
        children: [
          SizeTransition(
            sizeFactor: CurvedAnimation(parent: _sidebar, curve: Curves.easeInOut),
            axis: Axis.horizontal,
            alignment: Alignment.centerLeft,
            child: _Sidebar(
              user: user,
              activePath: active?.path,
              username: user?.nama ?? '-',
              role: user?.labelPeran ?? '',
              onLogout: _logout,
              onNavigate: () => _sidebar.reverse(),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _Topbar(
                  location: widget.location,
                  induk: indukDari(active),
                  title: active?.label ?? '',
                  ikon: active?.icon,
                  nama: user?.nama ?? '-',
                  role: user?.labelPeran ?? '',
                  onToggleSidebar: _toggleSidebar,
                  onLogout: _logout,
                ),
                // Kunci per toko: pindah toko membuang isi halaman lama (filter, data, dialog) milik toko sebelumnya.
                Expanded(child: KeyedSubtree(key: ValueKey(user?.storeId), child: widget.child)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Sidebar extends StatelessWidget {
  final UserResponse? user;
  final String? activePath;
  final String username;
  final String role;
  final VoidCallback onLogout;
  final VoidCallback onNavigate;

  const _Sidebar({
    required this.user,
    required this.activePath,
    required this.username,
    required this.role,
    required this.onLogout,
    required this.onNavigate,
  });

  @override
  Widget build(BuildContext context) {
    // Hanya menu yang panelnya dimiliki akun di toko ini.
    final operasional = [
      for (final m in operasionalMenu)
        if (m.boleh(user)) m
    ];
    final pengaturan = [
      for (final m in pengaturanMenu)
        if (m.boleh(user)) m
    ];
    return Container(
      width: 240,
      color: AppColors.sidebar,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _Brand(),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              children: [
                for (final m in operasional) _NavItem(entry: m, active: m.path == activePath, onNavigate: onNavigate),
                // Pemisah tipis antara menu operasional dan menu pengaturan (tanpa tulisan).
                if (operasional.isNotEmpty && pengaturan.isNotEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    child: Divider(height: 1, color: AppColors.sidebarHover),
                  ),
                // Pengaturan Umum tetap menyala saat salah satu isinya dibuka.
                for (final m in pengaturan)
                  _NavItem(
                    entry: m,
                    active: m.path == activePath || m.anak.any((a) => a.path == activePath),
                    onNavigate: onNavigate,
                  ),
              ],
            ),
          ),
          _UserFooter(username: username, role: role, onLogout: onLogout),
        ],
      ),
    );
  }
}

class _Brand extends ConsumerWidget {
  const _Brand();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final nama = ref.watch(tokoProvider).valueOrNull?.nama ?? 'RAKA POS';
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
      child: Row(
        children: [
          const LogoToko(),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              nama,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 17,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.3,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  final MenuEntry entry;
  final bool active;
  final VoidCallback onNavigate;
  const _NavItem({required this.entry, required this.active, required this.onNavigate});

  @override
  Widget build(BuildContext context) {
    final fg = active ? Colors.white : AppColors.sidebarText;
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: active ? AppColors.accent : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          hoverColor: AppColors.sidebarHover,
          onTap: () {
            if (GoRouterState.of(context).matchedLocation != entry.path) context.go(entry.path);
            onNavigate();
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                Icon(entry.icon, size: 19, color: fg),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    entry.label,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      color: fg,
                      fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _UserFooter extends StatelessWidget {
  final String username;
  final String role;
  final VoidCallback onLogout;

  const _UserFooter({required this.username, required this.role, required this.onLogout});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: AppColors.sidebarHover)),
      ),
      child: Row(
        children: [
          CircleAvatar(
            radius: 16,
            backgroundColor: AppColors.sidebarHover,
            child: Text(
              username.isEmpty ? '?' : username[0].toUpperCase(),
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  username,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
                ),
                if (role.isNotEmpty) Text(role, style: const TextStyle(color: AppColors.sidebarMuted, fontSize: 11.5)),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Keluar',
            onPressed: onLogout,
            icon: const Icon(Icons.logout, size: 18, color: AppColors.sidebarText),
          ),
        ],
      ),
    );
  }
}

class _Topbar extends ConsumerWidget {
  final String location;

  /// Halaman induk yang bisa diklik untuk kembali (mis. Pengaturan Umum › Setting Kode).
  final MenuEntry? induk;
  final String title;
  final IconData? ikon;
  final String nama;
  final String role;
  final VoidCallback onToggleSidebar;
  final VoidCallback onLogout;

  const _Topbar({
    required this.location,
    this.induk,
    required this.title,
    required this.ikon,
    required this.nama,
    required this.role,
    required this.onToggleSidebar,
    required this.onLogout,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = GoRouter.of(context);
    return Container(
      height: 64,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      decoration: const BoxDecoration(
        color: AppColors.surface,
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Row(
        children: [
          OutlinedButton.icon(
            onPressed: onToggleSidebar,
            style: OutlinedButton.styleFrom(
              backgroundColor: AppColors.accentLight,
              foregroundColor: AppColors.accent,
              side: const BorderSide(color: Color(0xFFBFD3FB)),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            icon: const Icon(Icons.menu, size: 20),
            label: const Text('MENU', style: TextStyle(fontWeight: FontWeight.w700, letterSpacing: 0.6)),
          ),
          const SizedBox(width: 16),
          if (ikon != null) ...[
            Icon(ikon, size: 20, color: AppColors.textSecondary),
            const SizedBox(width: 6),
            const Text('/', style: TextStyle(color: AppColors.textMuted)),
            const SizedBox(width: 6),
          ],
          if (induk != null) ...[
            InkWell(
              borderRadius: BorderRadius.circular(6),
              onTap: () => context.go(induk!.path),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                child: Text(induk!.label,
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500, color: AppColors.accent)),
              ),
            ),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 4),
              child: Icon(Icons.chevron_right, size: 18, color: AppColors.textMuted),
            ),
          ],
          Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.textPrimary)),
          const SizedBox(width: 12),
          const StatusServer(),
          const SizedBox(width: 16),
          const TandaDataOffline(),
          PemilihToko(
            onSemuaToko: () => context.go(semuaTokoMenu.path),
            semuaAktif: location == semuaTokoMenu.path,
            // Dari Semua Toko pilih satu toko → buka halaman toko itu.
            sesudahPilih: () {
              if (location == semuaTokoMenu.path) router.go(halamanAwal(ref.read(authProvider).user));
            },
          ),
          const Spacer(),
          const TombolZoom(),
          const SizedBox(width: 16),
          const JamTanggal(),
          const SizedBox(width: 16),
          Container(width: 1, height: 32, color: AppColors.border),
          const SizedBox(width: 16),
          CircleAvatar(
            radius: 18,
            backgroundColor: AppColors.accentLight,
            child: Text(
              nama.isEmpty ? '?' : nama[0].toUpperCase(),
              style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.accent),
            ),
          ),
          const SizedBox(width: 10),
          Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(nama,
                  style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
              if (role.isNotEmpty) Text(role, style: const TextStyle(fontSize: 12, color: AppColors.textSecondary)),
            ],
          ),
          const SizedBox(width: 8),
          TombolKeluar(onPressed: onLogout),
        ],
      ),
    );
  }
}

/// Status koneksi ke backend lokal, dicek berkala lewat GET /auth/me.
class StatusServer extends ConsumerStatefulWidget {
  const StatusServer({super.key});

  @override
  ConsumerState<StatusServer> createState() => _StatusServerState();
}

class _StatusServerState extends ConsumerState<StatusServer> {
  Timer? _timer;
  bool? _online;

  @override
  void initState() {
    super.initState();
    _cek();
    _timer = Timer.periodic(const Duration(seconds: 15), (_) => _cek());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _cek() async {
    var ok = true;
    try {
      await ref.read(apiServiceProvider).get('/auth/me');
    } catch (_) {
      ok = false;
    }
    if (mounted && ok != _online) setState(() => _online = ok);
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: ApiService.offline,
      builder: (context, offline, _) => ValueListenableBuilder<bool>(
        valueListenable: ApiService.perluLoginUlang,
        builder: (context, loginUlang, _) => _chip(offline, loginUlang),
      ),
    );
  }

  Widget _chip(bool offline, bool loginUlang) {
    if (_online == null && !offline) return const SizedBox.shrink();
    // MODE OFFLINE: internet/server online mati, aplikasi memakai server lokal toko (transaksi harian saja).
    final (warna, bg, teks) = offline
        ? (
            const Color(0xFFB45309),
            const Color(0xFFFFEDD5),
            loginUlang ? 'MODE OFFLINE · online tersedia, keluar & login lagi' : 'MODE OFFLINE · server lokal'
          )
        : _online!
            ? (const Color(0xFF15803D), const Color(0xFFDCFCE7), 'Online')
            : (const Color(0xFFDC2626), const Color(0xFFFEE2E2), 'Server terputus');
    return Tooltip(
      message: offline
          ? 'Server online tidak terjangkau. Penjualan, Kasir, Bayar Bon, dan Pengeluaran tetap jalan di server lokal '
              '${ApiService.cadangan ?? ''}; dikirim ke server online setelah internet kembali.'
          : '',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(20)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(width: 8, height: 8, decoration: BoxDecoration(color: warna, shape: BoxShape.circle)),
            const SizedBox(width: 6),
            Text(teks, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: warna)),
          ],
        ),
      ),
    );
  }
}

class JamTanggal extends StatefulWidget {
  const JamTanggal({super.key});

  @override
  State<JamTanggal> createState() => _JamTanggalState();
}

class _JamTanggalState extends State<JamTanggal> {
  static const _hari = ['Senin', 'Selasa', 'Rabu', 'Kamis', 'Jumat', 'Sabtu', 'Minggu'];
  static const _bulan = ['Jan', 'Feb', 'Mar', 'Apr', 'Mei', 'Jun', 'Jul', 'Agu', 'Sep', 'Okt', 'Nov', 'Des'];

  late final Timer _timer;
  DateTime _now = DateTime.now();

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 5), (_) => setState(() => _now = DateTime.now()));
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  String _two(int n) => n.toString().padLeft(2, '0');

  @override
  Widget build(BuildContext context) {
    final date = '${_hari[_now.weekday - 1]}, ${_now.day} ${_bulan[_now.month - 1]} ${_now.year}';
    final time = '${_two(_now.hour)}:${_two(_now.minute)}';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: AppColors.bg,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          const Icon(Icons.calendar_today_outlined, size: 15, color: AppColors.textMuted),
          const SizedBox(width: 8),
          Text(date, style: const TextStyle(fontSize: 13, color: AppColors.textSecondary)),
          const SizedBox(width: 12),
          Text(
            time,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: AppColors.accent,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

/// Konfirmasi sebelum logout; dipakai ketiga app.
Future<bool> konfirmasiKeluar(BuildContext context) async {
  final ya = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text('Keluar akun?'),
      content: const Text('Anda akan kembali ke layar login.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Batal')),
        FilledButton(
          onPressed: () => Navigator.pop(c, true),
          style: FilledButton.styleFrom(backgroundColor: const Color(0xFFDC2626)),
          child: const Text('Keluar'),
        ),
      ],
    ),
  );
  return ya ?? false;
}

/// Tombol logout untuk topbar.
class TombolKeluar extends StatelessWidget {
  final VoidCallback onPressed;

  const TombolKeluar({super.key, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return OutlinedButton.icon(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        foregroundColor: const Color(0xFFDC2626),
        side: const BorderSide(color: Color(0xFFFECACA)),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      ),
      icon: const Icon(Icons.logout, size: 18),
      label: const Text('Keluar'),
    );
  }
}
