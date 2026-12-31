/// AVIF read by our own decoder. The one of the phone takes a picture with
/// ten bits a colour for one with eight: it comes out green, striped and
/// half as wide, or does not come at all.
library;

import 'dart:typed_data';

/// Turns an AVIF into a picture any decoder reads (BMP); set where there is
/// such a decoder. Null: the phone's own one is left to do it.
Future<Uint8List?> Function(Uint8List avif)? avifDecoder;

bool _says(Uint8List b, int o, String s) {
  if (o < 0 || b.length < o + s.length) return false;
  for (var i = 0; i < s.length; i++) {
    if (b[o + i] != s.codeUnitAt(i)) return false;
  }
  return true;
}

/// A still AVIF. One that moves is left to the phone.
bool isAvif(Uint8List b) {
  if (!_says(b, 4, 'ftyp')) return false;
  if (_says(b, 8, 'avif')) return true;
  // Called otherwise, it still says that it can be read as one.
  if (!_says(b, 8, 'mif1') && !_says(b, 8, 'miaf')) return false;
  final end = b[2] << 8 | b[3];
  for (var o = 16; o + 4 <= end && o + 4 <= b.length; o += 4) {
    if (_says(b, o, 'avif')) return true;
  }
  return false;
}

/// Size and bits a colour, by the beginning of the file.
({int width, int height, int depth})? avifInfo(Uint8List b) {
  if (!isAvif(b)) return null;
  int u32(int o) => b[o] << 24 | b[o + 1] << 16 | b[o + 2] << 8 | b[o + 3];
  final end = b.length < 1 << 16 ? b.length : 1 << 16;
  var (w, h, depth) = (0, 0, 8);
  for (var o = 12; o + 16 <= end; o++) {
    // Of tiles and the whole the whole is the biggest.
    if (_says(b, o, 'ispe')) {
      final (x, y) = (u32(o + 8), u32(o + 12));
      if (x > 0 && y > 0 && x < 1 << 17 && y < 1 << 17 && x * y > w * h) {
        (w, h) = (x, y);
      }
    } else if (_says(b, o, 'av1C') && b[o + 4] == 0x81) {
      if (b[o + 6] & 0x40 != 0) depth = b[o + 6] & 0x20 != 0 ? 12 : 10;
    } else if (_says(b, o, 'mdat')) {
      break;
    }
  }
  return w == 0 ? null : (width: w, height: h, depth: depth);
}

/// [b] as it can be given to the decoder of Flutter or of the phone.
Future<Uint8List> drawable(Uint8List b) async {
  final d = avifDecoder;
  if (d == null || !isAvif(b)) return b;
  try {
    return await d(b) ?? b;
  } catch (_) {
    return b;
  }
}
