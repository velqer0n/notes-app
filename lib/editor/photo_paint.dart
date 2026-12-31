import 'dart:async';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../core/avif.dart';
import 'photo_edit.dart';
import 'smart_cut.dart';

/// Draws a photo with its [PhotoEdit]: on the screen and, bigger, into the
/// file that is saved, by the same code.
class PhotoRenderer extends ChangeNotifier {
  final ui.Image source;

  /// Pictures laid over the photo or behind it, by the key in the edit.
  final Map<String, ui.Image> pictures;
  final ui.FragmentProgram _program;

  /// Every pixel is on its own (a table of colours): what is light or dark
  /// around it does not count.
  final bool flat;

  PhotoRenderer._(this.source, this._program, this.pictures, this.flat);

  static ui.FragmentProgram? _loaded;

  /// Longest side worked with: bigger photos would not fit in memory of
  /// weaker phones several times over.
  static const maxSide = 4096;

  /// Longest side of what is drawn while editing.
  static const previewSide = 1400;

  static Future<PhotoRenderer> open(
    ui.Image source, {
    Map<String, ui.Image>? pictures,
    bool flat = false,
  }) async {
    _loaded ??= await ui.FragmentProgram.fromAsset('shaders/photo.frag');
    return PhotoRenderer._(source, _loaded!, pictures ?? {}, flat);
  }

  /// Decodes [bytes], not longer than [side].
  static Future<ui.Image> decode(Uint8List bytes, {int side = maxSide}) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(
      await drawable(bytes),
    );
    final codec = await ui.instantiateImageCodecWithSize(
      buffer,
      getTargetSize: (w, h) {
        final k = side / math.max(w, h);
        return k >= 1
            ? const ui.TargetImageSize()
            : ui.TargetImageSize(
                width: math.max(1, (w * k).round()),
                height: math.max(1, (h * k).round()),
              );
      },
    );
    final frame = await codec.getNextFrame();
    codec.dispose();
    return frame.image;
  }

  Size get size => Size(source.width.toDouble(), source.height.toDouble());

  // ------------------------------------------------------- pixels, heals

  ByteData? _pixels;

  /// The photo's own bytes (RGBA, not premultiplied).
  Future<Uint8List> pixels() async {
    _pixels ??= await source.toByteData(
      format: ui.ImageByteFormat.rawStraightRgba,
    );
    return Uint8List.sublistView(_pixels!);
  }

  ui.Image? _healed;
  List<Heal> _heals = const [];
  Uint8List? _healedBytes;
  Future<void> _healing = Future.value();

  ui.Image get _base => _healed ?? source;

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

  /// Brings the healed places up to [heals]; added ones only are worked out.
  Future<void> setHeals(List<Heal> heals) =>
      _healing = _healing.then((_) => _setHeals(heals)).catchError((_) {});

  Future<void> _setHeals(List<Heal> heals) async {
    if (identical(heals, _heals) || _gone) return;
    if (heals.isEmpty) {
      _heals = heals;
      _healed = null;
      _healedBytes = null;
      _drop();
      return;
    }
    var from = 0;
    while (from < _heals.length &&
        from < heals.length &&
        _heals[from] == heals[from]) {
      from++;
    }
    final goOn = _healedBytes != null && from == _heals.length;
    final start = goOn ? _healedBytes! : await pixels();
    final todo = goOn ? heals.sublist(from) : heals;
    final w = source.width, h = source.height;
    final out = await _healApart(start, w, h, [...todo]);
    if (_gone) return;
    _healedBytes = out;
    _healed = await _image(out, w, h);
    _heals = heals;
    _drop();
  }

  static Future<Uint8List> _healApart(
    Uint8List src,
    int w,
    int h,
    List<Heal> todo,
  ) => Isolate.run(() {
    final out = Uint8List.fromList(src);
    healSpots(out, w, h, todo);
    return out;
  });

  // ---------------------------------------------------------------- mask

  CutMask? _maskOf;
  ui.Image? _mask;

  /// Makes [m] the mask that is drawn.
  Future<void> setMask(CutMask? m) async {
    if (identical(m, _maskOf)) return;
    _maskOf = m;
    if (m == null) {
      _mask = null;
      notifyListeners();
      return;
    }
    final px = Uint8List(m.w * m.h * 4);
    for (var i = 0, o = 0; i < m.a.length; i++, o += 4) {
      px[o] = px[o + 1] = px[o + 2] = px[o + 3] = m.a[i];
    }
    final img = await _image(px, m.w, m.h);
    if (_gone || !identical(_maskOf, m)) return;
    _mask = img;
    notifyListeners();
  }

  /// Everything of [e] that takes time is ready to be drawn.
  Future<void> prepare(PhotoEdit e) async {
    await setHeals(e.heals);
    await setMask(e.mask);
  }

  // -------------------------------------------------------------- colour

  final _cache = <Object, ui.Image>{};

  bool _gone = false;

  void _drop() {
    _cache.clear();
    if (!_gone) notifyListeners();
  }

  @override
  void dispose() {
    _gone = true;
    _cache.clear();
    super.dispose();
  }

  static ui.Image _draw(int w, int h, void Function(Canvas c) paint) {
    final rec = ui.PictureRecorder();
    paint(Canvas(rec));
    final pic = rec.endRecording();
    final img = pic.toImageSync(w, h);
    pic.dispose();
    return img;
  }

  ui.Image _keep(Object key, String kind, ui.Image Function() make) {
    final old = _cache[key];
    if (old != null) return old;
    // One of each kind: a slider makes a new one at every step.
    _cache.removeWhere((k, _) => k is List && k.first == kind);
    return _cache[key] = make();
  }

  final _keys = <String, (Object, List<Object?>)>{};

  /// The same key object while [parts] stay the same.
  Object _key(String kind, List<Object?> parts) {
    final had = _keys[kind];
    if (had != null && had.$2.length == parts.length) {
      var same = true;
      for (var i = 0; i < parts.length; i++) {
        if (!identical(had.$2[i], parts[i]) && had.$2[i] != parts[i]) {
          same = false;
        }
      }
      if (same) return had.$1;
    }
    final k = [kind, ...parts];
    _keys[kind] = (k, parts);
    return k;
  }

  (int, int) _fit(int side) {
    final k = math.min(1.0, side / math.max(source.width, source.height));
    return (
      math.max(1, (source.width * k).round()),
      math.max(1, (source.height * k).round()),
    );
  }

  static final _smooth = Paint()..filterQuality = FilterQuality.medium;

  static void _whole(Canvas c, ui.Image img, Rect to, [Paint? p]) =>
      c.drawImageRect(
        img,
        Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
        to,
        p ?? _smooth,
      );

  /// The photo softened, small: what is light or dark around each place.
  ui.Image _soft() => flat
      ? _base
      : _keep(_key('soft', [_base]), 'soft', () {
          final (w, h) = _fit(320);
          final r = Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble());
          return _draw(
            w,
            h,
            (c) => _whole(
              c,
              _base,
              r,
              Paint()
                ..filterQuality = FilterQuality.medium
                ..imageFilter = ui.ImageFilter.blur(
                  sigmaX: 7,
                  sigmaY: 7,
                  tileMode: TileMode.clamp,
                ),
            ),
          );
        });

  ui.Image _curve(Look look) =>
      _keep(_key('curve', [look.curves]), 'curve', () {
        final all = curveTable(look.curves[0]);
        final r = curveTable(look.curves[1]);
        final g = curveTable(look.curves[2]);
        final b = curveTable(look.curves[3]);
        return _draw(256, 1, (c) {
          for (var i = 0; i < 256; i++) {
            c.drawRect(
              Rect.fromLTWH(i.toDouble(), 0, 1, 1),
              Paint()
                ..isAntiAlias = false
                ..blendMode = BlendMode.src
                ..color = Color.fromARGB(255, all[r[i]], all[g[i]], all[b[i]]),
            );
          }
        });
      });

  /// The photo with its colours changed, not longer than [side].
  ui.Image coloured(PhotoEdit e, {int side = previewSide}) {
    final (w, h) = _fit(side);
    final look = e.look;
    if (look.isPlain && e.spots.isEmpty) {
      if (w == _base.width) return _base;
      return _keep(
        _key('plain', [_base, side]),
        'plain',
        () => _draw(
          w,
          h,
          (c) =>
              _whole(c, _base, Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble())),
        ),
      );
    }
    return _keep(
      _key('colour', [
        _base,
        side,
        look,
        e.spots,
        if (look.total(Tone.vignette) != 0) ...[e.crop, e.turns, e.flip],
      ]),
      'colour',
      () => shaded(look, e: e, w: w, h: h),
    );
  }

  /// One pass of the shader.
  ui.Image shaded(Look look, {PhotoEdit? e, required int w, required int h}) {
    e ??= const PhotoEdit();
    final f = _program.fragmentShader();
    var i = 0;
    void put(double v) => f.setFloat(i++, v);
    put(w.toDouble());
    put(h.toDouble());
    put(1 / _base.width);
    put(1 / _base.height);
    // What is kept, back on the unturned photo, for the vignette.
    final m = e.matrix(size), fs = e.frameSize(size);
    Offset back(double x, double y) =>
        PhotoEdit.unmapPoint(m, Offset(x * fs.width, y * fs.height));
    final a = back(e.crop.left, e.crop.top);
    final b = back(e.crop.right, e.crop.bottom);
    final mid = back(e.crop.center.dx, e.crop.center.dy);
    put(mid.dx / size.width);
    put(mid.dy / size.height);
    put((a.dx - b.dx).abs() / 2 / size.width);
    put((a.dy - b.dy).abs() / 2 / size.height);
    for (final t in const [
      Tone.bright,
      Tone.contrast,
      Tone.highlights,
      Tone.shadows,
      Tone.saturation,
      Tone.warm,
      Tone.tint,
      Tone.sepia,
      Tone.sharp,
      Tone.clarity,
      Tone.vignette,
      Tone.grain,
      Tone.fade,
    ]) {
      put(look.total(t));
    }
    put(look.onlyHue == null ? 0 : 1);
    put(look.onlyHue ?? 0);
    put(look.onlyWidth);
    for (final u in look.hues) {
      put(u[0]);
      put(u[1]);
      put(u[2]);
      put(0);
    }
    for (var k = 0; k < 4; k++) {
      final s = k < e.spots.length ? e.spots[k] : null;
      put(s?.x ?? 0);
      put((s?.y ?? 0) * source.width / source.height);
      put(s?.r ?? 0);
      put(s == null ? 0 : 1);
    }
    for (var k = 0; k < 4; k++) {
      final s = k < e.spots.length ? e.spots[k] : null;
      put(s?.bright ?? 0);
      put(s?.contrast ?? 0);
      put(s?.saturation ?? 0);
      put(s?.warm ?? 0);
    }
    f.setImageSampler(0, _base, filterQuality: FilterQuality.medium);
    f.setImageSampler(1, _soft(), filterQuality: FilterQuality.low);
    f.setImageSampler(2, _curve(look), filterQuality: FilterQuality.low);
    final img = _draw(
      w,
      h,
      (c) => c.drawRect(
        Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
        Paint()..shader = f,
      ),
    );
    f.dispose();
    return img;
  }

  // --------------------------------------------------------------- paint

  /// Draws the result into [out]. [cropped] false: the whole turned photo
  /// (the crop tool); [cut] false: what the mask hides is shown too.
  void paint(
    Canvas canvas,
    Size out,
    PhotoEdit e, {
    int side = previewSide,
    bool cropped = true,
    bool cut = true,
    int? hideLayer,
  }) {
    final src = size, frame = e.frameSize(src);
    final keep = cropped
        ? Rect.fromLTRB(
            e.crop.left * frame.width,
            e.crop.top * frame.height,
            e.crop.right * frame.width,
            e.crop.bottom * frame.height,
          )
        : Offset.zero & frame;
    canvas.save();
    if (cropped && e.field != null) {
      _field(canvas, out, e, keep, coloured(e, side: side));
      final to = e.inner(src, out);
      canvas.translate(to.left, to.top);
      out = to.size;
    }
    canvas.scale(out.width / keep.width, out.height / keep.height);
    canvas.translate(-keep.left, -keep.top);
    canvas.clipRect(keep);
    Path? shape;
    if (cropped && (e.round || e.corners > 0)) {
      shape = Path();
      if (e.round) {
        shape.addOval(keep);
      } else {
        shape.addRRect(
          RRect.fromRectAndRadius(
            keep,
            Radius.circular(keep.shortestSide / 2 * e.corners),
          ),
        );
      }
      canvas.saveLayer(keep, Paint());
    }
    final m = e.matrix(src), all = Offset.zero & src;
    final img = coloured(e, side: side);
    final mask = cut && e.mask != null ? _mask : null;
    if (mask != null) _backdrop(canvas, e, img, m, keep);

    final glass = [
      for (final (i, l) in e.layers.indexed)
        if (i != hideLayer &&
            (l.kind == LayerKind.blur || l.kind == LayerKind.mosaic))
          l,
    ];
    if (mask != null) canvas.saveLayer(keep, Paint());
    canvas.save();
    canvas.transform(m.storage);
    _whole(canvas, img, all);
    for (final l in glass) {
      canvas.saveLayer(all, Paint());
      _stroke(canvas, l, src, const Color(0xFFFFFFFF));
      _whole(
        canvas,
        l.kind == LayerKind.blur ? _blurred(img) : _mosaic(img),
        all,
        Paint()
          ..blendMode = BlendMode.srcIn
          ..filterQuality = l.kind == LayerKind.blur
              ? FilterQuality.medium
              : FilterQuality.none,
      );
      canvas.restore();
    }
    if (mask != null) {
      _whole(
        canvas,
        mask,
        all,
        Paint()
          ..blendMode = BlendMode.dstIn
          ..filterQuality = FilterQuality.medium,
      );
    }
    canvas.restore();
    if (mask != null) canvas.restore();

    canvas.save();
    canvas.transform(m.storage);
    for (final (i, l) in e.layers.indexed) {
      if (i == hideLayer ||
          l.kind == LayerKind.blur ||
          l.kind == LayerKind.mosaic) {
        continue;
      }
      paintLayer(canvas, l, src);
    }
    canvas.restore();

    if (cropped && e.frame > 0) {
      final w = keep.shortestSide * e.frame;
      final p = Paint()
        ..color = e.frameColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = w * 2;
      if (e.round) {
        canvas.drawOval(keep, p);
      } else {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            keep,
            Radius.circular(keep.shortestSide / 2 * e.corners),
          ),
          p,
        );
      }
    }
    if (shape != null) {
      canvas.drawPath(
        Path.combine(PathOperation.difference, Path()..addRect(keep), shape),
        Paint()..blendMode = BlendMode.clear,
      );
      canvas.restore();
    }
    canvas.restore();
  }

  /// What is around the photo when it stands whole in a larger picture.
  void _field(Canvas c, Size out, PhotoEdit e, Rect keep, ui.Image img) {
    final all = Offset.zero & out;
    if (!e.fieldBlur) {
      c.drawRect(all, Paint()..color = e.frameColor);
      return;
    }
    final k = math.max(out.width / keep.width, out.height / keep.height) * 1.06;
    c.save();
    c.clipRect(all);
    c.translate(out.width / 2, out.height / 2);
    c.scale(k);
    c.translate(-keep.center.dx, -keep.center.dy);
    c.transform(e.matrix(size).storage);
    _whole(
      c,
      _blurred(img),
      Offset.zero & size,
      Paint()..filterQuality = FilterQuality.medium,
    );
    c.restore();
    c.drawRect(all, Paint()..color = const Color(0x40000000));
  }

  ui.Image _blurred(ui.Image img) =>
      _keep(_key('blurred', [img]), 'blurred', () {
        final (w, h) = _fit(360);
        return _draw(
          w,
          h,
          (c) => _whole(
            c,
            img,
            Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
            Paint()
              ..filterQuality = FilterQuality.medium
              ..imageFilter = ui.ImageFilter.blur(
                sigmaX: 9,
                sigmaY: 9,
                tileMode: TileMode.clamp,
              ),
          ),
        );
      });

  ui.Image _mosaic(ui.Image img) => _keep(_key('mosaic', [img]), 'mosaic', () {
    // By halves, so that each tile is a true mean.
    var from = img;
    final (tw, th) = _fit(48);
    while (from.width > tw * 2 && from.height > th * 2) {
      final a = from, w = from.width ~/ 2, h = from.height ~/ 2;
      from = _draw(
        w,
        h,
        (c) => _whole(
          c,
          a,
          Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
          Paint()..filterQuality = FilterQuality.low,
        ),
      );
    }
    return _draw(
      tw,
      th,
      (c) => _whole(
        c,
        from,
        Rect.fromLTWH(0, 0, tw.toDouble(), th.toDouble()),
        Paint()..filterQuality = FilterQuality.low,
      ),
    );
  });

  void _backdrop(
    Canvas canvas,
    PhotoEdit e,
    ui.Image img,
    Matrix4 m,
    Rect keep,
  ) {
    switch (e.backdrop) {
      case Backdrop.none:
        return;
      case Backdrop.color:
        canvas.drawRect(keep, Paint()..color = e.backColor);
      case Backdrop.photo:
        final p = pictures[e.backPhoto];
        if (p == null) return;
        final s = Size(p.width.toDouble(), p.height.toDouble());
        final fit = applyBoxFit(BoxFit.cover, s, keep.size);
        canvas.drawImageRect(
          p,
          Alignment.center.inscribe(fit.source, Offset.zero & s),
          keep,
          _smooth,
        );
      case Backdrop.blur || Backdrop.gray:
        canvas.save();
        canvas.transform(m.storage);
        _whole(
          canvas,
          e.backdrop == Backdrop.blur ? _blurred(img) : img,
          Offset.zero & size,
          Paint()
            ..filterQuality = FilterQuality.medium
            ..colorFilter = e.backdrop == Backdrop.blur
                ? null
                : const ColorFilter.matrix([
                    0.299, 0.587, 0.114, 0, 0, //
                    0.299, 0.587, 0.114, 0, 0, //
                    0.299, 0.587, 0.114, 0, 0, //
                    0, 0, 0, 1, 0,
                  ]),
        );
        canvas.restore();
    }
  }

  static Path _path(List<Offset> pts, double w) {
    final p = Path();
    if (pts.isEmpty) return p;
    p.moveTo(pts.first.dx * w, pts.first.dy * w);
    if (pts.length == 1) p.lineTo(pts.first.dx * w + 0.01, pts.first.dy * w);
    for (var i = 1; i < pts.length; i++) {
      final a = pts[i - 1], b = pts[i];
      // Smooth: through the middles, bent at the points.
      final mid = (a + b) / 2;
      if (i == 1) {
        p.lineTo(mid.dx * w, mid.dy * w);
      } else {
        p.quadraticBezierTo(a.dx * w, a.dy * w, mid.dx * w, mid.dy * w);
      }
      if (i == pts.length - 1) p.lineTo(b.dx * w, b.dy * w);
    }
    return p;
  }

  void _stroke(Canvas c, Layer l, Size src, Color color) => c.drawPath(
    _path(l.points, src.width),
    Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = l.size * src.width,
  );

  /// Draws [l] in the photo's own pixels.
  void paintLayer(Canvas c, Layer l, Size src) {
    final w = src.width;
    Paint pen() => Paint()
      ..color = l.color.withValues(alpha: l.color.a * l.opacity)
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = l.size * w;
    switch (l.kind) {
      case LayerKind.pen:
        _stroke(c, l, src, l.color);
      case LayerKind.marker:
        _stroke(c, l, src, l.color.withValues(alpha: 0.4));
      case LayerKind.line || LayerKind.arrow:
        if (l.points.length < 2) return;
        final a = l.points.first * w, b = l.points.last * w;
        final d = b - a;
        if (d.distance < 1) return;
        final u = d / d.distance;
        final head = l.size * w * 4;
        if (l.kind == LayerKind.arrow) {
          c.drawLine(a, b - u * math.min(head * 0.7, d.distance), pen());
          final side = Offset(-u.dy, u.dx) * head * 0.55;
          c.drawPath(
            Path()
              ..addPolygon([b, b - u * head + side, b - u * head - side], true),
            Paint()..color = l.color,
          );
        } else {
          c.drawLine(a, b, pen());
        }
      case LayerKind.rect || LayerKind.oval:
        if (l.points.length < 2) return;
        final r = Rect.fromPoints(l.points.first * w, l.points.last * w);
        l.kind == LayerKind.rect
            ? c.drawRRect(
                RRect.fromRectAndRadius(r, Radius.circular(l.size * w)),
                pen(),
              )
            : c.drawOval(r, pen());
      case LayerKind.text:
        final box = layerSize(l, src);
        c.save();
        _place(c, l, w);
        if (l.back != null) {
          c.drawRRect(
            RRect.fromRectAndRadius(
              Rect.fromCenter(
                center: Offset.zero,
                width: box.width,
                height: box.height,
              ),
              Radius.circular(l.size * w * 0.25),
            ),
            Paint()..color = l.back!,
          );
        }
        if (l.outline && l.back == null) {
          final dark = l.color.computeLuminance() > 0.25;
          final p = _text(
            l,
            w,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeJoin = StrokeJoin.round
              ..strokeWidth = l.size * w * 0.16
              ..color = dark
                  ? const Color(0xFF000000)
                  : const Color(0xFFFFFFFF),
          );
          p.paint(c, Offset(-p.width / 2, -p.height / 2));
          p.dispose();
        }
        final p = _text(l, w);
        p.paint(c, Offset(-p.width / 2, -p.height / 2));
        p.dispose();
        c.restore();
      case LayerKind.photo:
        final img = pictures[l.photo];
        if (img == null) return;
        final box = layerSize(l, src);
        c.save();
        _place(c, l, w);
        _whole(
          c,
          img,
          Rect.fromCenter(
            center: Offset.zero,
            width: box.width,
            height: box.height,
          ),
          Paint()
            ..filterQuality = FilterQuality.medium
            ..color = Color.fromRGBO(0, 0, 0, l.opacity),
        );
        c.restore();
      case LayerKind.blur || LayerKind.mosaic:
        break;
    }
  }

  static void _place(Canvas c, Layer l, double w) {
    c.translate(l.at.dx * w, l.at.dy * w);
    c.rotate(l.angle);
    if (l.mirrored) c.scale(-1, 1);
  }

  static TextPainter _text(Layer l, double w, [Paint? foreground]) =>
      TextPainter(
        text: TextSpan(
          text: l.text,
          style: TextStyle(
            fontFamily: 'Roboto',
            fontSize: l.size * w,
            height: 1.15,
            fontWeight: FontWeight.w700,
            color: foreground == null ? l.color : null,
            foreground: foreground,
          ),
        ),
        textAlign: TextAlign.center,
        textDirection: TextDirection.ltr,
      )..layout();

  /// How big a text or picture is, in the photo's pixels.
  Size layerSize(Layer l, Size src) {
    final w = src.width;
    if (l.kind == LayerKind.photo) {
      final img = pictures[l.photo];
      final k = img == null ? 1.0 : img.height / img.width;
      return Size(l.size * w, l.size * w * k);
    }
    final p = _text(l, w);
    final s = Size(p.width + l.size * w * 0.6, p.height + l.size * w * 0.3);
    p.dispose();
    return s;
  }

  /// The finished picture, in full size.
  Future<ui.Image> render(PhotoEdit e) async {
    await prepare(e);
    final out = e.outSize(size);
    final rec = ui.PictureRecorder();
    paint(Canvas(rec), out, e, side: maxSide);
    final pic = rec.endRecording();
    final img = await pic.toImage(out.width.round(), out.height.round());
    pic.dispose();
    // The big colour picture is of no more use.
    _cache.clear();
    return img;
  }
}
