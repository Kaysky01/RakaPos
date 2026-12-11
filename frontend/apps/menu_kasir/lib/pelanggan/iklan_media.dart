import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_player/video_player.dart';

import '../providers/auth_provider.dart';
import '../services/api_service.dart';

/// Satu gambar / video iklan (Pengaturan Tampilan Penjualan, PDF hal. 61 & 73).
class IklanMedia {
  final String id;
  final String posisi; // atas | tengah | bawah | penjualan
  final Uint8List? gambar;

  /// File video di folder temp komputer ini (video tidak disimpan di memori).
  final String? video;

  const IklanMedia({required this.id, required this.posisi, this.gambar, this.video});
}

/// Mengambil daftar iklan lalu isi yang belum ada di cache. Video ditulis ke folder temp sekali saja
/// (nama file = id, isinya tidak pernah berubah), jadi tidak diunduh ulang setiap muat.
class PemuatIklan {
  final ApiService api;
  final Map<String, IklanMedia> _cache = {};

  PemuatIklan(this.api);

  /// [posisi] null = semua posisi.
  Future<List<IklanMedia>> muat({String? posisi}) async {
    final daftar =
        (await api.get('/iklan', query: {if (posisi != null) 'posisi': posisi}) as List).cast<Map<String, dynamic>>();
    final out = <IklanMedia>[];
    for (final j in daftar) {
      final id = j['id'] as String;
      var m = _cache[id];
      if (m == null) {
        final p = j['posisi'] as String? ?? 'tengah';
        if (j['video'] == true) {
          final f = File('${Directory.systemTemp.path}${Platform.pathSeparator}rakapos_iklan_$id.mp4');
          if (!await f.exists() || await f.length() != (j['ukuran'] as num?)?.toInt()) {
            final d = await api.get('/iklan/$id') as Map<String, dynamic>;
            await f.writeAsBytes(base64Decode(d['base64'] as String), flush: true);
          }
          m = IklanMedia(id: id, posisi: p, video: f.path);
        } else {
          final d = await api.get('/iklan/$id') as Map<String, dynamic>;
          m = IklanMedia(id: id, posisi: p, gambar: base64Decode(d['base64'] as String));
        }
        _cache[id] = m;
      }
      out.add(m);
    }
    final ada = out.map((m) => m.id).toSet();
    _cache.removeWhere((id, _) => !ada.contains(id));
    return out;
  }
}

/// Memutar daftar iklan bergantian: gambar tampil [detik] detik, video diputar sampai selesai (tanpa suara).
/// Satu-satunya video diputar berulang.
class RotasiIklan extends StatefulWidget {
  final List<IklanMedia> isi;
  final int detik;
  final BoxFit fit;

  const RotasiIklan({super.key, required this.isi, this.detik = 30, this.fit = BoxFit.cover});

  @override
  State<RotasiIklan> createState() => _RotasiIklanState();
}

class _RotasiIklanState extends State<RotasiIklan> {
  int _ke = 0;
  Timer? _timer;
  VideoPlayerController? _video;
  String? _videoId;

  IklanMedia? get _sekarang => widget.isi.isEmpty ? null : widget.isi[_ke % widget.isi.length];

  @override
  void initState() {
    super.initState();
    _mulai();
  }

  @override
  void didUpdateWidget(RotasiIklan lama) {
    super.didUpdateWidget(lama);
    final berubah = lama.detik != widget.detik ||
        lama.isi.length != widget.isi.length ||
        !Iterable.generate(widget.isi.length).every((i) => lama.isi[i].id == widget.isi[i].id);
    if (berubah) {
      if (_ke >= widget.isi.length) _ke = 0;
      _mulai();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _video?.dispose();
    super.dispose();
  }

  void _lanjut() {
    if (!mounted || widget.isi.length < 2) return;
    setState(() => _ke = (_ke + 1) % widget.isi.length);
    _mulai();
  }

  Future<void> _mulai() async {
    _timer?.cancel();
    final m = _sekarang;
    if (m?.video == null) {
      _lepasVideo();
      if (widget.isi.length > 1) _timer = Timer(Duration(seconds: widget.detik), _lanjut);
      return;
    }
    if (_videoId == m!.id && _video != null) return;
    _lepasVideo();
    final c = VideoPlayerController.file(File(m.video!));
    _video = c;
    _videoId = m.id;
    try {
      await c.initialize();
      await c.setVolume(0);
      await c.setLooping(widget.isi.length == 1);
      c.addListener(() {
        final v = c.value;
        if (v.isInitialized && !v.isLooping && v.duration > Duration.zero && v.position >= v.duration && !v.isPlaying) {
          if (identical(_video, c)) _lanjut();
        }
      });
      await c.play();
      if (mounted) setState(() {});
    } catch (_) {
      // Video tidak bisa diputar di komputer ini: lewati seperti gambar.
      if (identical(_video, c)) {
        _lepasVideo();
        if (widget.isi.length > 1) _timer = Timer(const Duration(seconds: 3), _lanjut);
      }
    }
  }

  void _lepasVideo() {
    final v = _video;
    _video = null;
    _videoId = null;
    v?.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final m = _sekarang;
    if (m == null) return const SizedBox.shrink();
    final Widget isi;
    final v = _video;
    if (m.video != null) {
      isi = v != null && v.value.isInitialized
          ? FittedBox(
              key: ValueKey(m.id),
              fit: widget.fit,
              clipBehavior: Clip.hardEdge,
              child: SizedBox(width: v.value.size.width, height: v.value.size.height, child: VideoPlayer(v)),
            )
          : Container(key: ValueKey(m.id), color: Colors.black);
    } else {
      isi = Image.memory(m.gambar!,
          key: ValueKey(m.id), fit: widget.fit, width: double.infinity, height: double.infinity, gaplessPlayback: true);
    }
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 600),
      transitionBuilder: (child, anim) => SlideTransition(
        position: Tween(begin: const Offset(1, 0), end: Offset.zero).animate(anim),
        child: child,
      ),
      child: SizedBox.expand(key: ValueKey('k${m.id}'), child: isi),
    );
  }
}

/// "Gambar Tampilan di layar penjualan" (PDF hal. 73): banner tetap di atas layar penjualan karyawan.
/// Tidak tampil sama sekali kalau belum ada gambar.
class BannerPenjualan extends ConsumerStatefulWidget {
  final int detik;

  const BannerPenjualan({super.key, this.detik = 30});

  @override
  ConsumerState<BannerPenjualan> createState() => _BannerPenjualanState();
}

class _BannerPenjualanState extends ConsumerState<BannerPenjualan> {
  late final _pemuat = PemuatIklan(ref.read(apiServiceProvider));
  List<IklanMedia> _isi = const [];
  Timer? _ulang;

  @override
  void initState() {
    super.initState();
    _muat();
    _ulang = Timer.periodic(const Duration(seconds: 60), (_) => _muat());
  }

  @override
  void dispose() {
    _ulang?.cancel();
    super.dispose();
  }

  Future<void> _muat() async {
    try {
      final d = await _pemuat.muat(posisi: 'penjualan');
      if (mounted) setState(() => _isi = d);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    if (_isi.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: SizedBox(height: 72, child: RotasiIklan(isi: _isi, detik: widget.detik)),
      ),
    );
  }
}
