/// The dots of .tiff and .psd files. The package for pictures reads packed
/// TIFFs wrong and knows no colours of print, so only faxes and .jpg parts
/// are left to it.
library;

import 'dart:io' show ZLibDecoder;
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

class TooBig implements Exception {
  final int width, height;
  const TooBig(this.width, this.height);
}

/// More does not fit into the memory of a phone.
const _mostPixels = 60000000;

void _check(int w, int h) {
  if (w <= 0 || h <= 0) throw const FormatException();
  if (w * h > _mostPixels) throw TooBig(w, h);
}

/// Paints without the ink: C, M, Y and K, all 0..255, 0 = no ink.
void _ink(Uint8List out, int at, int c, int m, int y, int k) {
  final light = 255 - k;
  out[at] = (255 - c) * light ~/ 255;
  out[at + 1] = (255 - m) * light ~/ 255;
  out[at + 2] = (255 - y) * light ~/ 255;
}

img.Image _made(int w, int h, Uint8List rgba) => img.Image.fromBytes(
  width: w,
  height: h,
  bytes: rgba.buffer,
  numChannels: 4,
);

/// Many equal bytes in a row said as one; [at] moves on.
Uint8List _packBits(Uint8List b, int from, int to, int size) {
  final out = Uint8List(size);
  var n = 0;
  for (var i = from; i < to && n < size;) {
    final c = b[i++];
    if (c < 128) {
      for (var k = 0; k <= c && i < to && n < size; k++) {
        out[n++] = b[i++];
      }
    } else if (c > 128 && i < to) {
      final v = b[i++];
      for (var k = 0; k < 257 - c && n < size; k++) {
        out[n++] = v;
      }
    }
  }
  return out;
}

// ---- .tiff

Uint8List _lzw(Uint8List b, int size) {
  final out = Uint8List(size);
  final from = Int32List(4097), long = Int32List(4097);
  var n = 0, next = 258, bits = 9, prev = -1;
  var buf = 0, have = 0;
  for (final x in b) {
    buf = (buf << 8 | x) & 0xFFFFFFFF;
    have += 8;
    while (have >= bits) {
      final code = buf >> (have - bits) & ((1 << bits) - 1);
      have -= bits;
      if (code == 257) return out;
      if (code == 256) {
        next = 258;
        bits = 9;
        prev = -1;
        continue;
      }
      final start = n;
      if (code < 256) {
        if (n >= size) return out;
        out[n++] = code;
      } else {
        // A word is what was said before it and one letter more: it lies in
        // what is written already.
        if (code > next || prev < 0 || code >= 4097) {
          throw const FormatException();
        }
        final at = code == next ? prev : from[code];
        final l = code == next ? start - prev + 1 : long[code];
        for (var k = 0; k < l && n < size; k++) {
          out[n++] = out[at + k];
        }
      }
      if (prev >= 0 && next < 4096) {
        from[next] = prev;
        long[next] = start - prev + 1;
        next++;
      }
      prev = start;
      if (next >= 511 && bits == 9) bits = 10;
      if (next >= 1023 && bits == 10) bits = 11;
      if (next >= 2047 && bits == 11) bits = 12;
      if (n >= size) return out;
    }
  }
  return out;
}

img.Image? readTiff(Uint8List b) {
  final d = ByteData.sublistView(b);
  final e = b[0] == 0x49 ? Endian.little : Endian.big;
  final at = d.getUint32(4, e);
  final n = d.getUint16(at, e);
  final tags = <int, List<int>>{};
  for (var i = 0; i < n; i++) {
    final p = at + 2 + i * 12;
    final type = d.getUint16(p + 2, e), count = d.getUint32(p + 4, e);
    final size = const {1: 1, 3: 2, 4: 4}[type];
    if (size == null || count > 1 << 22) continue;
    final from = size * count <= 4 ? p + 8 : d.getUint32(p + 8, e);
    if (from + size * count > b.length) continue;
    tags[d.getUint16(p, e)] = [
      for (var k = 0; k < count; k++)
        switch (size) {
          1 => b[from + k],
          2 => d.getUint16(from + k * 2, e),
          _ => d.getUint32(from + k * 4, e),
        },
    ];
  }
  int one(int tag, int other) => tags[tag]?.firstOrNull ?? other;
  final w = one(256, 0), h = one(257, 0);
  _check(w, h);
  final pack = one(259, 1);
  if (const {2, 3, 4, 6, 7}.contains(pack)) return img.TiffDecoder().decode(b);
  final bits = one(258, 1), per = one(277, 1);
  final ink = one(262, 1), split = one(284, 1) == 2;
  final guess = one(317, 1), reversed = one(266, 1) == 2;
  if (!const {1, 5, 8, 32773, 32946}.contains(pack) ||
      !const {1, 2, 4, 8, 16}.contains(bits) ||
      !const {0, 1, 2, 3, 5}.contains(ink) ||
      one(339, 1) != 1 ||
      guess > 2 ||
      reversed ||
      per > 8 ||
      bits < 8 && per != 1) {
    return null;
  }
  if (ink == 2 && per < 3 || ink == 5 && per < 4) return null;
  final tiled = tags.containsKey(322);
  final tw = tiled ? one(322, w) : w;
  final th = tiled ? one(323, h) : math.min(one(278, h), h);
  if (tw <= 0 || th <= 0 || tw > w + 65536 || th > h + 65536) return null;
  final places = tags[tiled ? 324 : 273], sizes = tags[tiled ? 325 : 279];
  if (places == null) return null;
  final colours = tags[320];
  final extra = one(338, 0);
  final used = math.min(
    per,
    ink == 5
        ? 5
        : ink == 2
        ? 4
        : 2,
  );
  final inOne = split ? 1 : per;
  final line = (tw * inOne * bits + 7) ~/ 8;
  final across = (w + tw - 1) ~/ tw, down = (h + th - 1) ~/ th;
  final all = across * down;
  final out = Uint8List(w * h * 4);
  // The parts of a dot, 0..255 (numbers of [colours] stay as they are).
  final dots = Uint8List(w * h * used);
  for (var i = 0; i < places.length; i++) {
    final plane = split ? i ~/ all : 0, k = split ? i % all : i;
    if (k >= all || plane >= used) continue;
    final x0 = k % across * tw, y0 = k ~/ across * th;
    // The last strip is shorter, a tile never is.
    final rows = tiled ? th : math.min(th, h - y0);
    final from = places[i];
    final to = math.min(
      b.length,
      from + (sizes?.elementAtOrNull(i) ?? line * rows),
    );
    if (from >= to) continue;
    final size = line * rows;
    final raw = Uint8List.sublistView(b, from, to);
    var got = switch (pack) {
      1 => Uint8List.fromList(raw),
      5 => _lzw(raw, size),
      32773 => _packBits(raw, 0, raw.length, size),
      _ => Uint8List.fromList(ZLibDecoder().convert(raw)),
    };
    if (got.length < size) got = Uint8List(size)..setAll(0, got);
    final gd = ByteData.sublistView(got);
    if (guess == 2) {
      // Each dot is said as its difference from the one at its left.
      for (var y = 0; y < rows; y++) {
        final s = y * line;
        if (bits == 8) {
          for (var x = inOne; x < line; x++) {
            got[s + x] += got[s + x - inOne];
          }
        } else if (bits == 16) {
          for (var x = inOne * 2; x + 1 < line; x += 2) {
            gd.setUint16(
              s + x,
              gd.getUint16(s + x, e) + gd.getUint16(s + x - inOne * 2, e),
              e,
            );
          }
        }
      }
    }
    final top = (1 << bits) - 1;
    for (var y = 0; y < rows && y0 + y < h; y++) {
      for (var x = 0; x < tw && x0 + x < w; x++) {
        final to = ((y0 + y) * w + x0 + x) * used;
        for (var c = 0; c < inOne; c++) {
          final part = split ? plane : c;
          if (part >= used) break;
          final i = x * inOne + c;
          final v = switch (bits) {
            8 => got[y * line + i],
            16 => gd.getUint16(y * line + i * 2, e) >> (ink == 3 ? 0 : 8),
            _ =>
              got[y * line + (i * bits >> 3)] >> (8 - bits - (i * bits & 7)) &
                  top,
          };
          dots[to + part] = bits < 8 && ink != 3 ? v * 255 ~/ top : v;
        }
      }
    }
  }
  for (var i = 0; i < w * h; i++) {
    final p = i * used, q = i * 4;
    var clear = 255;
    switch (ink) {
      case 0 || 1:
        final v = ink == 0 ? 255 - dots[p] : dots[p];
        out[q] = out[q + 1] = out[q + 2] = v;
        if (used > 1 && extra > 0) clear = dots[p + 1];
      case 2:
        out[q] = dots[p];
        out[q + 1] = dots[p + 1];
        out[q + 2] = dots[p + 2];
        if (used > 3 && extra > 0) clear = dots[p + 3];
      case 3:
        final l = (colours?.length ?? 0) ~/ 3, v = dots[p];
        if (v < l) {
          out[q] = colours![v] >> 8;
          out[q + 1] = colours[l + v] >> 8;
          out[q + 2] = colours[l * 2 + v] >> 8;
        }
      case 5:
        _ink(out, q, dots[p], dots[p + 1], dots[p + 2], dots[p + 3]);
    }
    out[q + 3] = clear;
  }
  return img.bakeOrientation(
    _made(w, h, out)..exif.imageIfd['Orientation'] = one(274, 1),
  );
}

// ---- .psd

/// Photoshop keeps the whole picture, all layers put together, at the end.
img.Image? readPsd(Uint8List b) {
  final d = ByteData.sublistView(b);
  if (d.getUint16(4) != 1) return null;
  final per = d.getUint16(12), h = d.getUint32(14), w = d.getUint32(18);
  final bits = d.getUint16(22), kind = d.getUint16(24);
  _check(w, h);
  final need = const {1: 1, 2: 1, 3: 3, 4: 4, 8: 1}[kind];
  if (need == null || per < need || bits != 8 && bits != 16) return null;
  var at = 26;
  final colours = Uint8List.sublistView(b, at + 4, at + 4 + d.getUint32(at));
  for (var i = 0; i < 3; i++) {
    at += 4 + d.getUint32(at);
  }
  final pack = d.getUint16(at);
  at += 2;
  if (pack > 1) return null;
  final line = w * bits ~/ 8, step = bits ~/ 8;
  final parts = <Uint8List>[];
  if (pack == 0) {
    for (var c = 0; c < need; c++) {
      parts.add(Uint8List.sublistView(b, at, at += line * h));
    }
  } else {
    final sizes = at;
    at += per * h * 2;
    for (var c = 0; c < need; c++) {
      final part = Uint8List(line * h);
      for (var y = 0; y < h; y++) {
        final n = d.getUint16(sizes + (c * h + y) * 2);
        part.setAll(y * line, _packBits(b, at, at + n, line));
        at += n;
      }
      parts.add(part);
    }
  }
  final out = Uint8List(w * h * 4);
  for (var i = 0; i < w * h; i++) {
    final p = i * step, q = i * 4;
    final v = parts[0][p];
    switch (kind) {
      case 3:
        out[q] = v;
        out[q + 1] = parts[1][p];
        out[q + 2] = parts[2][p];
      // The ink lies turned over here.
      case 4:
        _ink(
          out,
          q,
          255 - v,
          255 - parts[1][p],
          255 - parts[2][p],
          255 - parts[3][p],
        );
      case 2 when colours.length >= 768:
        out[q] = colours[v];
        out[q + 1] = colours[256 + v];
        out[q + 2] = colours[512 + v];
      default:
        out[q] = out[q + 1] = out[q + 2] = v;
    }
    out[q + 3] = 255;
  }
  return _made(w, h, out);
}
