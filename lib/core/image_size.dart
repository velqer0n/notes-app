import 'dart:typed_data';

import 'avif.dart';

(int, int)? _tiffSize(Uint8List b) {
  final little = b[0] == 0x49 && b[1] == 0x49 && b[2] == 0x2A && b[3] == 0;
  if (!little && !(b[0] == 0x4D && b[1] == 0x4D && b[2] == 0 && b[3] == 0x2A)) {
    return null;
  }
  final d = ByteData.sublistView(b), e = little ? Endian.little : Endian.big;
  final at = d.getUint32(4, e);
  if (at + 2 > b.length) return null;
  var w = 0, h = 0;
  for (var i = 0, o = at + 2; i < d.getUint16(at, e); i++, o += 12) {
    if (o + 12 > b.length) return null;
    final tag = d.getUint16(o, e);
    if (tag != 256 && tag != 257) continue;
    final x = d.getUint16(o + 2, e) == 3
        ? d.getUint16(o + 8, e)
        : d.getUint32(o + 8, e);
    tag == 256 ? w = x : h = x;
  }
  return w > 0 && h > 0 ? (w, h) : null;
}

/// Width and height read from the header of a PNG, JPEG, GIF, BMP or WebP
/// file, without decoding it. Null when the format is not recognised.
(int, int)? imageSize(Uint8List b) {
  int u16be(int o) => (b[o] << 8) | b[o + 1];
  int u16le(int o) => b[o] | (b[o + 1] << 8);
  int u32be(int o) =>
      (b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3];
  int u32le(int o) =>
      b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24);
  if (b.length < 26) return null;
  if (avifInfo(b) ?? heicInfo(b) case final a?) return (a.width, a.height);
  if (_tiffSize(b) case final t?) return t;
  // PNG
  if (b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47) {
    return (u32be(16), u32be(20));
  }
  // GIF
  if (b[0] == 0x47 && b[1] == 0x49 && b[2] == 0x46) return (u16le(6), u16le(8));
  // BMP (height may be negative = top-down)
  if (b[0] == 0x42 && b[1] == 0x4D) {
    final h = u32le(22).toSigned(32).abs();
    return (u32le(18).toSigned(32).abs(), h);
  }
  // WebP
  if (b.length > 30 &&
      b[0] == 0x52 &&
      b[1] == 0x49 &&
      b[8] == 0x57 &&
      b[9] == 0x45) {
    final chunk = String.fromCharCodes(b.sublist(12, 16));
    if (chunk == 'VP8 ') return (u16le(26) & 0x3FFF, u16le(28) & 0x3FFF);
    if (chunk == 'VP8L') {
      final v = u32le(21);
      return ((v & 0x3FFF) + 1, ((v >> 14) & 0x3FFF) + 1);
    }
    if (chunk == 'VP8X') {
      final w = (b[24] | (b[25] << 8) | (b[26] << 16)) + 1;
      final h = (b[27] | (b[28] << 8) | (b[29] << 16)) + 1;
      return (w, h);
    }
    return null;
  }
  // JPEG: walk the markers to the first SOFn.
  if (b[0] == 0xFF && b[1] == 0xD8) {
    var o = 2;
    while (o + 9 < b.length) {
      if (b[o] != 0xFF) {
        o++;
        continue;
      }
      final m = b[o + 1];
      if (m == 0xD8 || m == 0x01 || (m >= 0xD0 && m <= 0xD7) || m == 0xFF) {
        o += m == 0xFF ? 1 : 2;
        continue;
      }
      final len = u16be(o + 2);
      final sof = m >= 0xC0 && m <= 0xCF && m != 0xC4 && m != 0xC8 && m != 0xCC;
      if (sof) return (u16be(o + 7), u16be(o + 5));
      o += 2 + len;
    }
  }
  return null;
}
