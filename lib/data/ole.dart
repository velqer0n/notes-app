/// The box old Office files lie in (.ppt, .doc, .xls): a small disk with
/// files of its own.
library;

import 'dart:typed_data';

class OleError implements Exception {
  const OleError();
}

bool looksOle(Uint8List b) =>
    b.length > 512 &&
    b[0] == 0xD0 &&
    b[1] == 0xCF &&
    b[2] == 0x11 &&
    b[3] == 0xE0;

/// The files of its top folder and those under it, by name.
Map<String, Uint8List> readOle(Uint8List b) {
  final d = ByteData.sublistView(b);
  int u32(int at) {
    if (at < 0 || at + 4 > b.length) throw const OleError();
    return d.getUint32(at, Endian.little);
  }

  const last = 0xFFFFFFFA; // this and more: no next one
  if (!looksOle(b)) throw const OleError();
  final big = 1 << d.getUint16(30, Endian.little);
  final small = 1 << d.getUint16(32, Endian.little);
  if (big != 512 && big != 4096 || small != 64) throw const OleError();
  int place(int s) => (s + 1) * big;

  // Where the table of sectors lies: 109 places here, the rest in a chain.
  final fats = <int>[for (var i = 0; i < 109; i++) u32(76 + i * 4)];
  var more = u32(68);
  for (var guard = 0; more < last && guard < b.length ~/ big; guard++) {
    for (var i = 0; i < big ~/ 4 - 1; i++) {
      fats.add(u32(place(more) + i * 4));
    }
    more = u32(place(more) + big - 4);
  }
  final next = <int>[
    for (final f in fats)
      if (f < last)
        for (var i = 0; i < big ~/ 4; i++)
          place(f) + i * 4 + 4 <= b.length ? u32(place(f) + i * 4) : last,
  ];
  Uint8List chain(int s, [int? size]) {
    final out = BytesBuilder(copy: false);
    for (var n = 0; s < last && (size == null || out.length < size); n++) {
      if (s >= next.length || n > next.length) throw const OleError();
      final at = place(s);
      if (at >= b.length) throw const OleError();
      out.add(b.sublist(at, at + big > b.length ? b.length : at + big));
      s = next[s];
    }
    final all = out.takeBytes();
    return size == null || size >= all.length ? all : all.sublist(0, size);
  }

  final dir = chain(u32(48));
  final dd = ByteData.sublistView(dir);
  final minis = ByteData.sublistView(chain(u32(60)));
  Uint8List? pool;
  final out = <String, Uint8List>{};
  for (var at = 0; at + 128 <= dir.length; at += 128) {
    final kind = dir[at + 66];
    final long = dd.getUint16(at + 64, Endian.little);
    final start = dd.getUint32(at + 116, Endian.little);
    final size = dd.getUint32(at + 120, Endian.little);
    if (kind == 5) pool = chain(start, size);
    if (kind != 2 || long < 2 || long > 64) continue;
    final name = String.fromCharCodes([
      for (var i = 0; i < long - 2; i += 2) dd.getUint16(at + i, Endian.little),
    ]);
    if (size >= u32(56)) {
      out.putIfAbsent(name, () => chain(start, size));
      continue;
    }
    // Little ones lie together in the file of the root.
    final p = pool ?? Uint8List(0);
    final got = BytesBuilder(copy: false);
    var s = start;
    for (var n = 0; s < last && got.length < size; n++) {
      if ((s + 1) * 4 > minis.lengthInBytes || n > minis.lengthInBytes) break;
      final from = s * small;
      if (from + small > p.length) break;
      got.add(p.sublist(from, from + small));
      s = minis.getUint32(s * 4, Endian.little);
    }
    final all = got.takeBytes();
    out.putIfAbsent(name, () => size < all.length ? all.sublist(0, size) : all);
  }
  return out;
}
