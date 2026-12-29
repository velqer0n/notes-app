import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../data/page_words.dart';
import '../../data/photo_look.dart' show Box;

/// Draws the words of a translation over a page. Texts are laid out once
/// for a size: turning and moving the page only draws them.
class WordsPaint {
  final List<PageBubble> words;
  WordsPaint(this.words);

  final _laid = <(int, int), TextPainter>{};

  TextPainter _text(int i, double wide) {
    final b = words[i];
    final key = (i, wide.round());
    if (_laid[key] case final t?) return t;
    if (_laid.length > 200) _laid.clear();
    return _laid[key] = fitWords(
      b.out,
      Size(b.room.w * wide, b.room.h * wide),
      b.size * wide * (b.upright ? 1.05 : 1.1),
      dark: b.dark,
    );
  }

  /// Whether a translated phrase lies at [p].
  bool at(Offset p, Rect page) {
    final x = (p.dx - page.left) / page.width;
    final y = (p.dy - page.top) / page.width;
    return words.any(
      (b) =>
          b.on &&
          b.out.isNotEmpty &&
          [
            b.box,
            b.room,
          ].any((r) => x >= r.l && x <= r.r && y >= r.t && y <= r.b),
    );
  }

  /// [page] is where the whole page would lie on the canvas; what is shown
  /// may be a part of it.
  void paint(Canvas canvas, Rect page) {
    final wide = page.width;
    Rect of(Box l) => Rect.fromLTRB(
      page.left + l.l * wide,
      page.top + l.t * wide,
      page.left + l.r * wide,
      page.top + l.b * wide,
    );
    for (final (i, b) in words.indexed) {
      if (!b.on || b.out.isEmpty) continue;
      final paper = Paint()..color = Color(0xFF000000 | b.paper);
      final round = Radius.circular(b.size * wide * 0.35);
      for (final l in b.lines) {
        canvas.drawRRect(RRect.fromRectAndRadius(of(l), round), paper);
      }
      final t = _text(i, wide);
      final room = of(b.room);
      t.paint(canvas, room.center - Offset(t.width / 2, t.height / 2));
    }
  }
}

/// How wide [word] is, in shares of its size.
double wordWide(String word) =>
    (TextPainter(
      text: TextSpan(
        text: word,
        style: const TextStyle(
          fontFamily: 'Roboto',
          fontSize: 100,
          fontWeight: FontWeight.w500,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout()).width /
    99;

/// [s] as big as it goes into [room] whole, no word torn; not bigger than
/// [most].
TextPainter fitWords(String s, Size room, double most, {bool dark = false}) {
  TextPainter lay(double size) => TextPainter(
    text: TextSpan(
      text: s,
      style: TextStyle(
        color: dark ? Colors.white : Colors.black,
        fontFamily: 'Roboto',
        fontSize: size,
        height: 1.08,
        fontWeight: FontWeight.w500,
      ),
    ),
    textAlign: TextAlign.center,
    textDirection: TextDirection.ltr,
  )..layout(maxWidth: math.max(1, room.width));
  // By words as they are written: a line may break before a lone «!» too.
  var longest = 0.0;
  for (final x in s.split(RegExp(r'\s+'))) {
    longest = math.max(longest, wordWide(x));
  }
  final eastern = RegExp(r'[\u3040-\u30ff\u3400-\u9fff]').hasMatch(s);
  bool fits(TextPainter t) =>
      t.height <= room.height &&
      (eastern || longest * t.text!.style!.fontSize! <= room.width);
  var hi = math.max(2.0, most), lo = math.max(1.0, most * 0.25);
  var best = lay(hi);
  if (fits(best)) return best;
  best = lay(lo);
  for (var k = 0; k < 7; k++) {
    final m = (hi + lo) / 2;
    final t = lay(m);
    if (fits(t)) {
      best = t;
      lo = m;
    } else {
      hi = m;
    }
  }
  return best;
}
