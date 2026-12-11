import 'dart:io';

/// Suara total transaksi / retur (PDF hal. 1 tombol "Suara", hal. 73 "Bunyikan suara Total Harga").
///
/// Memakai pembaca teks bawaan Windows (SAPI) lewat PowerShell, jadi tidak perlu aplikasi tambahan.
/// Kalau Windows punya suara bahasa Indonesia ("Microsoft Andika") suara itu dipakai; kalau tidak, suara
/// bawaan. Angka selalu diubah ke kata ("seratus tiga puluh ribu") supaya terbaca dalam bahasa Indonesia.

const _satuan = [
  '',
  'satu',
  'dua',
  'tiga',
  'empat',
  'lima',
  'enam',
  'tujuh',
  'delapan',
  'sembilan',
  'sepuluh',
  'sebelas'
];

/// 130000 → "seratus tiga puluh ribu".
String terbilang(int n) {
  if (n < 0) return 'minus ${terbilang(-n)}';
  if (n == 0) return 'nol';
  String bagian(int x) {
    if (x < 12) return _satuan[x];
    if (x < 20) return '${_satuan[x - 10]} belas';
    if (x < 100) return '${_satuan[x ~/ 10]} puluh ${bagian(x % 10)}';
    if (x < 200) return 'seratus ${bagian(x - 100)}';
    if (x < 1000) return '${_satuan[x ~/ 100]} ratus ${bagian(x % 100)}';
    if (x < 2000) return 'seribu ${bagian(x - 1000)}';
    if (x < 1000000) return '${bagian(x ~/ 1000)} ribu ${bagian(x % 1000)}';
    if (x < 1000000000) return '${bagian(x ~/ 1000000)} juta ${bagian(x % 1000000)}';
    if (x < 1000000000000) return '${bagian(x ~/ 1000000000)} miliar ${bagian(x % 1000000000)}';
    return '${bagian(x ~/ 1000000000000)} triliun ${bagian(x % 1000000000000)}';
  }

  return bagian(n).replaceAll(RegExp(r'\s+'), ' ').trim();
}

Process? _berjalan;

/// Bacakan [teks]. Suara sebelumnya yang belum selesai dihentikan supaya tidak menumpuk.
Future<void> ucapkan(String teks) async {
  if (!Platform.isWindows) return;
  _berjalan?.kill();
  // Teks hanya huruf, angka, spasi, koma: aman disisipkan ke perintah PowerShell.
  final aman = teks.replaceAll(RegExp(r'[^A-Za-z0-9 ,.]'), ' ');
  // Suara Indonesia Windows 10/11 ("Microsoft Andika") terdaftar di kategori OneCore; SAPI bisa memakainya
  // lewat token kategori itu. Bahasa 421 = id-ID. Kalau tidak ada, suara bawaan Windows yang dipakai.
  final skrip = r'$v = New-Object -ComObject SAPI.SpVoice; '
      r'try { $c = New-Object -ComObject SAPI.SpObjectTokenCategory; '
      r'$c.SetId("HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Speech_OneCore\Voices", $false); '
      r'foreach ($t in $c.EnumerateTokens()) { if ($t.GetAttribute("Language") -eq "421") { $v.Voice = $t; break } } } catch {}; '
      r'if ($v.Voice.GetAttribute("Language") -ne "421") { foreach ($t in $v.GetVoices()) { '
      r'if ($t.GetAttribute("Language") -eq "421") { $v.Voice = $t; break } } }; '
      '\$v.Speak("$aman") | Out-Null';
  try {
    _berjalan = await Process.start('powershell', ['-NoProfile', '-NonInteractive', '-Command', skrip],
        runInShell: false, mode: ProcessStartMode.detached);
  } catch (_) {
    // Komputer tanpa PowerShell / suara: diam saja, transaksi tetap jalan.
  }
}

/// "Total belanja, seratus tiga puluh ribu rupiah".
Future<void> ucapkanTotal(int total) => ucapkan('Total belanja, ${terbilang(total)} rupiah');

/// "Total retur, dua ratus tiga puluh ribu rupiah".
Future<void> ucapkanRetur(int total) => ucapkan('Total retur, ${terbilang(total)} rupiah');
