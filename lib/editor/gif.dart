import 'dart:typed_data';

/// Writes an animated GIF: 256 colours of its own for each picture, chosen
/// by how much of the picture they take, and what did not change left out.
class GifWriter {
  final int width, height;
  final _out = BytesBuilder(copy: false);
  Uint8List? _last;
  bool _started = false;
  GifWriter(this.width, this.height);

  void _word(int v) => _out.add([v & 255, v >> 8 & 255]);

  /// Adds a picture (RGBA) seen for [hundredths] of a second.
  void add(Uint8List rgba, int hundredths) {
    if (!_started) {
      _started = true;
      _out.add('GIF89a'.codeUnits);
      _word(width);
      _word(height);
      _out.add([0x70, 0, 0]);
      _out.add([0x21, 0xFF, 11, ...'NETSCAPE2.0'.codeUnits, 3, 1, 0, 0, 0]);
    }
    final n = width * height;
    // 15 bits of colour are enough to choose by.
    final count = Uint32List(1 << 15);
    final last = _last;
    final same = Uint8List(n);
    for (var i = 0, p = 0; i < n; i++, p += 4) {
      if (last != null &&
          (rgba[p] - last[p]).abs() < 4 &&
          (rgba[p + 1] - last[p + 1]).abs() < 4 &&
          (rgba[p + 2] - last[p + 2]).abs() < 4) {
        same[i] = 1;
      } else {
        count[_bin(rgba, p)]++;
      }
    }
    final (palette, of) = _choose(count);
    // What was shown stays where nothing is drawn, so that is what the next
    // one is compared with.
    final shown = last == null
        ? Uint8List.fromList(rgba)
        : Uint8List.fromList(last);
    final index = Uint8List(n);
    for (var i = 0, p = 0; i < n; i++, p += 4) {
      if (same[i] == 1) {
        index[i] = 255;
      } else {
        index[i] = of[_bin(rgba, p)];
        shown[p] = rgba[p];
        shown[p + 1] = rgba[p + 1];
        shown[p + 2] = rgba[p + 2];
      }
    }
    _last = shown;
    _out.add([0x21, 0xF9, 4, 0x05]);
    _word(hundredths);
    _out.add([255, 0]);
    _out.addByte(0x2C);
    _word(0);
    _word(0);
    _word(width);
    _word(height);
    _out.addByte(0x87);
    _out.add(palette);
    _pack(index);
  }

  static int _bin(Uint8List b, int p) =>
      b[p] >> 3 << 10 | b[p + 1] >> 3 << 5 | b[p + 2] >> 3;

  /// Up to 255 colours: the box of colours with most in it, and widest, is
  /// cut in two until there are enough.
  static (Uint8List, Uint8List) _choose(Uint32List count) {
    final used = [
      for (var i = 0; i < count.length; i++)
        if (count[i] > 0) i,
    ];
    final palette = Uint8List(256 * 3);
    final of = Uint8List(1 << 15);
    if (used.isEmpty) return (palette, of);
    int part(int c, int k) => c >> (10 - 5 * k) & 31;
    ({List<int> all, int axis, int score}) box(List<int> all) {
      var axis = 0, wide = -1, many = 0;
      for (final c in all) {
        many += count[c];
      }
      for (var k = 0; k < 3; k++) {
        var lo = 31, hi = 0;
        for (final c in all) {
          final v = part(c, k);
          if (v < lo) lo = v;
          if (v > hi) hi = v;
        }
        if (hi - lo > wide) {
          wide = hi - lo;
          axis = k;
        }
      }
      return (all: all, axis: axis, score: wide * wide * (many + 50));
    }

    final boxes = [box(used)];
    while (boxes.length < 255) {
      var best = 0;
      for (var i = 1; i < boxes.length; i++) {
        if (boxes[i].score > boxes[best].score) best = i;
      }
      final b = boxes[best];
      if (b.score == 0) break;
      final all = b.all
        ..sort((x, y) => part(x, b.axis).compareTo(part(y, b.axis)));
      final half = all.fold<int>(0, (s, c) => s + count[c]) ~/ 2;
      var sum = 0, at = 0;
      while (at < all.length - 1 && (at == 0 || sum + count[all[at]] <= half)) {
        sum += count[all[at++]];
      }
      // Colours of one value along the axis stay together where they can.
      boxes[best] = box(all.sublist(0, at));
      boxes.add(box(all.sublist(at)));
    }
    for (final (i, b) in boxes.indexed) {
      final sum = [0, 0, 0];
      var many = 0;
      for (final c in b.all) {
        many += count[c];
        for (var k = 0; k < 3; k++) {
          sum[k] += part(c, k) * count[c];
        }
        of[c] = i;
      }
      for (var k = 0; k < 3; k++) {
        palette[i * 3 + k] = (sum[k] * 255 / (many * 31)).round();
      }
    }
    return (palette, of);
  }

  /// LZW, as GIF wants it.
  void _pack(Uint8List index) {
    const clear = 256, end = 257;
    _out.addByte(8);
    final block = Uint8List(255);
    var filled = 0, bits = 0, held = 0;
    void byte(int b) {
      block[filled++] = b;
      if (filled == 255) {
        _out.addByte(255);
        _out.add(Uint8List.fromList(block));
        filled = 0;
      }
    }

    var size = 9;
    void put(int code) {
      held |= code << bits;
      bits += size;
      while (bits >= 8) {
        byte(held & 255);
        held >>= 8;
        bits -= 8;
      }
    }

    var next = 258;
    final known = <int, int>{};
    put(clear);
    var now = index[0];
    for (var i = 1; i < index.length; i++) {
      final k = now << 8 | index[i];
      final had = known[k];
      if (had != null) {
        now = had;
        continue;
      }
      put(now);
      if (next < 4096) {
        if (next == 1 << size) size++;
        known[k] = next++;
      } else {
        put(clear);
        known.clear();
        next = 258;
        size = 9;
      }
      now = index[i];
    }
    put(now);
    if (next < 4096 && next == 1 << size) size++;
    put(end);
    if (bits > 0) byte(held & 255);
    if (filled > 0) {
      _out.addByte(filled);
      _out.add(Uint8List.sublistView(block, 0, filled));
    }
    _out.addByte(0);
  }

  Uint8List finish() {
    _out.addByte(0x3B);
    return _out.takeBytes();
  }
}
