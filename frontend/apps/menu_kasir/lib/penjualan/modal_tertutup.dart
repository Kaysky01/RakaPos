import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../util/perangkat.dart';

/// Kolom modal saat "Sembunyikan harga modal" aktif. Bawaan: dibuat samar (blur). Kalau "Bintang Modal"
/// (PDF hal. 73) dinyalakan, ditutup ★★★★★ dan kode modal hanya terlihat selama ditekan-tahan.
class ModalTertutup extends ConsumerStatefulWidget {
  final bool tutup;
  final Widget child;

  const ModalTertutup({super.key, required this.tutup, required this.child});

  @override
  ConsumerState<ModalTertutup> createState() => _ModalTertutupState();
}

class _ModalTertutupState extends ConsumerState<ModalTertutup> {
  bool _lihat = false;

  @override
  Widget build(BuildContext context) {
    if (!widget.tutup) return widget.child;
    final bintang = ref.watch(tokoProvider).valueOrNull?.modalBintang ?? false;
    if (!bintang) return ImageFiltered(imageFilter: ImageFilter.blur(sigmaX: 4, sigmaY: 4), child: widget.child);
    void lihat(bool v) => setState(() => _lihat = v);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onLongPressStart: (_) => lihat(true),
      onLongPressEnd: (_) => lihat(false),
      onLongPressCancel: () => lihat(false),
      child: _lihat
          ? widget.child
          : const Tooltip(
              message: 'Tekan & tahan untuk melihat modal',
              child: Text('★★★★★', style: TextStyle(fontSize: 16, color: Color(0xFFF59E0B), letterSpacing: 1)),
            ),
    );
  }
}
