import 'package:flutter/material.dart';

import '../util/cetak.dart';

/// Tombol "Cetak ulang barcode" di dialog Lokasi Barang / Nota Sales.
/// Menampilkan status langsung di tombol (sedang mengirim, terkirim ke printer mana, atau gagal), karena
/// snackbar tertutup dialog dan pengguna mengira tombolnya tidak bisa dipencet. Selama pekerjaan cetak
/// sedang dikirim, tombol tidak bisa ditekan lagi supaya stiker tidak tercetak dobel.
class TombolCetakLabel extends StatefulWidget {
  final List<LabelBarcode> Function() label;
  final bool outlined;

  const TombolCetakLabel({super.key, required this.label, this.outlined = false});

  @override
  State<TombolCetakLabel> createState() => _TombolCetakLabelState();
}

class _TombolCetakLabelState extends State<TombolCetakLabel> {
  bool _mencetak = false;
  String? _status;
  bool _gagal = false;

  Future<void> _cetak() async {
    setState(() {
      _mencetak = true;
      _status = null;
      _gagal = false;
    });
    String? status;
    var gagal = false;
    try {
      final printer = await cetakLabel(widget.label());
      status = switch (printer) {
        null => null,
        lewatDialogCetak => 'Terkirim ke printer',
        _ => 'Terkirim ke $printer',
      };
    } catch (e) {
      gagal = true;
      status = 'Gagal cetak: ${'$e'.replaceFirst('Exception: ', '')}';
    }
    if (!mounted) return;
    setState(() {
      _mencetak = false;
      _status = status;
      _gagal = gagal;
    });
  }

  @override
  Widget build(BuildContext context) {
    final ikon = _mencetak
        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
        : const Icon(Icons.print_outlined);
    final teks = Text(_mencetak ? 'Mengirim ke printer…' : 'Cetak ulang barcode');
    final tombol = widget.outlined
        ? OutlinedButton.icon(onPressed: _mencetak ? null : _cetak, icon: ikon, label: teks)
        : TextButton.icon(onPressed: _mencetak ? null : _cetak, icon: ikon, label: teks);
    if (_status == null) return tombol;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        tombol,
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Text(
            _status!,
            textAlign: TextAlign.right,
            style: TextStyle(fontSize: 12, color: _gagal ? const Color(0xFFDC2626) : const Color(0xFF15803D)),
          ),
        ),
      ],
    );
  }
}
