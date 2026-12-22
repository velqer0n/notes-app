import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import 'photo_edit.dart';
import 'photo_paint.dart';
import 'sound_edit.dart' show soundRate;
import 'video_edit.dart';

/// Tones that look at the pixels around, which a table of colours cannot:
/// they are not offered for a video. Darker corners are drawn over it.
const _around = {Tone.sharp, Tone.clarity, Tone.vignette, Tone.grain};

/// The tones that can be changed in a video.
final videoTones = [
  for (final t in Tone.values)
    if (t == Tone.vignette || !_around.contains(t)) t,
];

/// The colours of a [Look] as a table.
class ColorTable {
  final ui.Image image;
  final Uint8List bytes;

  /// About the same, for screens that cannot take the table.
  final ColorFilter matrix;
  const ColorTable(this.image, this.bytes, this.matrix);

  static const side = 32;
}

/// Draws frames of a video the way they are saved, and all that lies over
/// them.
class VideoPaint extends ChangeNotifier {
  final PhotoRenderer _layers;
  final ui.FragmentProgram _program;
  VideoPaint._(this._layers, this._program);

  /// Pictures laid over the video, by their key.
  Map<String, ui.Image> get pictures => _layers.pictures;

  static ui.FragmentProgram? _loaded;
  static ui.Image? _identity;

  static Future<VideoPaint> open() async {
    _loaded ??= await ui.FragmentProgram.fromAsset('shaders/video.frag');
    final b = Uint8List(4);
    return VideoPaint._(
      await PhotoRenderer.open(await _image(b, 1, 1)),
      _loaded!,
    );
  }

  static Future<ui.Image> _image(Uint8List rgba, int w, int h) {
    final done = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      rgba,
      w,
      h,
      ui.PixelFormat.rgba8888,
      done.complete,
    );
    return done.future;
  }

  // -------------------------------------------------------------- colours

  final _tables = <String, ColorTable>{};
  final _making = <String, Future<ColorTable>>{};
  bool _gone = false;

  @override
  void dispose() {
    _gone = true;
    _layers.dispose();
    super.dispose();
  }

  /// [look] without what is drawn over or cannot be done.
  static Look plain(Look look) => look.copyWith(
    filter: '',
    tones: {
      for (final t in Tone.values)
        if (!_around.contains(t) && look.total(t) != 0) t: look.total(t),
    },
  );

  static String _keyOf(Look look) => jsonEncode(plain(look).toJson());

  /// The table of [look] when it is ready, else it is being made; null also
  /// for a look that changes nothing.
  ColorTable? table(Look look) {
    if (plain(look).isPlain) return null;
    final k = _keyOf(look);
    final t = _tables[k];
    if (t != null) return t;
    unawaited(
      tableOf(look).then((_) {
        if (!_gone) notifyListeners();
      }),
    );
    // While a slider moves: the one before.
    return _last;
  }

  ColorTable? _last;

  Future<ColorTable> tableOf(Look look) => _making.putIfAbsent(
    _keyOf(look),
    () async {
      final k = _keyOf(look);
      const n = ColorTable.side;
      final id = Uint8List(n * n * n * 4);
      for (var i = 0; i < n * n * n; i++) {
        id[i * 4] = i ~/ (n * n) * 255 ~/ (n - 1);
        id[i * 4 + 1] = i ~/ n % n * 255 ~/ (n - 1);
        id[i * 4 + 2] = i % n * 255 ~/ (n - 1);
        id[i * 4 + 3] = 255;
      }
      final src = _identity ??= await _image(id, n, n * n);
      final r = await PhotoRenderer.open(src, flat: true);
      final img = r.shaded(plain(look), w: n, h: n * n);
      final data = await img.toByteData(
        format: ui.ImageByteFormat.rawStraightRgba,
      );
      final b = data!.buffer.asUint8List();
      r.dispose();
      List<double> c(int i) => [for (var k = 0; k < 3; k++) b[i * 4 + k] / 255];
      final o = c(0);
      final x = [c(n * n * (n - 1)), c(n * (n - 1)), c(n - 1)];
      final t = ColorTable(
        await _image(b, n, n * n),
        b,
        ColorFilter.matrix([
          for (var k = 0; k < 3; k++) ...[
            for (final e in x) e[k] - o[k],
            0,
            o[k] * 255,
          ],
          0, 0, 0, 1, 0, //
        ]),
      );
      // Only the last ones are kept: a slider makes many.
      if (_tables.length > 40) {
        _tables.remove(_tables.keys.first);
        _making.remove(_making.keys.first);
      }
      return _last = _tables[k] = t;
    },
  );

  /// The filter for what plays on the screen.
  static bool get canFilter => ui.ImageFilter.isShaderFilterSupported;

  ui.ImageFilter filter(ColorTable t) {
    final f = _program.fragmentShader();
    f.setFloat(2, 1);
    f.setImageSampler(1, t.image, filterQuality: FilterQuality.low);
    return ui.ImageFilter.shader(f);
  }

  // --------------------------------------------------------------- frames

  static final _smooth = Paint()..filterQuality = FilterQuality.medium;

  /// Where the whole turned frame of [c] goes, so that what is kept of it
  /// falls into its place.
  static Rect wholeRect(Clip c, Size frame, Size out) {
    final d = c.placed(frame, out);
    final w = d.width / c.crop.width, h = d.height / c.crop.height;
    return Rect.fromLTWH(
      d.left - c.crop.left * w,
      d.top - c.crop.top * h,
      w,
      h,
    );
  }

  /// Draws [img], a frame of [c], into [out]. [table] changes its colours.
  void frame(Canvas canvas, Size out, Clip c, ui.Image img, ColorTable? table) {
    final size = Size(img.width.toDouble(), img.height.toDouble());
    canvas.save();
    canvas.clipRect(Offset.zero & out);
    canvas.clipRect(c.placed(size, out));
    final r = wholeRect(c, size, out);
    canvas.translate(r.center.dx, r.center.dy);
    if (c.flip) canvas.scale(-1, 1);
    canvas.rotate(c.turns * math.pi / 2);
    final s = c.turns.isOdd ? r.size.flipped : r.size;
    final to = Rect.fromCenter(
      center: Offset.zero,
      width: s.width,
      height: s.height,
    );
    if (table == null) {
      canvas.drawImageRect(img, Offset.zero & size, to, _smooth);
    } else {
      final f = _program.fragmentShader()
        ..setFloat(0, to.width)
        ..setFloat(1, to.height)
        ..setFloat(2, 0)
        ..setImageSampler(0, img, filterQuality: FilterQuality.medium)
        ..setImageSampler(1, table.image, filterQuality: FilterQuality.low);
      canvas.translate(to.left, to.top);
      canvas.drawRect(Offset.zero & to.size, Paint()..shader = f);
      f.dispose();
    }
    canvas.restore();
  }

  // --------------------------------------------------------------- covers

  /// Draws [c] in full strength into a frame of [out]. [still] draws the
  /// last frame of a clip.
  void cover(
    Canvas canvas,
    Size out,
    Cover c,
    void Function(Canvas canvas, int clip) still,
  ) {
    final all = Offset.zero & out;
    if (c.color != null) canvas.drawRect(all, Paint()..color = c.color!);
    if (c.still != null) {
      canvas.drawRect(all, Paint()..color = const Color(0xFF000000));
      still(canvas, c.still!);
    }
    if (c.vignette != 0) {
      final dark = c.vignette > 0;
      final to = (dark ? const Color(0xFF000000) : const Color(0xFFFFFFFF))
          .withValues(alpha: c.vignette.abs() * 0.9);
      canvas.save();
      canvas.scale(out.width, out.height);
      canvas.drawRect(
        const Rect.fromLTWH(0, 0, 1, 1),
        Paint()
          ..shader = ui.Gradient.radial(
            const Offset(0.5, 0.5),
            0.7071,
            [
              for (var i = 0; i <= 8; i++)
                to.withValues(alpha: to.a * _rise(i / 8)),
            ],
            [for (var i = 0; i <= 8; i++) i / 8],
          ),
      );
      canvas.restore();
    }
    if (c.caption != null) _layers.paintLayer(canvas, c.caption!.layer, out);
  }

  /// The same rise as in photos: from 0.35 of the way to the corner.
  static double _rise(double d) {
    final t = ((d - 0.35) / 0.65).clamp(0.0, 1.0);
    return t * t * (3 - 2 * t);
  }

  /// The place a caption takes in a frame of [out], turned not counted.
  Size layerSize(Layer l, Size out) => _layers.layerSize(l, out);

  /// The least place around everything [c] draws: smaller pictures are
  /// quicker to lay over.
  Rect boundsOf(Cover c, Size out) {
    final l = c.caption?.layer;
    if (l == null || !l.movable) return Offset.zero & out;
    final s = layerSize(l, out);
    final cos = math.cos(l.angle).abs(), sin = math.sin(l.angle).abs();
    final pad = l.kind == LayerKind.text ? l.size * out.width * 0.2 : 2;
    final r = Rect.fromCenter(
      center: l.at * out.width,
      width: s.width * cos + s.height * sin + pad * 2,
      height: s.width * sin + s.height * cos + pad * 2,
    ).intersect(Offset.zero & out);
    if (r.width < 1 || r.height < 1) return Rect.zero;
    return Rect.fromLTRB(
      r.left.floorToDouble(),
      r.top.floorToDouble(),
      r.right.ceilToDouble(),
      r.bottom.ceilToDouble(),
    );
  }

  /// Everything over the frame at [t]; [without]: a caption being moved is
  /// drawn even when it is not its time.
  void covers(
    Canvas canvas,
    Size out,
    List<Cover> all,
    int t,
    void Function(Canvas canvas, int clip) still, {
    Caption? always,
  }) {
    for (final c in all) {
      var a = c.seen(t);
      if (always != null && identical(c.caption, always)) a = math.max(a, 0.6);
      if (a <= 0) continue;
      canvas.save();
      canvas.clipRect(Offset.zero & out);
      if (c.slides) canvas.translate(-out.width * c.slid(t), 0);
      if (a < 1) {
        canvas.saveLayer(
          Offset.zero & out,
          Paint()..color = Color.fromRGBO(0, 0, 0, a),
        );
      }
      cover(canvas, out, c, still);
      if (a < 1) canvas.restore();
      canvas.restore();
    }
  }
}

/// Microseconds.
int usOf(int samples) => samples * 1000000 ~/ soundRate;
int samplesOf(int us) => us * soundRate ~/ 1000000;
