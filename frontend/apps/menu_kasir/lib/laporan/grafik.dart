import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../util/format.dart';
import 'ui.dart';

enum SeriGrafik {
  semua('Semua'),
  pendapatan('Pendapatan'),
  labaKotor('Laba Kotor'),
  pembeli('Jumlah Pembeli'),
  item('Jumlah Item');

  final String label;
  const SeriGrafik(this.label);
}

class TitikGrafik {
  final String label; // "2026-11-21" atau "2026-11" (per bulan)
  final int pendapatan;
  final int labaKotor;
  final int pembeli;
  final int item;

  const TitikGrafik(this.label, this.pendapatan, this.labaKotor, this.pembeli, this.item);

  factory TitikGrafik.dari(Map<String, dynamic> j) => TitikGrafik(
      j['label'] as String, nInt(j['pendapatan']), nInt(j['laba_kotor']), nInt(j['pembeli']), nInt(j['item']));

  int nilai(SeriGrafik s) => switch (s) {
        SeriGrafik.pendapatan || SeriGrafik.semua => pendapatan,
        SeriGrafik.labaKotor => labaKotor,
        SeriGrafik.pembeli => pembeli,
        SeriGrafik.item => item,
      };
}

// Pasangan kategorikal tervalidasi (biru, oranye) — warna mengikuti seri, bukan urutan tampil.
const _warna = {
  SeriGrafik.pendapatan: Color(0xFF257DE0),
  SeriGrafik.labaKotor: Color(0xFFF47230),
  SeriGrafik.pembeli: Color(0xFF257DE0),
  SeriGrafik.item: Color(0xFF257DE0),
};

const _bulan = ['Jan', 'Feb', 'Mar', 'Apr', 'Mei', 'Jun', 'Jul', 'Agu', 'Sep', 'Okt', 'Nov', 'Des'];

String _labelSumbu(String l) {
  final p = l.split('-');
  if (p.length == 2) return '${_bulan[int.parse(p[1]) - 1]} ${p[0].substring(2)}';
  return '${p[2]}/${p[1]}';
}

String _labelPanjang(String l) {
  final p = l.split('-');
  if (p.length == 2) return '${_bulan[int.parse(p[1]) - 1]} ${p[0]}';
  return tanggalPanjang(l);
}

/// Rupiah ringkas untuk sumbu: 1,2 jt / 850 rb.
String _ringkas(double v) {
  final a = v.abs();
  final tanda = v < 0 ? '-' : '';
  if (a >= 1e9) return '$tanda${(a / 1e9).toStringAsFixed(a % 1e9 == 0 ? 0 : 1)} M';
  if (a >= 1e6) return '$tanda${(a / 1e6).toStringAsFixed(a % 1e6 == 0 ? 0 : 1)} jt';
  if (a >= 1e3) return '$tanda${(a / 1e3).round()} rb';
  return '$tanda${a.round()}';
}

/// Grafik garis Laporan. "Semua" = Pendapatan + Laba Kotor (sama-sama Rupiah, satu sumbu);
/// tooltip selalu memuat keempat angka titik itu.
class GrafikLaporan extends StatelessWidget {
  final List<TitikGrafik> data;
  final SeriGrafik seri;

  const GrafikLaporan({super.key, required this.data, required this.seri});

  bool get _rupiah => seri == SeriGrafik.semua || seri == SeriGrafik.pendapatan || seri == SeriGrafik.labaKotor;

  List<SeriGrafik> get _garis =>
      seri == SeriGrafik.semua ? const [SeriGrafik.pendapatan, SeriGrafik.labaKotor] : [seri];

  @override
  Widget build(BuildContext context) {
    if (data.isEmpty) return const SizedBox.shrink();
    final garis = _garis;
    var maxY = 0.0, minY = 0.0;
    for (final t in data) {
      for (final s in garis) {
        final v = t.nilai(s).toDouble();
        if (v > maxY) maxY = v;
        if (v < minY) minY = v;
      }
    }
    if (maxY == 0 && minY == 0) maxY = _rupiah ? 100000 : 5;
    final pad = (maxY - minY) * 0.1;
    final langkahX = (data.length / 8).ceil().clamp(1, 1000);

    final chart = LineChart(
      LineChartData(
        minY: minY < 0 ? minY - pad : 0,
        maxY: maxY + pad,
        clipData: const FlClipData.all(),
        gridData: FlGridData(
          drawVerticalLine: false,
          getDrawingHorizontalLine: (_) => const FlLine(color: AppColors.border, strokeWidth: 1),
        ),
        borderData: FlBorderData(
          show: true,
          border: const Border(bottom: BorderSide(color: AppColors.border)),
        ),
        titlesData: FlTitlesData(
          topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          leftTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 56,
              getTitlesWidget: (v, meta) {
                if (v == meta.max || v == meta.min && v != 0) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Text(_rupiah ? _ringkas(v) : angka(v.round()),
                      textAlign: TextAlign.right, style: const TextStyle(fontSize: 11, color: AppColors.textMuted)),
                );
              },
            ),
          ),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 26,
              interval: 1,
              getTitlesWidget: (v, meta) {
                final i = v.round();
                if (i != v || i < 0 || i >= data.length || i % langkahX != 0) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(_labelSumbu(data[i].label),
                      style: const TextStyle(fontSize: 11, color: AppColors.textMuted)),
                );
              },
            ),
          ),
        ),
        lineTouchData: LineTouchData(
          getTouchedSpotIndicator: (bar, idx) => [
            for (final _ in idx)
              TouchedSpotIndicatorData(
                const FlLine(color: AppColors.textMuted, strokeWidth: 1, dashArray: [4, 4]),
                FlDotData(
                  getDotPainter: (s, p, b, i) => FlDotCirclePainter(
                    radius: 4.5,
                    color: b.color ?? AppColors.accent,
                    strokeWidth: 2,
                    strokeColor: AppColors.surface,
                  ),
                ),
              ),
          ],
          touchTooltipData: LineTouchTooltipData(
            tooltipBgColor: const Color(0xFF1F2937),
            tooltipRoundedRadius: 6,
            fitInsideHorizontally: true,
            fitInsideVertically: true,
            maxContentWidth: 220,
            getTooltipItems: (spots) => [
              for (var k = 0; k < spots.length; k++) k == 0 ? _tooltip(data[spots[k].x.round()]) : null,
            ],
          ),
        ),
        lineBarsData: [
          for (final s in garis)
            LineChartBarData(
              spots: [for (var i = 0; i < data.length; i++) FlSpot(i.toDouble(), data[i].nilai(s).toDouble())],
              color: _warna[s],
              barWidth: 2,
              isCurved: false,
              dotData: FlDotData(
                  show: data.length <= 31,
                  getDotPainter: (s, p, b, i) => FlDotCirclePainter(
                      radius: 2.5,
                      color: b.color ?? AppColors.accent,
                      strokeWidth: 0,
                      strokeColor: Colors.transparent)),
            ),
        ],
      ),
      duration: const Duration(milliseconds: 200),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (garis.length > 1)
          Padding(
            padding: const EdgeInsets.only(bottom: 10, left: 56),
            child: Wrap(spacing: 18, children: [for (final s in garis) _Legenda(s.label, _warna[s]!)]),
          ),
        Expanded(child: chart),
      ],
    );
  }

  LineTooltipItem _tooltip(TitikGrafik t) {
    const isi = TextStyle(color: Color(0xFFE5E7EB), fontSize: 12, height: 1.5, fontWeight: FontWeight.w400);
    return LineTooltipItem(
      '${_labelPanjang(t.label)}\n',
      const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w600, height: 1.6),
      textAlign: TextAlign.left,
      children: [
        TextSpan(text: 'Pendapatan   ${rupiahTanda(t.pendapatan)}\n', style: isi),
        TextSpan(text: 'Laba kotor   ${rupiahTanda(t.labaKotor)}\n', style: isi),
        TextSpan(text: 'Pembeli   ${angka(t.pembeli)} nota\n', style: isi),
        TextSpan(text: 'Item   ${angka(t.item)} barang', style: isi),
      ],
    );
  }
}

class _Legenda extends StatelessWidget {
  final String label;
  final Color warna;

  const _Legenda(this.label, this.warna);

  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
              width: 14, height: 3, decoration: BoxDecoration(color: warna, borderRadius: BorderRadius.circular(2))),
          const SizedBox(width: 6),
          Text(label, style: const TextStyle(fontSize: 12.5, color: AppColors.textSecondary)),
        ],
      );
}
