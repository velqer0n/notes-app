import 'dart:convert';
import 'dart:io' show gzip;
import 'dart:typed_data';

/// What a line of the sheet is drawn with.
enum InkPen { pen, marker, pencil }

/// One line: points in thousandths of the width of the sheet, with how hard
/// each was pressed (0…255).
class InkLine {
  final InkPen pen;
  final int color;

  /// Thickness, in thousandths of the width of the sheet.
  final double size;
  final List<int> xs, ys, ps;
  InkLine(
    this.pen,
    this.color,
    this.size, [
    List<int>? x,
    List<int>? y,
    List<int>? p,
  ]) : xs = x ?? [],
       ys = y ?? [],
       ps = p ?? [];

  int get length => xs.length;
  void add(int x, int y, int p) {
    xs.add(x);
    ys.add(y);
    ps.add(p);
  }

  /// Whether the line passes nearer than [r] to ([x], [y]).
  bool near(double x, double y, double r) {
    final d = (r + size / 2) * (r + size / 2);
    if (length == 1) return _sq(xs[0] - x, ys[0] - y) <= d;
    for (var i = 1; i < length; i++) {
      final ax = xs[i - 1].toDouble(), ay = ys[i - 1].toDouble();
      final bx = xs[i] - ax, by = ys[i] - ay;
      final l = bx * bx + by * by;
      final t = l == 0
          ? 0.0
          : (((x - ax) * bx + (y - ay) * by) / l).clamp(0.0, 1.0);
      if (_sq(ax + bx * t - x, ay + by * t - y) <= d) return true;
    }
    return false;
  }

  static double _sq(double a, double b) => a * a + b * b;
}

/// Paper under the lines.
enum InkPaper {
  blank('Чистый'),
  lines('Линейка'),
  grid('Клетка'),
  dots('Точки');

  final String label;
  const InkPaper(this.label);
}

/// A sheet written by hand. It is kept inside the picture made of it, so
/// wherever the picture goes, it can be written on further.
class InkSheet {
  final InkPaper paper;
  final int back;

  /// Height for a width of 1000; grows as the sheet is written on.
  final int height;
  final List<InkLine> lines;
  const InkSheet({
    this.paper = InkPaper.blank,
    this.back = 0xFFFFFFFF,
    this.height = 1414,
    this.lines = const [],
  });

  InkSheet copyWith({
    InkPaper? paper,
    int? back,
    int? height,
    List<InkLine>? lines,
  }) => InkSheet(
    paper: paper ?? this.paper,
    back: back ?? this.back,
    height: height ?? this.height,
    lines: lines ?? this.lines,
  );

  /// The lowest point written on.
  int get bottom {
    var b = 0;
    for (final l in lines) {
      for (final y in l.ys) {
        if (y > b) b = y;
      }
    }
    return b;
  }

  static List<int> _steps(List<int> v) => [
    for (var i = 0; i < v.length; i++) i == 0 ? v[0] : v[i] - v[i - 1],
  ];
  static List<int> _sums(List<dynamic> v) {
    var s = 0;
    return [for (final d in v) s += d as int];
  }

  Uint8List pack() => Uint8List.fromList(
    gzip.encode(
      utf8.encode(
        jsonEncode({
          'v': 1,
          'paper': paper.name,
          'back': back,
          'h': height,
          'l': [
            for (final l in lines)
              [
                l.pen.name,
                l.color,
                l.size,
                _steps(l.xs),
                _steps(l.ys),
                _steps(l.ps),
              ],
          ],
        }),
      ),
    ),
  );

  static InkSheet unpack(List<int> b) {
    final j = jsonDecode(utf8.decode(gzip.decode(b))) as Map;
    return InkSheet(
      paper: InkPaper.values.asNameMap()[j['paper']] ?? InkPaper.blank,
      back: j['back'] as int,
      height: j['h'] as int,
      lines: [
        for (final l in (j['l'] as List).cast<List<dynamic>>())
          InkLine(
            InkPen.values.asNameMap()[l[0]] ?? InkPen.pen,
            l[1] as int,
            (l[2] as num).toDouble(),
            _sums(l[3] as List),
            _sums(l[4] as List),
            _sums(l[5] as List),
          ),
      ],
    );
  }

  static const _chunk = [0x6E, 0x74, 0x49, 0x6E]; // ntIn: private, may be left

  /// The PNG [png] with this sheet inside.
  Uint8List into(Uint8List png) {
    final data = pack();
    // IEND, the last piece of a PNG, is always 12 bytes long.
    final end = png.length - 12;
    final body = Uint8List.fromList([..._chunk, ...data]);
    final size = ByteData(4)..setUint32(0, data.length);
    final crc = ByteData(4)..setUint32(0, _crc(body));
    return (BytesBuilder(copy: false)
          ..add(Uint8List.sublistView(png, 0, end))
          ..add(size.buffer.asUint8List())
          ..add(body)
          ..add(crc.buffer.asUint8List())
          ..add(Uint8List.sublistView(png, end)))
        .toBytes();
  }

  /// The sheet inside a picture, null when it is no sheet.
  static InkSheet? from(Uint8List png) {
    if (png.length < 20 || png[0] != 0x89 || png[1] != 0x50) return null;
    final d = ByteData.sublistView(png);
    var o = 8;
    while (o + 12 <= png.length) {
      final n = d.getUint32(o);
      if (o + 12 + n > png.length) return null;
      if (png[o + 4] == _chunk[0] &&
          png[o + 5] == _chunk[1] &&
          png[o + 6] == _chunk[2] &&
          png[o + 7] == _chunk[3]) {
        try {
          return unpack(Uint8List.sublistView(png, o + 8, o + 8 + n));
        } catch (_) {
          return null;
        }
      }
      o += 12 + n;
    }
    return null;
  }

  static int _crc(Uint8List b) {
    var c = 0xFFFFFFFF;
    for (final x in b) {
      c ^= x;
      for (var k = 0; k < 8; k++) {
        c = (c & 1) != 0 ? 0xEDB88320 ^ (c >>> 1) : c >>> 1;
      }
    }
    return c ^ 0xFFFFFFFF;
  }
}
