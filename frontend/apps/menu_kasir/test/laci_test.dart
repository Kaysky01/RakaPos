import 'package:flutter_test/flutter_test.dart';
import 'package:menu_kasir/util/laci.dart';

void main() {
  test('perintah ESC/POS buka laci', () {
    expect(perintahLaci(0), [0x1B, 0x70, 0, 0x19, 0xFA]);
    expect(perintahLaci(1), [0x1B, 0x70, 1, 0x19, 0xFA]);
  });

  test('printer yang tidak ada memberi pesan, bukan crash', () {
    expect(() => kirimRaw('Printer-Tidak-Ada-RAKA-uji', [0x1B, 0x70, 0, 0x19, 0xFA]), throwsA(isA<String>()));
  });
}
