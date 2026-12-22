import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart' hide Caption;

import 'photo_edit.dart';
import 'sound_edit.dart' show soundRate;
import 'video_edit.dart';
import 'video_paint.dart';
import 'video_store.dart';

/// Shows the frames of an edit without its sound: that plays on its own, and
/// the pictures keep up with it. The next clip waits ready behind the one
/// that is seen, so there is no gap between them.
class StagePlayer extends ChangeNotifier {
  final VideoStore store;
  StagePlayer(this.store);

  _Slot? _now, _next;
  ({VideoEdit edit, int t, bool playing})? _want;
  bool _busy = false, _gone = false;

  /// The clip whose frame is seen.
  int clip = 0;

  VideoPlayerController? get controller => _now?.c;

  /// Whether the frame on the screen is of the clip [i] of [edit].
  bool shows(VideoEdit edit, int i) {
    final s = _now;
    final c = edit.line[i];
    if (c.photo) return true;
    return s != null && s.path == store.placeOf(c, c.from)?.file.path;
  }

  /// Asks for the frame at [t]; the last ask counts.
  void want(VideoEdit edit, int t, {required bool playing}) {
    _want = (edit: edit, t: t, playing: playing);
    if (!_busy) unawaited(_work());
  }

  Future<void> _work() async {
    _busy = true;
    while (!_gone) {
      final w = _want;
      if (w == null) break;
      _want = null;
      try {
        await _to(w.edit, w.t, w.playing);
      } catch (_) {
        // The next ask may do better.
      }
    }
    _busy = false;
  }

  /// Completes when nothing is being done.
  Future<void> settle() async {
    while (_busy && !_gone) {
      await Future<void>.delayed(const Duration(milliseconds: 15));
    }
  }

  Future<void> _to(VideoEdit edit, int t, bool playing) async {
    final i = edit.clipAt(t), c = edit.line[i];
    final start = edit.starts[i];
    if (i != clip) {
      clip = i;
      notifyListeners();
    }
    if (c.photo) {
      await _now?.pause();
      if (playing) await _ready(edit, i + 1);
      return;
    }
    final seen = c.seen(t - start);
    final place = store.placeOf(c, seen.at);
    if (place == null) return;
    final to = _time(place.at);
    if (_now?.path != place.file.path || (_now!.away(to) && _near(place, to))) {
      if (_near(place, to)) {
        final s = _now;
        _now = _next;
        _next = s;
        await s?.pause();
      } else if (_now?.path != place.file.path) {
        final had = _next?.path == place.file.path ? _next : null;
        final s = had ?? await _open(place.file);
        if (had == null) await _next?.close();
        _next = _now;
        _now = s;
        await _next?.pause();
      }
      if (_gone) return;
      notifyListeners();
    }
    final s = _now!;
    if (!playing) {
      await s.pause();
      await s.seek(to);
      return;
    }
    await s.play(to, seen.speed);
    // Soon the next one.
    if (edit.starts[i + 1] - t < soundRate * 3) await _ready(edit, i + 1);
  }

  bool _near(({File file, int at}) p, Duration to) =>
      _next != null && _next!.path == p.file.path && !_next!.away(to);

  /// Not after the last frame.
  Duration _time(int at) => Duration(microseconds: usOf(math.max(0, at)));

  Future<void> _ready(VideoEdit edit, int i) async {
    if (i >= edit.line.length) return;
    final c = edit.line[i];
    if (c.photo || (i > 0 && edit.line[i - 1].goesInto(c))) return;
    final place = store.placeOf(c, c.seen(0).at);
    if (place == null) return;
    final to = _time(place.at);
    if (_next?.path != place.file.path) {
      await _next?.close();
      _next = null;
      final s = await _open(place.file);
      if (_gone) return s.close();
      _next = s;
    }
    if (_next!.away(to)) await _next!.seek(to);
  }

  Future<_Slot> _open(File f) async {
    final c = VideoPlayerController.file(f);
    await c.initialize();
    await c.setVolume(0);
    return _Slot(f.path, c);
  }

  @override
  void dispose() {
    _gone = true;
    unawaited(_now?.close());
    unawaited(_next?.close());
    super.dispose();
  }
}

class _Slot {
  final String path;
  final VideoPlayerController c;
  Duration _at = Duration.zero;
  double _speed = 1;
  bool _plays = false;
  final _watch = Stopwatch();
  _Slot(this.path, this.c);

  /// Where it should be by now.
  Duration get _guess => _at + _watch.elapsed * _speed;

  bool away(Duration to) =>
      (_guess - to).abs() > const Duration(milliseconds: 350);

  Future<void> pause() async {
    if (!_plays) return;
    _plays = false;
    _at = _guess;
    _watch
      ..stop()
      ..reset();
    await c.pause();
  }

  Future<void> seek(Duration to) async {
    if (to == _at && !_plays) return;
    _at = to;
    _watch.reset();
    await c.seekTo(to);
  }

  DateTime _checked = DateTime(0);

  Future<void> play(Duration to, double speed) async {
    if (speed != _speed) {
      _at = _guess;
      _watch.reset();
      _speed = speed;
      await c.setPlaybackSpeed(speed);
    }
    if (!_plays) {
      if (away(to)) await seek(to);
      _plays = true;
      _at = to;
      _watch
        ..reset()
        ..start();
      _checked = DateTime.now();
      await c.play();
      return;
    }
    if (away(to)) {
      await seek(to);
      _checked = DateTime.now();
      return;
    }
    // Now and then: where it really is.
    final now = DateTime.now();
    if (now.difference(_checked) > const Duration(milliseconds: 700)) {
      _checked = now;
      final p = await c.position;
      if (p == null) return;
      if ((p - to).abs() > const Duration(milliseconds: 180) * _speed) {
        await c.seekTo(to);
      }
      _at = to;
      _watch.reset();
    }
  }

  Future<void> close() async {
    _plays = false;
    await c.dispose();
  }
}

/// The frame of an edit at a moment, as it will be saved.
class VideoStage extends StatefulWidget {
  final VideoEdit edit;
  final int t;
  final StagePlayer player;
  final VideoStore store;
  final VideoPaint paint;

  /// Without colours, captions and changes, for comparing.
  final bool plain;

  /// The clip whose whole frame is shown, to choose what is kept of it.
  final int? whole;
  final Caption? picked;
  const VideoStage({
    super.key,
    required this.edit,
    required this.t,
    required this.player,
    required this.store,
    required this.paint,
    this.plain = false,
    this.whole,
    this.picked,
  });

  @override
  State<VideoStage> createState() => _VideoStageState();
}

class _VideoStageState extends State<VideoStage> {
  /// Last frames of clips, for changes between them.
  final _stills = <(Clip, ui.Image)>[];
  final _asked = <Clip>[];

  ui.Image? _still(Clip c) {
    for (final (k, img) in _stills) {
      if (identical(k, c)) return img;
    }
    if (!_asked.any((k) => identical(k, c))) {
      _asked.add(c);
      if (_asked.length > 20) _asked.removeAt(0);
      widget.store.lastFrame(c).then((img) {
        if (img == null || !mounted) return;
        setState(() {
          _stills.add((c, img));
          if (_stills.length > 6) _stills.removeAt(0);
        });
      }).ignore();
    }
    return null;
  }

  Widget _frame(Clip c, Size out) {
    final size = widget.store.sizeOf(c);
    final r = VideoPaint.wholeRect(c, size, out);
    Widget w;
    if (c.photo) {
      final p = widget.store.photos[c.src];
      w = p == null
          ? const SizedBox()
          : RawImage(
              image: p,
              fit: BoxFit.fill,
              filterQuality: FilterQuality.medium,
            );
    } else {
      final v = widget.player.controller;
      w = v == null || !widget.player.shows(widget.edit, widget.player.clip)
          ? const SizedBox()
          : VideoPlayer(v);
    }
    final t = widget.plain ? null : widget.paint.table(c.look);
    if (t != null) {
      w = VideoPaint.canFilter
          ? ImageFiltered(imageFilter: widget.paint.filter(t), child: w)
          : ColorFiltered(colorFilter: t.matrix, child: w);
    }
    w = RotatedBox(quarterTurns: c.turns, child: w);
    if (c.flip) w = Transform.flip(flipX: true, child: w);
    return ClipRect(
      clipper: _Only(c.placed(size, out)),
      child: Stack(
        children: [Positioned.fromRect(rect: r, child: w)],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final out = box.biggest;
      final i = widget.player.clip.clamp(0, widget.edit.line.length - 1);
      var c = widget.edit.line[i];
      if (widget.whole != null) {
        c = c.copyWith(crop: const Rect.fromLTRB(0, 0, 1, 1), fill: false);
      }
      return ColoredBox(
        color: Colors.black,
        child: Stack(
          fit: StackFit.expand,
          children: [
            _frame(c, out),
            if (!widget.plain && widget.whole == null)
              IgnorePointer(
                child: CustomPaint(
                  painter: _Covers(
                    widget.edit,
                    widget.t,
                    widget.paint,
                    _still,
                    widget.picked,
                  ),
                ),
              ),
          ],
        ),
      );
    },
  );
}

class _Only extends CustomClipper<Rect> {
  final Rect r;
  const _Only(this.r);
  @override
  Rect getClip(Size size) => r.intersect(Offset.zero & size);
  @override
  bool shouldReclip(_Only old) => old.r != r;
}

class _Covers extends CustomPainter {
  final VideoEdit edit;
  final int t;
  final VideoPaint paints;
  final ui.Image? Function(Clip c) still;
  final Caption? picked;
  _Covers(this.edit, this.t, this.paints, this.still, this.picked)
    : super(repaint: paints);

  @override
  void paint(Canvas canvas, Size size) {
    paints.covers(canvas, size, coversOf(edit), t, (canvas, k) {
      final c = edit.line[k], img = still(c);
      if (img != null) {
        paints.frame(canvas, size, c, img, paints.table(c.look));
      }
    }, always: picked);
    final l = picked?.layer;
    if (l == null) return;
    final s = paints.layerSize(l, size);
    canvas.save();
    canvas.translate(l.at.dx * size.width, l.at.dy * size.width);
    canvas.rotate(l.angle);
    final r = Rect.fromCenter(
      center: Offset.zero,
      width: s.width + 8,
      height: s.height + 8,
    );
    canvas.drawRect(
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..color = Colors.black45,
    );
    canvas.drawRect(
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..color = Colors.white,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Covers old) => true;
}

/// The frame drawn over a clip to choose what is kept of it: dragged by its
/// corners, sides and middle.
class CropFrame extends StatefulWidget {
  final Rect crop;

  /// Where the whole turned frame is on the screen.
  final Rect at;
  final double? ratio;
  final ValueChanged<Rect> onChanged;
  final VoidCallback onEnd;
  const CropFrame({
    super.key,
    required this.crop,
    required this.at,
    this.ratio,
    required this.onChanged,
    required this.onEnd,
  });

  /// The biggest rectangle of [ratio] in the middle of a frame.
  static Rect fit(double ratio, Size frame) {
    final k = ratio * frame.height / frame.width;
    final w = k > 1 ? 1.0 : k, h = k > 1 ? 1 / k : 1.0;
    return Rect.fromCenter(center: const Offset(0.5, 0.5), width: w, height: h);
  }

  @override
  State<CropFrame> createState() => _CropFrameState();
}

class _CropFrameState extends State<CropFrame> {
  /// Which sides are held: -1 left/top, 1 right/bottom, 0 neither.
  int _x = 0, _y = 0;
  bool _all = false;
  late Rect _from;
  late Offset _start;

  Rect get _box {
    final a = widget.at, c = widget.crop;
    return Rect.fromLTRB(
      a.left + c.left * a.width,
      a.top + c.top * a.height,
      a.left + c.right * a.width,
      a.top + c.bottom * a.height,
    );
  }

  void _down(Offset p) {
    final b = _box;
    const near = 34.0;
    int side(double v, double lo, double hi) {
      final a = (v - lo).abs(), z = (v - hi).abs();
      return math.min(a, z) > near ? 0 : (a <= z ? -1 : 1);
    }

    _x = side(p.dx, b.left, b.right);
    _y = side(p.dy, b.top, b.bottom);
    _all = _x == 0 && _y == 0;
    _from = widget.crop;
    _start = p;
  }

  void _move(Offset p) {
    final dx = (p.dx - _start.dx) / widget.at.width;
    final dy = (p.dy - _start.dy) / widget.at.height;
    const least = 0.08;
    final f = _from;
    if (_all) {
      final o = Offset(
        dx.clamp(-f.left, 1 - f.right),
        dy.clamp(-f.top, 1 - f.bottom),
      );
      return widget.onChanged(f.shift(o));
    }
    var l = f.left, t = f.top, r = f.right, b = f.bottom;
    if (_x < 0) l = (l + dx).clamp(0, r - least);
    if (_x > 0) r = (r + dx).clamp(l + least, 1);
    if (_y < 0) t = (t + dy).clamp(0, b - least);
    if (_y > 0) b = (b + dy).clamp(t + least, 1);
    final want = widget.ratio;
    if (want != null) {
      final k = want * widget.at.height / widget.at.width;
      if (_x != 0) {
        // The height follows the width, from the side not held.
        var h = (r - l) / k;
        final double room = _y < 0
            ? b
            : _y > 0
            ? 1 - t
            : 2 * math.min((t + b) / 2, 1.0 - (t + b) / 2);
        if (h > room) {
          h = room;
          _x < 0 ? l = r - h * k : r = l + h * k;
        }
        if (_y < 0) {
          t = b - h;
        } else if (_y > 0) {
          b = t + h;
        } else {
          final m = (t + b) / 2;
          t = m - h / 2;
          b = m + h / 2;
        }
      } else {
        var w = (b - t) * k;
        final m = (l + r) / 2, room = 2.0 * math.min(m, 1.0 - m);
        if (w > room) {
          w = room;
          _y < 0 ? t = b - w / k : b = t + w / k;
        }
        l = m - w / 2;
        r = m + w / 2;
      }
    }
    widget.onChanged(Rect.fromLTRB(l, t, r, b));
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    key: const Key('cropFrame'),
    behavior: HitTestBehavior.opaque,
    dragStartBehavior: DragStartBehavior.down,
    onPanDown: (d) => _down(d.localPosition),
    onPanUpdate: (d) => _move(d.localPosition),
    onPanEnd: (_) => widget.onEnd(),
    onPanCancel: widget.onEnd,
    child: CustomPaint(painter: _CropPainter(_box), size: Size.infinite),
  );
}

class _CropPainter extends CustomPainter {
  final Rect r;
  const _CropPainter(this.r);
  @override
  void paint(Canvas c, Size size) {
    c.drawPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(Offset.zero & size)
        ..addRect(r),
      Paint()..color = Colors.black54,
    );
    final thin = Paint()
      ..color = Colors.white54
      ..strokeWidth = 0.7;
    for (final k in const [1 / 3, 2 / 3]) {
      final x = r.left + r.width * k, y = r.top + r.height * k;
      c.drawLine(Offset(x, r.top), Offset(x, r.bottom), thin);
      c.drawLine(Offset(r.left, y), Offset(r.right, y), thin);
    }
    c.drawRect(
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = Colors.white,
    );
    final thick = Paint()
      ..color = Colors.white
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    for (final p in [r.topLeft, r.topRight, r.bottomLeft, r.bottomRight]) {
      final sx = p.dx == r.left ? 1 : -1, sy = p.dy == r.top ? 1 : -1;
      c.drawLine(p, p + Offset(16.0 * sx, 0), thick);
      c.drawLine(p, p + Offset(0, 16.0 * sy), thick);
    }
  }

  @override
  bool shouldRepaint(_CropPainter old) => old.r != r;
}

/// Turns [crop] along with a quarter turn of its frame.
Rect turnedCrop(Rect c) =>
    Rect.fromLTRB(1 - c.bottom, c.left, 1 - c.top, c.right);

/// The layer moved by two fingers or one.
Layer moveLayer(Layer l, Offset by, double scale, double turn) => l.copyWith(
  at: l.at + by,
  size: (l.size * scale).clamp(0.01, 2.0),
  angle: l.angle + turn,
);
