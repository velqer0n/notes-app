import 'dart:convert';
import 'dart:io' show gzip;
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter/widgets.dart'
    show Alignment, BoxFit, Matrix4, applyBoxFit;

import 'smart_cut.dart';

/// What the photo editor changes, apart from the photo itself: nothing is
/// burnt in until it is saved, so any step can be undone or changed later.
/// Values are never altered in place: each step is a new [PhotoEdit].

/// The sliders of «Цвет», −1…1 (some only 0…1).
enum Tone {
  bright('Яркость'),
  contrast('Контраст'),
  highlights('Светлые места'),
  shadows('Тёмные места'),
  saturation('Насыщенность'),
  warm('Теплота'),
  tint('Оттенок'),
  sharp('Резкость'),
  clarity('Чёткость'),
  fade('Выцветание', oneSided: true),
  sepia('Сепия', oneSided: true),
  vignette('Виньетка'),
  grain('Зерно', oneSided: true);

  final String label;
  final bool oneSided;
  const Tone(this.label, {this.oneSided = false});
}

/// The eight colours of «По цветам», in the order of their hue (45° each).
const hueNames = [
  ('Красный', Color(0xFFFF3B30)),
  ('Оранжевый', Color(0xFFFFB300)),
  ('Салатовый', Color(0xFF9BEA00)),
  ('Зелёный', Color(0xFF00D060)),
  ('Голубой', Color(0xFF00D5D5)),
  ('Синий', Color(0xFF1E88FF)),
  ('Фиолетовый', Color(0xFF8A3FFC)),
  ('Розовый', Color(0xFFFF2EC4)),
];

/// A place made lighter, darker or brighter in colour on its own.
class Spot {
  final double x, y, r;
  final double bright, contrast, saturation, warm;
  const Spot(
    this.x,
    this.y, {
    this.r = 0.25,
    this.bright = 0,
    this.contrast = 0,
    this.saturation = 0,
    this.warm = 0,
  });
  Spot copyWith({
    double? x,
    double? y,
    double? r,
    double? bright,
    double? contrast,
    double? saturation,
    double? warm,
  }) => Spot(
    x ?? this.x,
    y ?? this.y,
    r: r ?? this.r,
    bright: bright ?? this.bright,
    contrast: contrast ?? this.contrast,
    saturation: saturation ?? this.saturation,
    warm: warm ?? this.warm,
  );
  List<double> toJson() => [x, y, r, bright, contrast, saturation, warm];
  factory Spot.fromJson(List j) {
    double v(int i) => (j[i] as num).toDouble();
    return Spot(
      v(0),
      v(1),
      r: v(2),
      bright: v(3),
      contrast: v(4),
      saturation: v(5),
      warm: v(6),
    );
  }
}

/// Everything that changes colours; also what an own look keeps.
class Look {
  final Map<Tone, double> tones;

  /// Name of the ready filter and how much of it.
  final String filter;
  final double strength;

  /// Points of the curves (all, red, green, blue), 0…1; empty: straight.
  final List<List<Offset>> curves;

  /// Hue, saturation, lightness of each of [hueNames].
  final List<List<double>> hues;

  /// Only this hue (0…1) stays in colour.
  final double? onlyHue;
  final double onlyWidth;

  const Look({
    this.tones = const {},
    this.filter = '',
    this.strength = 1,
    this.curves = const [[], [], [], []],
    this.hues = noHues,
    this.onlyHue,
    this.onlyWidth = 0.08,
  });

  static const noHues = [
    [0.0, 0.0, 0.0],
    [0.0, 0.0, 0.0],
    [0.0, 0.0, 0.0],
    [0.0, 0.0, 0.0],
    [0.0, 0.0, 0.0],
    [0.0, 0.0, 0.0],
    [0.0, 0.0, 0.0],
    [0.0, 0.0, 0.0],
  ];

  double operator [](Tone t) => tones[t] ?? 0;

  /// The slider and the filter together.
  double total(Tone t) => (this[t] + (filters[filter]?[t] ?? 0) * strength)
      .clamp(t.oneSided ? 0.0 : -1.0, 1.0);

  bool get isPlain =>
      Tone.values.every((t) => total(t) == 0) &&
      curves.every((c) => c.isEmpty) &&
      hues.every((h) => h.every((v) => v == 0)) &&
      onlyHue == null;

  Look copyWith({
    Map<Tone, double>? tones,
    String? filter,
    double? strength,
    List<List<Offset>>? curves,
    List<List<double>>? hues,
    double? Function()? onlyHue,
    double? onlyWidth,
  }) => Look(
    tones: tones ?? this.tones,
    filter: filter ?? this.filter,
    strength: strength ?? this.strength,
    curves: curves ?? this.curves,
    hues: hues ?? this.hues,
    onlyHue: onlyHue == null ? this.onlyHue : onlyHue(),
    onlyWidth: onlyWidth ?? this.onlyWidth,
  );

  Look withTone(Tone t, double v) =>
      copyWith(tones: {...tones, t: v}..removeWhere((_, v) => v == 0));

  Map<String, dynamic> toJson() => {
    if (tones.isNotEmpty)
      'tones': {for (final e in tones.entries) e.key.name: e.value},
    if (filter.isNotEmpty) 'filter': filter,
    if (strength != 1) 'strength': strength,
    if (curves.any((c) => c.isNotEmpty))
      'curves': [
        for (final c in curves)
          [
            for (final p in c) [p.dx, p.dy],
          ],
      ],
    if (hues.any((h) => h.any((v) => v != 0))) 'hues': hues,
    if (onlyHue != null) 'only': [onlyHue, onlyWidth],
  };

  factory Look.fromJson(Map j) {
    double d(Object? x) => (x as num).toDouble();
    final t = (j['tones'] as Map?) ?? const {};
    return Look(
      tones: {
        for (final x in Tone.values)
          if (t[x.name] is num) x: d(t[x.name]),
      },
      filter: (j['filter'] as String?) ?? '',
      strength: d(j['strength'] ?? 1),
      curves: j['curves'] == null
          ? const [[], [], [], []]
          : [
              for (final c in j['curves'] as List)
                [for (final p in c as List) Offset(d(p[0]), d(p[1]))],
            ],
      hues: j['hues'] == null
          ? noHues
          : [
              for (final h in j['hues'] as List)
                [for (final v in h as List) d(v)],
            ],
      onlyHue: j['only'] == null ? null : d((j['only'] as List)[0]),
      onlyWidth: j['only'] == null ? 0.08 : d((j['only'] as List)[1]),
    );
  }
}

/// Ready filters, made of the same sliders.
const filters = <String, Map<Tone, double>>{
  'Сочный': {Tone.saturation: 0.35, Tone.contrast: 0.12, Tone.clarity: 0.2},
  'Аниме': {
    Tone.saturation: 0.25,
    Tone.bright: 0.1,
    Tone.clarity: 0.35,
    Tone.sharp: 0.3,
  },
  'Тёплый': {Tone.warm: 0.45, Tone.bright: 0.06, Tone.saturation: 0.1},
  'Закат': {
    Tone.warm: 0.75,
    Tone.tint: 0.25,
    Tone.contrast: 0.1,
    Tone.vignette: 0.25,
  },
  'Холодный': {Tone.warm: -0.45, Tone.contrast: 0.08},
  'Ночь': {
    Tone.warm: -0.6,
    Tone.bright: -0.3,
    Tone.contrast: 0.2,
    Tone.vignette: 0.4,
  },
  'Мягкий': {
    Tone.contrast: -0.2,
    Tone.bright: 0.12,
    Tone.clarity: -0.35,
    Tone.saturation: -0.08,
  },
  'Плёнка': {
    Tone.fade: 0.55,
    Tone.warm: 0.18,
    Tone.saturation: -0.15,
    Tone.grain: 0.35,
  },
  'Старое фото': {Tone.sepia: 0.85, Tone.fade: 0.35, Tone.vignette: 0.35},
  'Кино': {
    Tone.contrast: 0.22,
    Tone.saturation: -0.2,
    Tone.warm: -0.12,
    Tone.shadows: 0.2,
    Tone.vignette: 0.3,
  },
  'Драма': {
    Tone.contrast: 0.35,
    Tone.clarity: 0.8,
    Tone.saturation: -0.3,
    Tone.shadows: 0.25,
  },
  'Ч/Б': {Tone.saturation: -1},
  'Ч/Б контраст': {Tone.saturation: -1, Tone.contrast: 0.4, Tone.clarity: 0.4},
  'Манга': {
    Tone.saturation: -1,
    Tone.contrast: 0.8,
    Tone.bright: 0.25,
    Tone.sharp: 0.6,
  },
};

enum LayerKind {
  pen,
  marker,
  line,
  arrow,
  rect,
  oval,
  blur,
  mosaic,
  text,
  photo,
}

/// Something laid over the photo. Places are parts of the photo's width, so
/// a crop or a turn made later takes it along.
class Layer {
  final LayerKind kind;
  final List<Offset> points;
  final Color color;

  /// Thickness of a line, height of letters, width of a picture.
  final double size;

  // Text and pictures: where the middle is and how it is turned.
  final Offset at;
  final double angle;
  final bool mirrored;
  final String text;
  final Color? back;
  final bool outline;

  /// Key of the picture among the editor's pictures.
  final String photo;
  final double opacity;

  const Layer(
    this.kind, {
    this.points = const [],
    this.color = const Color(0xFFFF3B30),
    this.size = 0.01,
    this.at = Offset.zero,
    this.angle = 0,
    this.mirrored = false,
    this.text = '',
    this.back,
    this.outline = true,
    this.photo = '',
    this.opacity = 1,
  });

  bool get movable => kind == LayerKind.text || kind == LayerKind.photo;

  Layer copyWith({
    List<Offset>? points,
    Color? color,
    double? size,
    Offset? at,
    double? angle,
    bool? mirrored,
    String? text,
    Color? Function()? back,
    bool? outline,
    double? opacity,
  }) => Layer(
    kind,
    points: points ?? this.points,
    color: color ?? this.color,
    size: size ?? this.size,
    at: at ?? this.at,
    angle: angle ?? this.angle,
    mirrored: mirrored ?? this.mirrored,
    text: text ?? this.text,
    back: back == null ? this.back : back(),
    outline: outline ?? this.outline,
    photo: photo,
    opacity: opacity ?? this.opacity,
  );

  Map<String, dynamic> toJson() => {
    'kind': kind.name,
    if (points.isNotEmpty)
      'points': [
        for (final p in points) ...[_round(p.dx), _round(p.dy)],
      ],
    'color': color.toARGB32(),
    'size': size,
    if (movable) 'at': [at.dx, at.dy, angle],
    if (mirrored) 'mirrored': true,
    if (text.isNotEmpty) 'text': text,
    if (back != null) 'back': back!.toARGB32(),
    if (!outline) 'plain': true,
    if (photo.isNotEmpty) 'photo': photo,
    if (opacity != 1) 'opacity': opacity,
  };

  static double _round(double v) => (v * 1e5).round() / 1e5;

  factory Layer.fromJson(Map j) {
    double d(Object? x) => (x as num).toDouble();
    final p = (j['points'] as List?) ?? const [];
    final at = (j['at'] as List?) ?? const [0, 0, 0];
    return Layer(
      LayerKind.values.byName(j['kind'] as String),
      points: [
        for (var i = 0; i + 1 < p.length; i += 2) Offset(d(p[i]), d(p[i + 1])),
      ],
      color: Color((j['color'] as num).toInt()),
      size: d(j['size']),
      at: Offset(d(at[0]), d(at[1])),
      angle: d(at[2]),
      mirrored: j['mirrored'] == true,
      text: (j['text'] as String?) ?? '',
      back: j['back'] == null ? null : Color((j['back'] as num).toInt()),
      outline: j['plain'] != true,
      photo: (j['photo'] as String?) ?? '',
      opacity: d(j['opacity'] ?? 1),
    );
  }
}

/// What stands behind a cut-out figure.
enum Backdrop { none, blur, color, photo, gray }

/// A healed place: middle and radius in parts of the photo's width.
typedef Heal = (double x, double y, double r);

class PhotoEdit {
  /// Quarter turns clockwise, then the mirror, a small tilt in degrees and
  /// the perspective, −1…1.
  final int turns;
  final bool flip;
  final double tilt, tall, wide;

  /// Four corners in the photo, 0…1 of its sides, that become the corners of
  /// a straight picture: left top, right top, right bottom, left bottom.
  final List<Offset>? quad;

  /// What is kept of the turned photo, 0…1 of its sides.
  final Rect crop;

  /// Kept proportion (width to height), null when free.
  final double? ratio;
  final bool round;

  final CutMask? mask;
  final Backdrop backdrop;
  final Color backColor;
  final String backPhoto;

  final Look look;
  final List<Spot> spots;
  final List<Heal> heals;
  final List<Layer> layers;

  /// Border: thickness (part of the smaller side), colour, corners.
  final double frame;
  final Color frameColor;
  final double corners;

  /// The photo stands whole in a picture of this proportion; around it is
  /// itself blurred, or [frameColor].
  final double? field;
  final bool fieldBlur;

  /// The size in pixels asked for, when the proportion is still that.
  final Size? exact;

  const PhotoEdit({
    this.turns = 0,
    this.flip = false,
    this.tilt = 0,
    this.tall = 0,
    this.wide = 0,
    this.crop = const Rect.fromLTWH(0, 0, 1, 1),
    this.ratio,
    this.round = false,
    this.mask,
    this.backdrop = Backdrop.none,
    this.backColor = const Color(0xFFFFFFFF),
    this.backPhoto = '',
    this.look = const Look(),
    this.spots = const [],
    this.heals = const [],
    this.layers = const [],
    this.frame = 0,
    this.frameColor = const Color(0xFFFFFFFF),
    this.corners = 0,
    this.quad,
    this.field,
    this.fieldBlur = true,
    this.exact,
  });

  PhotoEdit copyWith({
    int? turns,
    bool? flip,
    double? tilt,
    double? tall,
    double? wide,
    Rect? crop,
    double? Function()? ratio,
    bool? round,
    CutMask? Function()? mask,
    Backdrop? backdrop,
    Color? backColor,
    String? backPhoto,
    Look? look,
    List<Spot>? spots,
    List<Heal>? heals,
    List<Layer>? layers,
    double? frame,
    Color? frameColor,
    double? corners,
    List<Offset>? Function()? quad,
    double? Function()? field,
    bool? fieldBlur,
    Size? Function()? exact,
  }) => PhotoEdit(
    turns: turns ?? this.turns,
    flip: flip ?? this.flip,
    tilt: tilt ?? this.tilt,
    tall: tall ?? this.tall,
    wide: wide ?? this.wide,
    crop: crop ?? this.crop,
    ratio: ratio == null ? this.ratio : ratio(),
    round: round ?? this.round,
    mask: mask == null ? this.mask : mask(),
    backdrop: backdrop ?? this.backdrop,
    backColor: backColor ?? this.backColor,
    backPhoto: backPhoto ?? this.backPhoto,
    look: look ?? this.look,
    spots: spots ?? this.spots,
    heals: heals ?? this.heals,
    layers: layers ?? this.layers,
    frame: frame ?? this.frame,
    frameColor: frameColor ?? this.frameColor,
    corners: corners ?? this.corners,
    quad: quad == null ? this.quad : quad(),
    field: field == null ? this.field : field(),
    fieldBlur: fieldBlur ?? this.fieldBlur,
    exact: exact == null ? this.exact : exact(),
  );

  bool get sideways => turns.isOdd;

  /// Parts of the result may be see-through.
  bool get clear =>
      field == null &&
      (round || corners > 0 || (mask != null && backdrop == Backdrop.none));

  bool get isPlain =>
      turns == 0 &&
      !flip &&
      tilt == 0 &&
      tall == 0 &&
      wide == 0 &&
      crop == const Rect.fromLTWH(0, 0, 1, 1) &&
      !round &&
      mask == null &&
      look.isPlain &&
      spots.isEmpty &&
      heals.isEmpty &&
      layers.isEmpty &&
      frame == 0 &&
      corners == 0 &&
      quad == null &&
      field == null &&
      exact == null;

  /// Only cut and turned by quarters: no pixel has to change.
  bool get onlyCut =>
      exact == null &&
      PhotoEdit(
        tilt: tilt,
        tall: tall,
        wide: wide,
        round: round,
        mask: mask,
        look: look,
        spots: spots,
        heals: heals,
        layers: layers,
        frame: frame,
        corners: corners,
        quad: quad,
        field: field,
      ).isPlain;

  /// Pictures used besides the photo itself.
  Set<String> get photos => {
    for (final l in layers)
      if (l.photo.isNotEmpty) l.photo,
    if (backPhoto.isNotEmpty) backPhoto,
  };

  // ------------------------------------------------------------- places

  /// The size of the photo, or of what [quad] makes of it, not turned.
  Size _straight(Size src) {
    final q = quad;
    if (q == null) return src;
    final p = [for (final o in q) Offset(o.dx * src.width, o.dy * src.height)];
    double side(int a, int b) => (p[a] - p[b]).distance;
    return Size(
      math.max(1, math.max(side(0, 1), side(3, 2)).roundToDouble()),
      math.max(1, math.max(side(0, 3), side(1, 2)).roundToDouble()),
    );
  }

  /// The turned photo's size, for one of [src].
  Size frameSize(Size src) {
    final s = _straight(src);
    return sideways ? s.flipped : s;
  }

  /// Whether four corners make a figure that can be straightened.
  static bool fitQuad(List<Offset> q) {
    for (var i = 0; i < 4; i++) {
      final a = q[(i + 1) % 4] - q[i], b = q[(i + 2) % 4] - q[(i + 1) % 4];
      if (a.dx * b.dy - a.dy * b.dx < 0.002) return false;
    }
    return true;
  }

  /// Takes the corners of [quad] to those of [_straight].
  Matrix4 _straightener(Size src) {
    final [p0, p1, p2, p3] = [
      for (final o in quad!) Offset(o.dx * src.width, o.dy * src.height),
    ];
    // From a square to four corners (Heckbert), then back.
    final d1 = p1 - p2, d2 = p3 - p2, s = p0 - p1 + p2 - p3;
    final den = d1.dx * d2.dy - d2.dx * d1.dy;
    final g = (s.dx * d2.dy - d2.dx * s.dy) / den;
    final h = (d1.dx * s.dy - s.dx * d1.dy) / den;
    final a = p1 - p0 + p1 * g, b = p3 - p0 + p3 * h;
    final m = Matrix4(
      a.dx,
      a.dy,
      0,
      g, //
      b.dx,
      b.dy,
      0,
      h, //
      0,
      0,
      1,
      0, //
      p0.dx,
      p0.dy,
      0,
      1, //
    )..invert();
    final to = _straight(src);
    return Matrix4.diagonal3Values(to.width, to.height, 1)..multiply(m);
  }

  /// From the photo's pixels to the turned photo's.
  Matrix4 matrix(Size src) {
    final f = frameSize(src);
    final m = _turned(src, 1);
    if (tilt == 0 && tall == 0 && wide == 0) return m;
    // Zoomed in just enough to leave no empty corners.
    var lo = 1.0, hi = 5.0;
    if (_covers(m, src, f)) return m;
    for (var i = 0; i < 22; i++) {
      final k = (lo + hi) / 2;
      _covers(_turned(src, k), src, f) ? hi = k : lo = k;
    }
    return _turned(src, hi);
  }

  Matrix4 _turned(Size src, double zoom) {
    final f = frameSize(src), own = _straight(src);
    final big = math.max(f.width, f.height);
    final m = Matrix4.translationValues(f.width / 2, f.height / 2, 0);
    if (tall != 0 || wide != 0) {
      m.multiply(
        Matrix4.identity()
          ..setEntry(3, 1, tall * 0.6 / big)
          ..setEntry(3, 0, wide * 0.6 / big),
      );
    }
    m
      ..rotateZ(tilt * math.pi / 180)
      ..scaleByDouble(flip ? -zoom : zoom, zoom, 1, 1)
      ..rotateZ(turns * math.pi / 2)
      ..translateByDouble(-own.width / 2, -own.height / 2, 0, 1);
    if (quad != null) m.multiply(_straightener(src));
    return m;
  }

  static bool _covers(Matrix4 m, Size src, Size f) {
    final inv = Matrix4.tryInvert(m);
    if (inv == null) return false;
    for (final p in [
      Offset.zero,
      Offset(f.width, 0),
      Offset(0, f.height),
      Offset(f.width, f.height),
    ]) {
      final q = mapPoint(inv, p);
      if (q.dx < -0.5 ||
          q.dy < -0.5 ||
          q.dx > src.width + 0.5 ||
          q.dy > src.height + 0.5) {
        return false;
      }
    }
    return true;
  }

  /// A point through [m], perspective included (z is of no matter).
  static Offset mapPoint(Matrix4 m, Offset p) {
    // Of a plane matrix only x, y and w count.
    final s = m.storage;
    final x = s[0] * p.dx + s[4] * p.dy + s[12];
    final y = s[1] * p.dx + s[5] * p.dy + s[13];
    final w = s[3] * p.dx + s[7] * p.dy + s[15];
    return Offset(x / w, y / w);
  }

  /// Back through [m]: the inverse of what [mapPoint] does.
  static Offset unmapPoint(Matrix4 m, Offset p) {
    final s = m.storage;
    final a = s[0], b = s[4], c = s[12];
    final d = s[1], e = s[5], f = s[13];
    final g = s[3], h = s[7], i = s[15];
    final x = (e * i - f * h) * p.dx + (c * h - b * i) * p.dy + (b * f - c * e);
    final y = (f * g - d * i) * p.dx + (a * i - c * g) * p.dy + (c * d - a * f);
    final w = (d * h - e * g) * p.dx + (b * g - a * h) * p.dy + (a * e - b * d);
    return Offset(x / w, y / w);
  }

  /// Size in pixels of what is saved from a photo of [src].
  Size outSize(Size src) {
    final f = frameSize(src);
    var s = Size(
      math.max(1, (f.width * crop.width).roundToDouble()),
      math.max(1, (f.height * crop.height).roundToDouble()),
    );
    if (field case final r?) {
      s = s.width / s.height > r
          ? Size(s.width, math.max(1, (s.width / r).roundToDouble()))
          : Size(math.max(1, (s.height * r).roundToDouble()), s.height);
    }
    final e = exact;
    if (e == null) return s;
    final k = s.aspectRatio / e.aspectRatio;
    return (k - 1).abs() < 0.015 ? e : s;
  }

  /// Where the photo stands in a picture of [out], fields around it.
  Rect inner(Size src, Size out) {
    if (field == null) return Offset.zero & out;
    final f = frameSize(src);
    return Alignment.center.inscribe(
      applyBoxFit(
        BoxFit.contain,
        Size(f.width * crop.width, f.height * crop.height),
        out,
      ).destination,
      Offset.zero & out,
    );
  }

  /// The largest crop of proportion [r] with the middle of the present one.
  Rect cropFor(double r, Size src) {
    final f = frameSize(src);
    var w = f.width * crop.width, h = f.height * crop.height;
    if (crop.width < 0.999 && crop.height < 0.999) {
      // Keep about as much as is kept now.
      final area = w * h;
      w = math.sqrt(area * r);
      h = w / r;
    } else {
      w = f.width;
      h = w / r;
    }
    final k = math.min(1.0, math.min(f.width / w, f.height / h));
    w = w * k / f.width;
    h = h * k / f.height;
    final x = (crop.center.dx - w / 2).clamp(0.0, 1 - w);
    final y = (crop.center.dy - h / 2).clamp(0.0, 1 - h);
    return Rect.fromLTWH(x, y, w, h);
  }

  /// A quarter turn right; what is kept turns along.
  PhotoEdit turnedRight() => copyWith(
    turns: (turns + (flip ? 3 : 1)) % 4,
    crop: Rect.fromLTRB(1 - crop.bottom, crop.left, 1 - crop.top, crop.right),
    ratio: () => ratio == null ? null : 1 / ratio!,
    field: () => field == null ? null : 1 / field!,
    exact: () => exact?.flipped,
    tall: wide,
    wide: -tall,
  );

  PhotoEdit mirrored() => copyWith(
    flip: !flip,
    tilt: -tilt,
    wide: -wide,
    crop: Rect.fromLTRB(1 - crop.right, crop.top, 1 - crop.left, crop.bottom),
  );

  // --------------------------------------------------------------- json

  Map<String, dynamic> toJson() => {
    if (turns != 0) 'turns': turns,
    if (flip) 'flip': true,
    if (tilt != 0) 'tilt': tilt,
    if (tall != 0) 'tall': tall,
    if (wide != 0) 'wide': wide,
    'crop': [crop.left, crop.top, crop.right, crop.bottom],
    if (ratio != null) 'ratio': ratio,
    if (round) 'round': true,
    if (mask case final m?)
      'mask': {'w': m.w, 'h': m.h, 'a': base64Encode(gzip.encode(m.a))},
    if (backdrop != Backdrop.none) 'backdrop': backdrop.name,
    'backColor': backColor.toARGB32(),
    if (backPhoto.isNotEmpty) 'backPhoto': backPhoto,
    'look': look.toJson(),
    if (spots.isNotEmpty) 'spots': [for (final s in spots) s.toJson()],
    if (heals.isNotEmpty)
      'heals': [
        for (final (x, y, r) in heals) [x, y, r],
      ],
    if (layers.isNotEmpty) 'layers': [for (final l in layers) l.toJson()],
    if (frame != 0) 'frame': frame,
    'frameColor': frameColor.toARGB32(),
    if (corners != 0) 'corners': corners,
    if (quad case final q?)
      'quad': [
        for (final o in q) ...[o.dx, o.dy],
      ],
    if (field != null) 'field': field,
    if (!fieldBlur) 'fieldPlain': true,
    if (exact case final e?) 'exact': [e.width, e.height],
  };

  factory PhotoEdit.fromJson(Map j) {
    double d(Object? x) => ((x ?? 0) as num).toDouble();
    final c = j['crop'] as List;
    final m = j['mask'] as Map?;
    return PhotoEdit(
      turns: (j['turns'] as num?)?.toInt() ?? 0,
      flip: j['flip'] == true,
      tilt: d(j['tilt']),
      tall: d(j['tall']),
      wide: d(j['wide']),
      crop: Rect.fromLTRB(d(c[0]), d(c[1]), d(c[2]), d(c[3])),
      ratio: (j['ratio'] as num?)?.toDouble(),
      round: j['round'] == true,
      mask: m == null
          ? null
          : CutMask(
              m['w'] as int,
              m['h'] as int,
              Uint8List.fromList(gzip.decode(base64Decode(m['a'] as String))),
            ),
      backdrop: Backdrop.values.byName((j['backdrop'] as String?) ?? 'none'),
      backColor: Color((j['backColor'] as num).toInt()),
      backPhoto: (j['backPhoto'] as String?) ?? '',
      look: Look.fromJson(j['look'] as Map),
      spots: [
        for (final s in (j['spots'] as List?) ?? const [])
          Spot.fromJson(s as List),
      ],
      heals: [
        for (final h in (j['heals'] as List?) ?? const [])
          (d(h[0]), d(h[1]), d(h[2])),
      ],
      layers: [
        for (final l in (j['layers'] as List?) ?? const [])
          Layer.fromJson(l as Map),
      ],
      frame: d(j['frame']),
      frameColor: Color((j['frameColor'] as num).toInt()),
      corners: d(j['corners']),
      quad: switch (j['quad']) {
        final List q when q.length == 8 => [
          for (var i = 0; i < 8; i += 2) Offset(d(q[i]), d(q[i + 1])),
        ],
        _ => null,
      },
      field: (j['field'] as num?)?.toDouble(),
      fieldBlur: j['fieldPlain'] != true,
      exact: switch (j['exact']) {
        [final num w, final num h] => Size(w.toDouble(), h.toDouble()),
        _ => null,
      },
    );
  }
}

/// A smooth curve through [points] (0…1), as 256 values: monotone between
/// the points, so it never swings past them.
Uint8List curveTable(List<Offset> points) {
  final out = Uint8List(256);
  final p = [...points]..sort((a, b) => a.dx.compareTo(b.dx));
  if (p.isEmpty) {
    for (var i = 0; i < 256; i++) {
      out[i] = i;
    }
    return out;
  }
  if (p.first.dx > 0.001) p.insert(0, const Offset(0, 0));
  if (p.last.dx < 0.999) p.add(const Offset(1, 1));
  final n = p.length;
  final slope = [
    for (var i = 0; i + 1 < n; i++)
      (p[i + 1].dy - p[i].dy) / math.max(1e-4, p[i + 1].dx - p[i].dx),
  ];
  final m = List.filled(n, 0.0);
  m[0] = slope.first;
  m[n - 1] = slope.last;
  for (var i = 1; i + 1 < n; i++) {
    m[i] = slope[i - 1] * slope[i] <= 0
        ? 0
        : 2 * slope[i - 1] * slope[i] / (slope[i - 1] + slope[i]);
  }
  var k = 0;
  for (var i = 0; i < 256; i++) {
    final x = i / 255;
    while (k + 2 < n && x > p[k + 1].dx) {
      k++;
    }
    final w = math.max(1e-4, p[k + 1].dx - p[k].dx);
    final t = ((x - p[k].dx) / w).clamp(0.0, 1.0);
    final t2 = t * t, t3 = t2 * t;
    final y =
        (2 * t3 - 3 * t2 + 1) * p[k].dy +
        (t3 - 2 * t2 + t) * w * m[k] +
        (-2 * t3 + 3 * t2) * p[k + 1].dy +
        (t3 - t2) * w * m[k + 1];
    out[i] = (y.clamp(0.0, 1.0) * 255).round();
  }
  return out;
}

/// «Улучшить»: what the photo lacks, by its brightness and colours.
Look improved(Uint8List rgba, Look from) {
  final hist = List.filled(256, 0);
  var sat = 0.0, n = 0;
  for (var i = 0; i + 3 < rgba.length; i += 4 * 7) {
    if (rgba[i + 3] < 128) continue;
    final r = rgba[i], g = rgba[i + 1], b = rgba[i + 2];
    hist[(0.299 * r + 0.587 * g + 0.114 * b).round().clamp(0, 255)]++;
    final hi = math.max(r, math.max(g, b)), lo = math.min(r, math.min(g, b));
    if (hi > 0) sat += (hi - lo) / hi;
    n++;
  }
  if (n == 0) return from;
  int at(double q) {
    var s = 0;
    for (var i = 0; i < 256; i++) {
      s += hist[i];
      if (s >= n * q) return i;
    }
    return 255;
  }

  final lo = at(0.01) / 255, mid = at(0.5) / 255, hi = at(0.99) / 255;
  final range = math.max(0.05, hi - lo);
  double soft(double v, double top) => v.clamp(-top, top);
  return from.copyWith(
    tones: {
      ...from.tones,
      Tone.bright: soft((0.46 - mid) * 0.7, 0.35),
      Tone.contrast: soft((0.92 - range) * 0.6, 0.3),
      Tone.shadows: soft((0.3 - mid) * 0.8, 0.3).clamp(0.0, 0.3),
      Tone.highlights: hi > 0.98 && mid > 0.55 ? -0.25 : 0.0,
      Tone.saturation: soft((0.42 - sat / n) * 0.5, 0.2).clamp(0.0, 0.2),
      Tone.clarity: 0.15,
      Tone.sharp: 0.2,
    }..removeWhere((_, v) => v.abs() < 0.01),
  );
}

/// Paints over small spots, scratches and captions: each place gets the
/// look of the best matching place near it, blended in at its edge.
/// Changes [rgba] in place.
void healSpots(Uint8List rgba, int w, int h, List<Heal> spots) {
  for (final (sx, sy, sr) in spots) {
    final cx = (sx * w).round(), cy = (sy * w).round();
    final r = math.max(2, (sr * w).round());
    final ring = math.max(2, r ~/ 3);
    final out = r + ring;
    // The rim around the place, compared with the same rim elsewhere.
    final rim = <(int, int)>[];
    final step = math.max(1, out ~/ 14);
    for (var y = -out; y <= out; y += step) {
      for (var x = -out; x <= out; x += step) {
        final d = x * x + y * y;
        if (d <= out * out && d > r * r) rim.add((x, y));
      }
    }
    int px(int x, int y) =>
        ((cy + y).clamp(0, h - 1) * w + (cx + x).clamp(0, w - 1)) * 4;
    var best = double.infinity, bx = 0, by = 0;
    void tryAt(int dx, int dy) {
      if (dx * dx + dy * dy < (2 * r) * (2 * r)) return;
      if (cx + dx - out < 0 ||
          cy + dy - out < 0 ||
          cx + dx + out >= w ||
          cy + dy + out >= h) {
        return;
      }
      var s = 0.0;
      for (final (x, y) in rim) {
        final a = px(x, y), b = px(x + dx, y + dy);
        for (var q = 0; q < 3; q++) {
          final e = rgba[a + q] - rgba[b + q];
          s += e * e;
        }
        if (s >= best) return;
      }
      // Near is better when equally good.
      s += (dx * dx + dy * dy) * 0.02 * rim.length / (r * r);
      if (s < best) {
        best = s;
        bx = dx;
        by = dy;
      }
    }

    final reach = math.max(r * 6, 24), g = math.max(1, r ~/ 3);
    for (var dy = -reach; dy <= reach; dy += g) {
      for (var dx = -reach; dx <= reach; dx += g) {
        tryAt(dx, dy);
      }
    }
    if (best == double.infinity) continue;
    final (nx, ny) = (bx, by);
    for (var dy = ny - g; dy <= ny + g; dy += math.max(1, g ~/ 4)) {
      for (var dx = nx - g; dx <= nx + g; dx += math.max(1, g ~/ 4)) {
        tryAt(dx, dy);
      }
    }
    // The patch keeps the light of where it goes.
    final shift = [0.0, 0.0, 0.0];
    for (final (x, y) in rim) {
      final a = px(x, y), b = px(x + bx, y + by);
      for (var q = 0; q < 3; q++) {
        shift[q] += (rgba[a + q] - rgba[b + q]) / rim.length;
      }
    }
    final patch = <(int, int, int, int, double)>[];
    for (var y = -out; y <= out; y++) {
      for (var x = -out; x <= out; x++) {
        if (cx + x < 0 || cy + y < 0 || cx + x >= w || cy + y >= h) continue;
        final d = math.sqrt(x * x + y * y);
        if (d > out) continue;
        final k = ((out - d) / ring).clamp(0.0, 1.0);
        final b = px(x + bx, y + by);
        int v(int q) => (rgba[b + q] + shift[q]).round().clamp(0, 255);
        patch.add((px(x, y), v(0), v(1), v(2), k));
      }
    }
    for (final (i, a, b, c, k) in patch) {
      rgba[i] = (rgba[i] * (1 - k) + a * k).round();
      rgba[i + 1] = (rgba[i + 1] * (1 - k) + b * k).round();
      rgba[i + 2] = (rgba[i + 2] * (1 - k) + c * k).round();
    }
  }
}
