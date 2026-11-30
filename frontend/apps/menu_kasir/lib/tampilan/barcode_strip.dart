import 'package:barcode/barcode.dart';
import 'package:flutter/material.dart';

/// Batang barcode Code128 asli (encoder sama dengan label yang dicetak), tanpa teks.
class BarcodeStrip extends StatelessWidget {
  final String data;
  final Color warna;

  const BarcodeStrip(this.data, {super.key, this.warna = const Color(0xFF111827)});

  @override
  Widget build(BuildContext context) => CustomPaint(painter: _BarcodePainter(data, warna), size: Size.infinite);
}

class _BarcodePainter extends CustomPainter {
  final String data;
  final Color warna;

  _BarcodePainter(this.data, this.warna);

  @override
  void paint(Canvas canvas, Size size) {
    if (data.isEmpty) return;
    final paint = Paint()..color = warna;
    for (final e in Barcode.code128().make(data, width: size.width, height: size.height, drawText: false)) {
      if (e is BarcodeBar && e.black) {
        canvas.drawRect(Rect.fromLTWH(e.left, e.top, e.width, e.height), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_BarcodePainter old) => old.data != data || old.warna != warna;
}
