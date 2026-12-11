import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../theme/app_theme.dart';
import '../util/perangkat.dart';

/// Skala tampilan seluruh aplikasi, disimpan per komputer.
final zoomProvider = StateNotifierProvider<ZoomNotifier, double>((ref) => ZoomNotifier());

class ZoomNotifier extends StateNotifier<double> {
  static const min = 0.7;
  static const max = 1.3;
  static const langkah = 0.1;

  ZoomNotifier() : super(1) {
    Perangkat.zoom().then((z) => state = z);
  }

  void ubah(double delta) => _set(((state + delta) * 10).round() / 10);
  void reset() => _set(1);

  void _set(double z) {
    state = z.clamp(min, max);
    Perangkat.setZoom(state);
  }
}

/// Dipakai di `MaterialApp.builder`: menskalakan seluruh UI (bukan hanya teks)
/// supaya tata letak tabel tetap sama saat diperkecil/diperbesar.
Widget zoomBuilder(WidgetRef ref, BuildContext context, Widget? child) {
  final z = ref.watch(zoomProvider);
  if (child == null || z == 1) return child ?? const SizedBox.shrink();
  final mq = MediaQuery.of(context);
  final ukuran = mq.size / z;
  return MediaQuery(
    data: mq.copyWith(size: ukuran),
    child: ClipRect(
      child: OverflowBox(
        alignment: Alignment.topLeft,
        minWidth: ukuran.width,
        maxWidth: ukuran.width,
        minHeight: ukuran.height,
        maxHeight: ukuran.height,
        child: Transform.scale(scale: z, alignment: Alignment.topLeft, child: child),
      ),
    ),
  );
}

/// Tombol − 100% + untuk topbar.
class TombolZoom extends ConsumerWidget {
  final bool gelap;

  const TombolZoom({super.key, this.gelap = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final z = ref.watch(zoomProvider);
    final n = ref.read(zoomProvider.notifier);
    final warna = gelap ? Colors.white : AppColors.textSecondary;
    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: gelap ? Colors.white24 : AppColors.border),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: 'Perkecil tampilan',
            visualDensity: VisualDensity.compact,
            onPressed: z > ZoomNotifier.min ? () => n.ubah(-ZoomNotifier.langkah) : null,
            icon: Icon(Icons.zoom_out, size: 18, color: warna),
          ),
          InkWell(
            onTap: n.reset,
            child: SizedBox(
              width: 44,
              child: Text('${(z * 100).round()}%',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: warna)),
            ),
          ),
          IconButton(
            tooltip: 'Perbesar tampilan',
            visualDensity: VisualDensity.compact,
            onPressed: z < ZoomNotifier.max ? () => n.ubah(ZoomNotifier.langkah) : null,
            icon: Icon(Icons.zoom_in, size: 18, color: warna),
          ),
        ],
      ),
    );
  }
}
