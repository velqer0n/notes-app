import 'dart:typed_data';

/// Whether the picture moves: a .gif, .webp or .png of more than one frame.
/// Made smaller, joined or drawn upon it would stand still.
bool isMoving(Uint8List b) {
  bool at(int o, String s) {
    if (o + s.length > b.length) return false;
    for (var i = 0; i < s.length; i++) {
      if (b[o + i] != s.codeUnitAt(i)) return false;
    }
    return true;
  }

  if (at(0, 'GIF8')) return _gifFrames(b);
  if (at(0, 'RIFF') && at(8, 'WEBPVP8X')) {
    return b.length > 20 && b[20] & 2 != 0;
  }
  if (at(1, 'PNG')) {
    // «acTL» stands before the picture itself.
    for (var o = 8; o + 12 <= b.length;) {
      if (at(o + 4, 'acTL')) return true;
      if (at(o + 4, 'IDAT')) return false;
      final n = b[o] << 24 | b[o + 1] << 16 | b[o + 2] << 8 | b[o + 3];
      o += 12 + n;
    }
  }
  return at(4, 'ftypavis');
}

/// Goes over the blocks: more than one picture among them.
bool _gifFrames(Uint8List b) {
  if (b.length < 13) return false;
  int table(int flags) => flags & 0x80 != 0 ? 3 << ((flags & 7) + 1) : 0;
  var o = 13 + table(b[10]), n = 0;
  int past(int o) {
    while (o < b.length && b[o] != 0) {
      o += b[o] + 1;
    }
    return o + 1;
  }

  while (o < b.length) {
    if (b[o] == 0x21) {
      o = past(o + 2);
    } else if (b[o] == 0x2C && o + 9 < b.length) {
      if (++n > 1) return true;
      o = past(o + 10 + table(b[o + 9]) + 1);
    } else {
      break;
    }
  }
  return false;
}
