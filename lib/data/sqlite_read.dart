import 'dart:convert';
import 'dart:typed_data';

/// Rows of a table of an SQLite file, read and never written: an Anki deck
/// is such a file in a zip. Numbers come as int or double, texts as String.
class SqliteRead {
  final Uint8List _b;
  late final ByteData _d = ByteData.sublistView(_b);
  late final int _page = switch (_d.getUint16(16)) {
    1 => 65536,
    final n => n,
  };
  late final int _use = _page - _b[20];

  SqliteRead(this._b) {
    if (_b.length < 100 ||
        ascii.decode(_b.sublist(0, 15), allowInvalid: true) !=
            'SQLite format 3') {
      throw const FormatException('not an SQLite file');
    }
  }

  (int, int) _var(int at) {
    var v = 0;
    for (var i = 0; i < 8; i++) {
      final x = _b[at + i];
      v = v << 7 | x & 0x7f;
      if (x < 0x80) return (v, at + i + 1);
    }
    return (v << 8 | _b[at + 8], at + 9);
  }

  /// Where the table [name] begins; null: there is none.
  int? _root(String name) {
    for (final r in _rows(1, {})) {
      if (r case ['table', final String n, _, final int page, ...]
          when n.toLowerCase() == name) {
        return page;
      }
    }
    return null;
  }

  Iterable<List<Object?>> table(String name) sync* {
    final p = _root(name);
    if (p != null) yield* _rows(p, {});
  }

  Iterable<List<Object?>> _rows(int page, Set<int> seen) sync* {
    final start = (page - 1) * _page;
    // A torn file may point anywhere.
    if (page < 1 || start + _page > _b.length || !seen.add(page)) return;
    final h = start + (page == 1 ? 100 : 0);
    final kind = _b[h], n = _d.getUint16(h + 3);
    if (kind == 5) {
      for (var i = 0; i < n; i++) {
        final c = start + _d.getUint16(h + 12 + i * 2);
        yield* _rows(_d.getUint32(c), seen);
      }
      yield* _rows(_d.getUint32(h + 8), seen);
    } else if (kind == 13) {
      for (var i = 0; i < n; i++) {
        var (size, at) = _var(start + _d.getUint16(h + 8 + i * 2));
        (_, at) = _var(at);
        yield _record(_payload(at, size));
      }
    }
  }

  /// A long row goes on over pages of its own.
  Uint8List _payload(int at, int size) {
    final most = _use - 35;
    if (size <= most) return Uint8List.sublistView(_b, at, at + size);
    final least = (_use - 12) * 32 ~/ 255 - 23;
    final k = least + (size - least) % (_use - 4);
    final here = k <= most ? k : least;
    final out = BytesBuilder()..add(Uint8List.sublistView(_b, at, at + here));
    var next = _d.getUint32(at + here);
    while (next != 0 && out.length < size) {
      final s = (next - 1) * _page;
      final n = (size - out.length).clamp(0, _use - 4);
      out.add(Uint8List.sublistView(_b, s + 4, s + 4 + n));
      next = _d.getUint32(s);
    }
    return out.takeBytes();
  }

  static List<Object?> _record(Uint8List p) {
    final r = SqliteRead._of(p);
    final (head, first) = r._var(0);
    final kinds = <int>[];
    for (var at = first; at < head;) {
      final (k, next) = r._var(at);
      kinds.add(k);
      at = next;
    }
    var at = head;
    int whole(int n) {
      var v = p[at] >= 0x80 ? -1 : 0;
      for (var i = 0; i < n; i++) {
        v = v << 8 | p[at + i];
      }
      at += n;
      return v;
    }

    return [
      for (final k in kinds)
        switch (k) {
          0 => null,
          >= 1 && <= 4 => whole(k),
          5 => whole(6),
          6 => whole(8),
          7 => () {
            at += 8;
            return r._d.getFloat64(at - 8);
          }(),
          8 => 0,
          9 => 1,
          _ when k.isOdd => () {
            final n = (k - 13) ~/ 2;
            at += n;
            return utf8.decode(p.sublist(at - n, at), allowMalformed: true);
          }(),
          _ => () {
            final n = (k - 12) ~/ 2;
            at += n;
            return Uint8List.sublistView(p, at - n, at);
          }(),
        },
    ];
  }

  SqliteRead._of(this._b);
}
