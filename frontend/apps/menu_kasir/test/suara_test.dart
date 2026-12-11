import 'package:flutter_test/flutter_test.dart';
import 'package:menu_kasir/util/suara.dart';

void main() {
  test('terbilang rupiah', () {
    expect(terbilang(0), 'nol');
    expect(terbilang(11), 'sebelas');
    expect(terbilang(15), 'lima belas');
    expect(terbilang(100), 'seratus');
    expect(terbilang(1000), 'seribu');
    expect(terbilang(130000), 'seratus tiga puluh ribu');
    expect(terbilang(1250500), 'satu juta dua ratus lima puluh ribu lima ratus');
    expect(terbilang(2000000), 'dua juta');
    expect(terbilang(111111), 'seratus sebelas ribu seratus sebelas');
  });
}
