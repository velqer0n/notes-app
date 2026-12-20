/// Applies a bsdiff patch (the BSDIFF40 format the `bsdiff` tool and
/// Python's `bsdiff4` write): the new version of a file from the old one
/// and the difference, a few MB instead of the whole APK.
library;

import 'dart:typed_data';

import 'package:archive/archive.dart' show BZip2Decoder;
import 'package:cryptography/dart.dart' show DartSha256;

/// The new file made of [old] and [patch]. Throws [FormatException] on a
/// patch that is not one or does not fit [old].
Uint8List bspatch(Uint8List old, Uint8List patch) {
  const magic = 'BSDIFF40';
  if (patch.length < 32 || String.fromCharCodes(patch.sublist(0, 8)) != magic) {
    throw const FormatException('not a bsdiff patch');
  }
  final ctrlLen = _off(patch, 8);
  final diffLen = _off(patch, 16);
  final newSize = _off(patch, 24);
  if (ctrlLen < 0 ||
      diffLen < 0 ||
      newSize < 0 ||
      32 + ctrlLen + diffLen > patch.length) {
    throw const FormatException('broken patch header');
  }
  Uint8List bz(int from, int to) =>
      BZip2Decoder().decodeBytes(patch.sublist(from, to), verify: true);
  final ctrl = bz(32, 32 + ctrlLen);
  final diff = bz(32 + ctrlLen, 32 + ctrlLen + diffLen);
  final extra = bz(32 + ctrlLen + diffLen, patch.length);

  final out = Uint8List(newSize);
  var oldPos = 0, newPos = 0, c = 0, d = 0, e = 0;
  while (newPos < newSize) {
    if (c + 24 > ctrl.length) throw const FormatException('short control');
    final x = _off(ctrl, c), y = _off(ctrl, c + 8), z = _off(ctrl, c + 16);
    c += 24;
    if (x < 0 || y < 0 || newPos + x > newSize || d + x > diff.length) {
      throw const FormatException('bad control (diff)');
    }
    for (var i = 0; i < x; i++) {
      final o = oldPos + i;
      final b = diff[d + i] + (o >= 0 && o < old.length ? old[o] : 0);
      out[newPos + i] = b & 0xff;
    }
    d += x;
    newPos += x;
    oldPos += x;
    if (newPos + y > newSize || e + y > extra.length) {
      throw const FormatException('bad control (extra)');
    }
    out.setRange(newPos, newPos + y, extra, e);
    e += y;
    newPos += y;
    oldPos += z;
  }
  return out;
}

/// bsdiff's 8-byte number: little-endian, the top bit is the sign.
int _off(Uint8List b, int at) {
  var y = b[at + 7] & 0x7f;
  for (var i = 6; i >= 0; i--) {
    y = y * 256 + b[at + i];
  }
  return (b[at + 7] & 0x80) != 0 ? -y : y;
}

/// SHA-256 as lowercase hex, computed here (it runs in an isolate too).
String sha256Hex(List<int> data) => const DartSha256()
    .hashSync(data)
    .bytes
    .map((b) => b.toRadixString(16).padLeft(2, '0'))
    .join();
