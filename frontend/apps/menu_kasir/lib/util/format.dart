import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

final _angka = NumberFormat.decimalPattern('id_ID');

String rupiah(num n) => 'Rp ${_angka.format(n)}';

String angka(num n) => _angka.format(n);

const _bulan = ['Jan', 'Feb', 'Mar', 'Apr', 'Mei', 'Jun', 'Jul', 'Agu', 'Sep', 'Okt', 'Nov', 'Des'];

String _two(int n) => n.toString().padLeft(2, '0');

/// "2025-07-20" atau DateTime → "20-07-2025"
String tanggal(Object? v) {
  final d = _parse(v);
  return d == null ? '-' : '${_two(d.day)}-${_two(d.month)}-${d.year}';
}

/// "20 Jul 2025"
String tanggalPanjang(Object? v) {
  final d = _parse(v);
  return d == null ? '-' : '${d.day} ${_bulan[d.month - 1]} ${d.year}';
}

/// "20-07-2025, 14:25"
String waktu(Object? v) {
  final d = _parse(v);
  return d == null ? '-' : '${tanggal(d)}, ${_two(d.hour)}:${_two(d.minute)}';
}

/// "14.25"
String jam(Object? v) {
  final d = _parse(v);
  return d == null ? '-' : '${_two(d.hour)}.${_two(d.minute)}';
}

/// DateTime → "2025-07-20" untuk query API
String isoTanggal(DateTime d) => '${d.year}-${_two(d.month)}-${_two(d.day)}';

DateTime? _parse(Object? v) {
  if (v is DateTime) return v.toLocal();
  if (v is String && v.isNotEmpty) return DateTime.tryParse(v)?.toLocal();
  return null;
}

/// Ambil angka dari teks berformat ("1.250.000" → 1250000).
int parseRupiah(String s) => int.tryParse(s.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;

/// Input angka dengan pemisah ribuan otomatis.
class RibuanFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final digits = newValue.text.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.isEmpty) return const TextEditingValue();
    final text = _angka.format(int.parse(digits));
    return TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
  }
}
