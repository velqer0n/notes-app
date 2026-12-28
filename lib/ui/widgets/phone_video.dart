/// A video of the phone played before it is taken into a note.
library;

import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import '../../services/platform_services.dart' show PhoneMedia;
import '../phone_gallery.dart' show PhoneThumb, readable;
import '../theme.dart';
import 'now_playing.dart';

/// 1:05, 1:02:03.
String lengthOf(Duration d) {
  final s = d.inSeconds;
  final tail = (s % 60).toString().padLeft(2, '0');
  final h = s ~/ 3600;
  return h > 0
      ? '$h:${((s ~/ 60) % 60).toString().padLeft(2, '0')}:$tail'
      : '${s ~/ 60}:$tail';
}

/// Its first frame until it is asked to play; nothing is copied for it.
class PhoneVideo extends StatefulWidget {
  final PhoneMedia media;
  const PhoneVideo(this.media, {super.key});

  @override
  State<PhoneVideo> createState() => _PhoneVideoState();
}

class _PhoneVideoState extends State<PhoneVideo> with WidgetsBindingObserver {
  VideoPlayerController? _c;
  bool _loading = false, _bad = false;
  double? _drag;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_c?.dispose());
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) unawaited(_c?.pause());
  }

  Future<VideoPlayerController?> _open() async {
    final m = widget.media;
    final ways = [
      if (await readable(m)) () => VideoPlayerController.file(File(m.path)),
      if (Platform.isAndroid)
        () => VideoPlayerController.contentUri(
          Uri.parse('content://media/external/video/media/${m.id}'),
        ),
    ];
    for (final way in ways) {
      final c = way();
      try {
        await c.initialize();
        return c;
      } catch (_) {
        await c.dispose();
      }
    }
    return null;
  }

  Future<void> _toggle() async {
    if (_loading) return;
    var c = _c;
    if (c == null) {
      setState(() {
        _loading = true;
        _bad = false;
      });
      c = await _open();
      if (!mounted) return await c?.dispose();
      setState(() {
        _loading = false;
        _bad = c == null;
        _c = c;
      });
      if (c == null) return;
    }
    final v = c.value;
    if (v.isPlaying) return c.pause();
    unawaited(NowPlaying.instance.pause());
    if (v.position >= v.duration) await c.seekTo(Duration.zero);
    await c.play();
  }

  Widget _line(VideoPlayerController c, VideoPlayerValue v) {
    final max = v.duration.inMilliseconds.toDouble();
    final at = (_drag ?? v.position.inMilliseconds.toDouble()).clamp(0.0, max);
    const style = TextStyle(color: Colors.white, fontSize: 13);
    return Row(
      children: [
        const SizedBox(width: 12),
        Text(lengthOf(Duration(milliseconds: at.round())), style: style),
        Expanded(
          child: Slider(
            key: const Key('phoneVideoLine'),
            value: at,
            max: max > 0 ? max : 1,
            onChanged: max > 0 ? (x) => setState(() => _drag = x) : null,
            onChangeEnd: (x) async {
              await c.seekTo(Duration(milliseconds: x.round()));
              if (mounted) setState(() => _drag = null);
            },
          ),
        ),
        Text(lengthOf(v.duration), style: style),
        const SizedBox(width: 12),
      ],
    );
  }

  Widget _face(Widget picture, {required bool playing, Widget? line}) => Stack(
    children: [
      Positioned.fill(
        child: GestureDetector(
          key: const Key('phoneVideo'),
          behavior: HitTestBehavior.opaque,
          onTap: _toggle,
          child: Center(child: picture),
        ),
      ),
      if (!playing)
        Center(
          child: IgnorePointer(
            child: _loading
                ? const CircularProgressIndicator()
                : const Icon(
                    Icons.play_circle,
                    color: Colors.white70,
                    size: 72,
                  ),
          ),
        ),
      if (_bad)
        Align(
          alignment: const Alignment(0, 0.4),
          child: Text(
            'Видео не открылось',
            style: TextStyle(color: NColors.danger),
          ),
        ),
      if (line != null)
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: SafeArea(top: false, child: line),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final c = _c;
    if (c == null) {
      return _face(
        PhoneThumb(widget.media, side: 1600, fit: BoxFit.contain),
        playing: false,
      );
    }
    return ValueListenableBuilder(
      valueListenable: c,
      builder: (_, v, _) => _face(
        AspectRatio(aspectRatio: v.aspectRatio, child: VideoPlayer(c)),
        playing: v.isPlaying,
        line: _line(c, v),
      ),
    );
  }
}
