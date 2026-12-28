import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../data/ink_sheet.dart';

/// Draws the lines of a sheet; the canvas is scaled so that the sheet is
/// 1000 wide.
void paintInk(Canvas c, InkLine l) {
  if (l.length == 0) return;
  final marker = l.pen == InkPen.marker;
  final p = Paint()
    ..color = Color(l.color).withValues(
      alpha: marker
          ? 0.35
          : l.pen == InkPen.pencil
          ? 0.75
          : 1,
    )
    ..strokeCap = marker ? StrokeCap.square : StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    ..style = PaintingStyle.stroke
    ..strokeWidth = l.size;
  Offset at(int i) => Offset(l.xs[i].toDouble(), l.ys[i].toDouble());
  if (l.length == 1) {
    c.drawCircle(at(0), l.size / 2, p..style = PaintingStyle.fill);
    return;
  }
  // Pressed evenly (a finger), or see-through: one path, no darker joints.
  final even = l.ps.every((x) => x == l.ps.first);
  if (even || l.pen != InkPen.pen) {
    final path = Path()..moveTo(at(0).dx, at(0).dy);
    for (var i = 1; i < l.length - 1; i++) {
      final m = (at(i) + at(i + 1)) / 2;
      path.quadraticBezierTo(at(i).dx, at(i).dy, m.dx, m.dy);
    }
    path.lineTo(at(l.length - 1).dx, at(l.length - 1).dy);
    c.drawPath(path, p);
    return;
  }
  var from = at(0);
  for (var i = 1; i < l.length; i++) {
    final last = i == l.length - 1;
    final to = last ? at(i) : (at(i) + at(i + 1)) / 2;
    p.strokeWidth = l.size * (0.35 + 1.3 * l.ps[i] / 255);
    c.drawPath(
      Path()
        ..moveTo(from.dx, from.dy)
        ..quadraticBezierTo(at(i).dx, at(i).dy, to.dx, to.dy),
      p,
    );
    from = to;
  }
}

void paintPaper(Canvas c, InkPaper paper, int back, double height) {
  c.drawRect(Rect.fromLTWH(0, 0, 1000, height), Paint()..color = Color(back));
  final dark = Color(back).computeLuminance() < 0.4;
  final p = Paint()
    ..color = dark ? const Color(0x33FFFFFF) : const Color(0x3A4A78B0)
    ..strokeWidth = 1.4;
  const step = 45.0;
  switch (paper) {
    case InkPaper.blank:
      break;
    case InkPaper.lines || InkPaper.grid:
      for (var y = step; y < height; y += step) {
        c.drawLine(Offset(0, y), Offset(1000, y), p);
      }
      if (paper == InkPaper.grid) {
        for (var x = step; x < 1000; x += step) {
          c.drawLine(Offset(x, 0), Offset(x, height), p);
        }
      }
    case InkPaper.dots:
      for (var y = step; y < height; y += step) {
        for (var x = step; x < 1000; x += step) {
          c.drawCircle(Offset(x, y), 2.4, p);
        }
      }
  }
}

/// The sheet as a picture, itself inside.
Future<Uint8List> inkPng(InkSheet s, {int width = 1440}) async {
  // Very long sheets: narrower, so that the picture stays one a phone opens.
  final h = s.height * width / 1000;
  final w = h > 8000 ? math.max(600, width * 8000 ~/ h) : width;
  final k = w / 1000;
  final rec = ui.PictureRecorder();
  final c = Canvas(rec)..scale(k);
  paintPaper(c, s.paper, s.back, s.height.toDouble());
  for (final l in s.lines) {
    paintInk(c, l);
  }
  final pic = rec.endRecording();
  final img = await pic.toImage(w, (s.height * k).round());
  pic.dispose();
  final png = await img.toByteData(format: ui.ImageByteFormat.png);
  img.dispose();
  return s.into(png!.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes));
}
