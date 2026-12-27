/// What a video is — its size, length, frames a second — read from the
/// table inside the file. Only that table is read (and decrypted), not the
/// gigabytes around it.
library;

import 'dart:typed_data';

import '../data/page_zip.dart' show ByteSource;
import 'platform_services.dart' show VideoInfo;

/// A table bigger than this is not of a sane file.
const _most = 64 << 20;

typedef _Box = ({String type, int from, int to});

/// Null: not an mp4 or mov, or it does not say.
Future<VideoInfo?> readMp4(ByteSource s) async {
  try {
    final all = await s.length();
    var at = 0;
    // A file has a handful of boxes at the top: more are of something else.
    for (var i = 0; i < 64 && at + 8 <= all; i++) {
      final b = ByteData.sublistView(await s.read(at, 16));
      var size = b.getUint32(0);
      var head = 8;
      final type = _name(b, 4);
      if (i == 0 &&
          !const {
            'ftyp',
            'moov',
            'wide',
            'free',
            'mdat',
            'skip',
          }.contains(type)) {
        return null;
      }
      if (size == 1 && b.lengthInBytes == 16) {
        size = b.getUint64(8);
        head = 16;
      } else if (size == 0) {
        size = all - at;
      }
      if (size < head) return null;
      if (type == 'moov') {
        if (size > _most) return null;
        return _moov(
          ByteData.sublistView(await s.read(at + head, size - head)),
          all,
        );
      }
      at += size;
    }
  } catch (_) {
    // Cut off or spoiled: nothing is known of it.
  }
  return null;
}

String _name(ByteData d, int at) =>
    String.fromCharCodes([for (var i = 0; i < 4; i++) d.getUint8(at + i)]);

Iterable<_Box> _boxes(ByteData d, int from, int to) sync* {
  var at = from;
  while (at + 8 <= to) {
    var size = d.getUint32(at);
    var head = 8;
    if (size == 1 && at + 16 <= to) {
      size = d.getUint64(at + 8);
      head = 16;
    } else if (size == 0) {
      size = to - at;
    }
    if (size < head || at + size > to) return;
    yield (type: _name(d, at + 4), from: at + head, to: at + size);
    at += size;
  }
}

_Box? _find(ByteData d, _Box? b, List<String> path) {
  for (final t in path) {
    if (b == null) return null;
    b = _boxes(d, b.from, b.to).where((x) => x.type == t).firstOrNull;
  }
  return b;
}

VideoInfo? _moov(ByteData d, int bytes) {
  final whole = (type: 'moov', from: 0, to: d.lengthInBytes);
  VideoInfo? seen;
  var sound = false;
  for (final t in _boxes(d, 0, d.lengthInBytes)) {
    if (t.type != 'trak') continue;
    final kind = _find(d, t, ['mdia', 'hdlr']);
    if (kind == null) continue;
    final what = _name(d, kind.from + 8);
    if (what == 'soun') sound = true;
    if (what != 'vide' || seen != null) continue;
    final head = _find(d, t, ['tkhd']);
    final time = _find(d, t, ['mdia', 'mdhd']);
    if (head == null || time == null) continue;
    // Width and height close the box; the turning stands before them.
    var w = d.getUint32(head.to - 8) >> 16, h = d.getUint32(head.to - 4) >> 16;
    final straight = d.getInt32(head.to - 44);
    if (straight == 0) (w, h) = (h, w);
    final long = d.getUint8(time.from) == 1;
    final unit = d.getUint32(time.from + (long ? 20 : 12));
    final len = long
        ? d.getUint64(time.from + 24)
        : d.getUint32(time.from + 16);
    if (w == 0 || h == 0 || unit == 0 || len == 0) return null;
    final us = len * 1000000 ~/ unit;
    var frames = 0;
    final steps = _find(d, t, ['mdia', 'minf', 'stbl', 'stts']);
    if (steps != null) {
      final n = d.getUint32(steps.from + 4);
      for (var i = 0; i < n && steps.from + 16 + i * 8 <= steps.to; i++) {
        frames += d.getUint32(steps.from + 8 + i * 8);
      }
    }
    // Cut into pieces (a stream saved as it came): the table is empty.
    if (us == 0 || frames == 0) return null;
    seen = VideoInfo(
      width: w,
      height: h,
      us: us,
      fps: frames * 1e6 / us,
      bits: bytes * 8 * 1000000 ~/ us,
    );
  }
  if (seen == null || _find(d, whole, ['mvhd']) == null) return null;
  return VideoInfo(
    width: seen.width,
    height: seen.height,
    us: seen.us,
    fps: seen.fps,
    bits: seen.bits,
    sound: sound,
  );
}
