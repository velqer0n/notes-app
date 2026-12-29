/// A translation of a chapter: words laid over its pages. The pages stay as
/// they are; this is a small file beside them.
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'page_order.dart' show ReadWay;
import 'page_text.dart';
import 'photo_look.dart';

/// A place with words on a page. All sizes are shares of the page's width,
/// the heights too: the page may be shown in any size.
class PageBubble {
  /// What the words of the page take, and where the new ones may lie.
  final List<Box> lines;
  final Box room;

  /// How tall a line is on the page.
  final double size;
  final bool upright;

  /// Of the paper around the words, 0xRRGGBB.
  final int paper;

  final String text;
  String out;

  /// Shown over the page. Words drawn over the picture (sounds) are not,
  /// until asked for.
  bool on;

  /// Written by hand: not translated anew.
  bool own;

  /// Said aloud or not, when the user chose; else as it is shown.
  bool? said;
  bool get aloud => said ?? on;

  PageBubble({
    required this.lines,
    required this.room,
    required this.size,
    this.upright = false,
    this.paper = 0xFFFFFF,
    required this.text,
    this.out = '',
    this.on = true,
    this.own = false,
    this.said,
  });

  Box get box => Box(
    lines.map((x) => x.l).reduce(math.min),
    lines.map((x) => x.t).reduce(math.min),
    lines.map((x) => x.r).reduce(math.max),
    lines.map((x) => x.b).reduce(math.max),
  );

  bool get dark =>
      ((paper >> 16) * 3 + (paper >> 8 & 255) * 6 + (paper & 255)) / 10 < 128;

  static List<int> _pack(Box b) => [
    for (final v in [b.l, b.t, b.r, b.b]) (v * 10000).round(),
  ];
  static Box _open(Object? l) {
    final v = [for (final x in l! as List) (x as num) / 10000];
    return Box(v[0], v[1], v[2], v[3]);
  }

  Map<String, Object> toJson() => {
    'lines': [for (final l in lines) _pack(l)],
    'room': _pack(room),
    'size': (size * 10000).round(),
    if (upright) 'up': true,
    if (paper != 0xFFFFFF) 'paper': paper,
    'text': text,
    'out': out,
    if (!on) 'off': true,
    if (own) 'own': true,
    'say': ?said,
  };

  factory PageBubble.fromJson(Map j) => PageBubble(
    lines: [for (final l in j['lines'] as List) _open(l)],
    room: _open(j['room']),
    size: (j['size'] as num) / 10000,
    upright: j['up'] == true,
    paper: (j['paper'] as num?)?.toInt() ?? 0xFFFFFF,
    text: '${j['text']}',
    out: '${j['out']}',
    on: j['off'] != true,
    own: j['own'] == true,
    said: j['say'] as bool?,
  );
}

/// The words of a chapter in one language, by the page's own contents: a
/// page moved or taken into another chapter keeps them, one replaced does
/// not show words of another.
class ChapterWords {
  final String to;

  /// Of the pages, once it is known.
  String from;
  final Map<String, List<PageBubble>> pages;

  /// Pages the smart translator made; the others are of the light one.
  final Set<String> smart;

  /// Pages whose phrases stand in the order they are said; on older ones
  /// they go from the top down.
  final Set<String> ordered;

  bool isOrdered(String key, ReadWay way) =>
      ordered.contains('$key!') || ordered.contains('$key|${way.name}');

  /// [way] null: put so by hand, never put otherwise.
  void setOrder(String key, ReadWay? way) {
    dropOrder(key);
    ordered.add(way == null ? '$key!' : '$key|${way.name}');
  }

  void dropOrder(String key) =>
      ordered.removeWhere((x) => x == '$key!' || x.startsWith('$key|'));
  ChapterWords(
    this.to, {
    this.from = '',
    Set<String>? smart,
    Set<String>? ordered,
    Map<String, List<PageBubble>>? pages,
  }) : smart = smart ?? {},
       ordered = ordered ?? {},
       pages = pages ?? {};

  /// Who translated: «light», «smart», or «both» when the pages differ.
  /// Pages with nothing to translate say nothing.
  String get by {
    final said = pages.keys.where((k) => pages[k]!.isNotEmpty);
    final n = said.where(smart.contains).length;
    return n == 0
        ? 'light'
        : n == said.length
        ? 'smart'
        : 'both';
  }

  Uint8List toBytes() => utf8.encode(
    jsonEncode({
      'notty': 'words',
      'to': to,
      'from': from,
      if (smart.isNotEmpty) 'smart': [...smart],
      if (ordered.isNotEmpty) 'ordered': [...ordered],
      'pages': {
        for (final e in pages.entries)
          e.key: [for (final b in e.value) b.toJson()],
      },
    }),
  );

  static ChapterWords fromBytes(List<int> b) {
    final j = jsonDecode(utf8.decode(b)) as Map;
    return ChapterWords(
      '${j['to']}',
      from: '${j['from'] ?? ''}',
      smart: {if (j['smart'] case final List l) ...l.whereType<String>()},
      ordered: {if (j['ordered'] case final List l) ...l.whereType<String>()},
      pages: {
        for (final e in ((j['pages'] as Map?) ?? const {}).entries)
          '${e.key}': [
            for (final x in e.value as List) PageBubble.fromJson(x as Map),
          ],
      },
    );
  }
}

/// Words the user wants said another way everywhere in a comic: names.
typedef Fixes = List<(String, String)>;

/// [s] with [fixes] made; whole words only. A capital letter at the start
/// stays one.
String withFixes(String s, Fixes fixes) {
  for (final (a, b) in fixes) {
    if (a.trim().isEmpty) continue;
    s = s.replaceAllMapped(
      RegExp(
        '(?<![\\p{L}\\p{N}])${RegExp.escape(a.trim())}(?![\\p{L}\\p{N}])',
        unicode: true,
        caseSensitive: false,
      ),
      (m) {
        final was = m[0]!;
        final first = was[0];
        return b.isNotEmpty && first != first.toLowerCase()
            ? b[0].toUpperCase() + b.substring(1)
            : b;
      },
    );
  }
  return s;
}

/// Worth translating: letters that make a word, not a number or a speck.
bool saysSomething(TextBlock b) {
  final letters = RegExp(r'\p{L}', unicode: true).allMatches(b.text).length;
  if (letters == 0 || b.sure < 0.55) return false;
  final eastern = RegExp(r'[\u3040-\u30ff\u3400-\u9fff]').hasMatch(b.text);
  return eastern || letters > 1;
}

/// The place of [b] on [p]: its paper, and how far new words may go before
/// they meet something drawn.
PageBubble placeOf(TextBlock b, Pixels p) {
  final w = p.w, h = p.h;
  final size = math.max(4.0, b.size);
  final air = size * 0.18;
  final l = math.max(0, (b.l - air).floor());
  final t = math.max(0, (b.t - air).floor());
  final r = math.min(w, (b.r + air).ceil());
  final bt = math.min(h, (b.b + air).ceil());

  // The paper: the commonest colour between and around the letters.
  final lines = [
    for (final x in b.lines)
      (
        l: math.max(0, (x.box.l - air).floor()),
        t: math.max(0, (x.box.t - air).floor()),
        r: math.min(w, (x.box.r + air).ceil()),
        b: math.min(h, (x.box.b + air).ceil()),
      ),
  ];
  void inside(void Function(int o) f) {
    for (final x in lines) {
      for (var y = x.t; y < x.b; y++) {
        for (var o = (y * w + x.l) * 4; o < (y * w + x.r) * 4; o += 4) {
          f(o);
        }
      }
    }
  }

  // Sixteen steps a channel, each with its neighbours: a colour lying on
  // the edge of two steps counts as one.
  final many = Uint32List(4096);
  inside(
    (o) =>
        many[p.rgba[o] >> 4 << 8 |
            p.rgba[o + 1] >> 4 << 4 |
            p.rgba[o + 2] >> 4]++,
  );
  var top = 0;
  for (var i = 0; i < 4096; i++) {
    if (many[i] > many[top]) top = i;
  }
  final (tr, tg, tb) = (
    (top >> 8) * 16 + 8,
    (top >> 4 & 15) * 16 + 8,
    (top & 15) * 16 + 8,
  );
  var (sr, sg, sb, n) = (0, 0, 0, 0);
  inside((o) {
    if ((p.rgba[o] - tr).abs() < 22 &&
        (p.rgba[o + 1] - tg).abs() < 22 &&
        (p.rgba[o + 2] - tb).abs() < 22) {
      sr += p.rgba[o];
      sg += p.rgba[o + 1];
      sb += p.rgba[o + 2];
      n++;
    }
  });
  n = math.max(1, n);
  final (cr, cg, cb) = (sr ~/ n, sg ~/ n, sb ~/ n);
  bool paper(int o) =>
      (p.rgba[o] - cr).abs() < 34 &&
      (p.rgba[o + 1] - cg).abs() < 34 &&
      (p.rgba[o + 2] - cb).abs() < 34;
  // Letters take up to a half of their line, and their soft edges a little
  // more; on a picture hardly any colour is the commonest.
  var (all, same) = (0, 0);
  inside((o) {
    all++;
    if (paper(o)) same++;
  });
  final on = same > all * 0.42;

  bool clear(int l, int t, int r, int b) {
    if (l < 0 || t < 0 || r > w || b > h) return false;
    var all = 0, ok = 0;
    for (var y = t; y < b; y++) {
      for (var x = l; x < r; x++) {
        all++;
        if (paper((y * w + x) * 4)) ok++;
      }
    }
    return ok >= all * 0.985;
  }

  Box grow(int l, int t, int r, int b, double byW, double byH) {
    final step = math.max(1, (size * 0.12).round());
    final (l0, t0, r0, b0) = (l - byW, t - byH, r + byW, b + byH);
    var (gl, gt, gr, gb) = (true, true, true, true);
    while (gl || gt || gr || gb) {
      if (gl && (gl = l - step >= l0 && clear(l - step, t, l, b))) l -= step;
      if (gr && (gr = r + step <= r0 && clear(r, t, r + step, b))) r += step;
      if (gt && (gt = t - step >= t0 && clear(l, t - step, r, t))) t -= step;
      if (gb && (gb = b + step <= b0 && clear(l, b, r, b + step))) b += step;
    }
    return Box(l.toDouble(), t.toDouble(), r.toDouble(), b.toDouble());
  }

  var room = Box(l.toDouble(), t.toDouble(), r.toDouble(), bt.toDouble());
  if (on) {
    room = grow(l, t, r, bt, size * 4, size * 2);
    // Columns stand in a tall bubble: lower, it leaves more to the sides.
    if (b.upright) {
      for (final k in const [0.12, 0.22, 0.3]) {
        final cut = ((bt - t) * k).round();
        final x = grow(l, t + cut, r, bt - cut, size * 5, 0);
        double good(Box b) => math.min(b.w, b.h * 1.3) * b.h;
        if (good(x) > good(room) * 1.08) room = x;
      }
    }
  }
  Box share(Box b) => Box(b.l / w, b.t / w, b.r / w, b.b / w);
  return PageBubble(
    lines: [
      for (final x in lines)
        share(
          Box(x.l.toDouble(), x.t.toDouble(), x.r.toDouble(), x.b.toDouble()),
        ),
    ],
    room: share(room),
    size: size / w,
    upright: b.upright,
    paper: cr << 16 | cg << 8 | cb,
    text: b.text,
    on: on,
  );
}
