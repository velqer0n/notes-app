part of 'book_reader.dart';

/// Books of Kindle: .mobi (its pages lie in one text) and .azw3 (KF8: the
/// pages are cut into bones and pieces, put together by two lists).

int _u16(Uint8List b, int at) => at + 2 > b.length ? 0 : b[at] << 8 | b[at + 1];
int _u32(Uint8List b, int at) =>
    at + 4 > b.length ? 0 : _u16(b, at) << 16 | _u16(b, at + 2);

bool _looksMobi(Uint8List b) {
  if (b.length < 86) return false;
  final t = latin1.decode(b.sublist(60, 68));
  return t == 'BOOKMOBI' || t == 'TEXtREAd';
}

const _spoiled = BookError('Файл повреждён — не читается');

Book _mobi(Uint8List b) {
  try {
    return _Mobi(b).read();
  } on BookError {
    rethrow;
  } catch (_) {
    throw _spoiled;
  }
}

/// One entry of an index: its name and its numbers by their tags.
typedef _Entry = ({String name, Map<int, List<int>> tags});

class _Mobi {
  final Uint8List b;
  late final int count = _u16(b, 76);
  _Mobi(this.b);

  Uint8List rec(int i) {
    if (i < 0 || i >= count) return Uint8List(0);
    final from = _u32(b, 78 + i * 8);
    final to = i + 1 < count ? _u32(b, 86 + i * 8) : b.length;
    return from >= to || to > b.length ? Uint8List(0) : b.sublist(from, to);
  }

  late final Uint8List head = rec(0);

  /// A number of the header, null when it is not there.
  int? field(int at) {
    final long = _u32(head, 20) + 16;
    if (at + 4 > long) return null;
    final v = _u32(head, at);
    return v == 0xFFFFFFFF ? null : v;
  }

  late final bool wide = _u32(head, 28) == 65001;
  String words(Uint8List x) =>
      wide ? utf8.decode(x, allowMalformed: true) : _decode1252(x);

  Book read() {
    if (_u16(head, 12) != 0) {
      throw const BookError(
        'Книга защищена от копирования: читается только в Kindle',
      );
    }
    final modern =
        head.length > 20 && latin1.decode(head.sublist(16, 20)) == 'MOBI';
    final raw = _text(modern);
    if (!modern) {
      // The oldest ones are plain words.
      final s = decodeTextFile(raw);
      if (!s.toLowerCase().contains('<html')) {
        return Book(text: s.replaceAll(_private, ''))..plain = true;
      }
      return readPage(s);
    }
    final about = _about();
    String said(int k) => _line(about[k]?.map(words).join(', ') ?? '');
    final nameAt = _u32(head, 84), nameLong = _u32(head, 88);
    final title = said(503).isNotEmpty
        ? said(503)
        : nameLong > 0 && nameAt + nameLong <= head.length
        ? _line(words(head.sublist(nameAt, nameAt + nameLong)))
        : '';
    final images = field(108);
    Uint8List? image(int n) {
      if (images == null || n < 0) return null;
      final x = rec(images + n);
      return _isPicture(x) ? x : null;
    }

    final pages = _u32(head, 36) == 8
        ? _bones(raw)
        : [_named(raw, 0, _chapters())];
    final pics = _Pics();
    final out = _Text(book: title);
    for (final page in pages) {
      final s = words(page).replaceAllMapped(
        RegExp(r'''\srecindex\s*=\s*["']?0*(\d+)["']?''', caseSensitive: false),
        (m) => ' src="rec:${m[1]}"',
      );
      final body = html.parse(_opened(s)).body;
      if (body == null || pages.length > 1 && _onlyLinks(body)) continue;
      _html(
        body,
        out,
        headings: true,
        image: (src) {
          final n = src.startsWith('rec:')
              ? int.tryParse(src.substring(4))
              : int.tryParse(
                  RegExp(r'kindle:embed:(\w+)').firstMatch(src)?[1] ?? '',
                  radix: 32,
                );
          return n == null ? '' : pics.letter('$n', () => image(n - 1));
        },
      );
    }
    final cover = about[201]?.firstOrNull;
    return Book(
      title: title,
      author: said(100),
      about: html.parse(said(103)).body?.text ?? '',
      text: '$out',
      cover: cover == null || cover.length < 4 ? null : image(_u32(cover, 0)),
      pics: pics.map,
    );
  }

  /// What is said of the book, by number.
  Map<int, List<Uint8List>> _about() {
    final out = <int, List<Uint8List>>{};
    var at = 16 + _u32(head, 20);
    if (at + 12 > head.length ||
        latin1.decode(head.sublist(at, at + 4)) != 'EXTH') {
      return out;
    }
    final n = _u32(head, at + 8);
    at += 12;
    for (var i = 0; i < n && at + 8 <= head.length; i++) {
      final long = _u32(head, at + 4);
      if (long < 8 || at + long > head.length) break;
      (out[_u32(head, at)] ??= []).add(head.sublist(at + 8, at + long));
      at += long;
    }
    return out;
  }

  // ---- the text

  Uint8List _text(bool modern) {
    final how = _u16(head, 0);
    final Uint8List Function(Uint8List) open;
    switch (how) {
      case 1:
        open = (x) => x;
      case 2:
        open = _lz;
      case 17480:
        final from = field(112), n = field(116);
        if (from == null || n == null) throw _spoiled;
        open = _Huff([for (var i = 0; i < n; i++) rec(from + i)]).open;
      default:
        throw const BookError('Такая книга Kindle здесь не читается');
    }
    final flags = modern && _u32(head, 20) >= 0xE4 ? _u16(head, 242) : 0;
    final out = BytesBuilder(copy: false);
    final n = _u16(head, 8);
    for (var i = 1; i <= n; i++) {
      out.add(open(_trim(rec(i), flags)));
      if (out.length > 200 << 20) throw const BookError('Файл слишком большой');
    }
    return out.takeBytes();
  }

  /// Other things stand after the words of a record.
  static Uint8List _trim(Uint8List r, int flags) {
    var end = r.length;
    for (var f = flags >> 1; f > 0; f >>= 1) {
      if (f & 1 == 0) continue;
      var n = 0;
      for (var i = end < 4 ? 0 : end - 4; i < end; i++) {
        if (r[i] & 0x80 != 0) n = 0;
        n = n << 7 | r[i] & 0x7F;
      }
      end = n > end ? 0 : end - n;
    }
    if (flags & 1 != 0 && end > 0) end -= (r[end - 1] & 3) + 1;
    return r.sublist(0, end < 0 ? 0 : end);
  }

  static Uint8List _lz(Uint8List r) {
    final out = <int>[];
    for (var i = 0; i < r.length;) {
      final c = r[i++];
      if (c >= 1 && c <= 8) {
        for (var k = 0; k < c && i < r.length; k++) {
          out.add(r[i++]);
        }
      } else if (c < 0x80) {
        out.add(c);
      } else if (c >= 0xC0) {
        out
          ..add(0x20)
          ..add(c ^ 0x80);
      } else {
        if (i >= r.length) break;
        final v = c << 8 | r[i++];
        final back = v >> 3 & 0x7FF, n = (v & 7) + 3;
        if (back == 0 || back > out.length) throw _spoiled;
        for (var k = 0; k < n; k++) {
          out.add(out[out.length - back]);
        }
      }
    }
    return Uint8List.fromList(out);
  }

  // ---- the lists

  /// The entries of the index at [at], and its names by their places.
  (List<_Entry>, String Function(int)) _index(int at) {
    final h = rec(at);
    if (h.length < 60 || latin1.decode(h.sublist(0, 4)) != 'INDX') {
      return (const [], (_) => '');
    }
    final records = _u32(h, 24);
    final tagx = _u32(h, 4);
    final control = _u32(h, tagx + 8);
    final table = [
      for (var i = tagx + 12; i + 4 <= tagx + _u32(h, tagx + 4); i += 4)
        h.sublist(i, i + 4),
    ];
    final out = <_Entry>[];
    for (var r = 1; r <= records; r++) {
      final d = rec(at + r);
      if (d.length < 28) continue;
      final list = _u32(d, 20), n = _u32(d, 24);
      for (var i = 0; i < n; i++) {
        final from = _u16(d, list + 4 + i * 2);
        final to = i + 1 < n ? _u16(d, list + 6 + i * 2) : list;
        final long = d[from];
        out.add((
          name: latin1.decode(d.sublist(from + 1, from + 1 + long)),
          tags: _tags(d, from + 1 + long, to, control, table),
        ));
      }
    }
    String nameAt(int off) {
      final d = rec(at + records + 1 + (off >> 16));
      final from = off & 0xFFFF;
      if (from >= d.length) return '';
      final (n, used) = _number(d, from);
      final end = from + used + n;
      return end > d.length ? '' : _line(words(d.sublist(from + used, end)));
    }

    return (out, nameAt);
  }

  static (int, int) _number(Uint8List d, int at) {
    var v = 0, i = at;
    while (i < d.length && i < at + 5) {
      final c = d[i++];
      v = v << 7 | c & 0x7F;
      if (c & 0x80 != 0) break;
    }
    return (v, i - at);
  }

  static Map<int, List<int>> _tags(
    Uint8List d,
    int at,
    int end,
    int control,
    List<Uint8List> table,
  ) {
    var c = 0, i = at + control;
    final want = <(int, int?, int?, int)>[];
    for (final t in table) {
      final [tag, per, mask, last] = t;
      if (last == 1) {
        c++;
        continue;
      }
      var v = d[at + c] & mask;
      if (v == 0) continue;
      final bits = mask.toRadixString(2).replaceAll('0', '').length;
      if (v == mask && bits > 1) {
        final (n, used) = _number(d, i);
        i += used;
        want.add((tag, null, n, per));
      } else {
        for (var m = mask; m & 1 == 0; m >>= 1) {
          v >>= 1;
        }
        want.add((tag, v, null, per));
      }
    }
    final out = <int, List<int>>{};
    for (final (tag, times, bytes, per) in want) {
      final l = out[tag] = [];
      final stop = bytes == null ? end : i + bytes;
      for (var k = 0; i < stop && (times == null || k < times * per); k++) {
        final (n, used) = _number(d, i);
        i += used;
        l.add(n);
      }
    }
    return out;
  }

  /// Where the chapters begin, by the book's own contents.
  List<(int, String)> _chapters([int Function(int piece, int off)? place]) {
    final at = field(244);
    if (at == null) return const [];
    try {
      final (l, nameAt) = _index(at);
      final out = <(int, String)>[];
      for (final e in l) {
        final at = e.tags[6] ?? const [];
        final pos = place == null
            ? e.tags[1]?.firstOrNull
            : at.length < 2
            ? null
            : place(at[0], at[1]);
        final name = e.tags[3]?.firstOrNull;
        if (pos != null && name != null) out.add((pos, nameAt(name)));
      }
      return out;
    } on RangeError {
      return const [];
    }
  }

  static final _anyHead = RegExp(r'<h[1-3][\s>]', caseSensitive: false);

  /// Books that only list their chapters get their names into the text.
  /// [from] = where [page] begins in the whole.
  Uint8List _named(
    Uint8List page,
    int from,
    List<(int, String)> chapters, {
    bool? marked,
  }) {
    if (marked ?? _anyHead.hasMatch(latin1.decode(page))) return page;
    final here = [
      for (final c in chapters)
        if (c.$1 >= from && c.$1 < from + page.length && c.$2.isNotEmpty) c,
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    if (here.isEmpty) return page;
    final out = BytesBuilder(copy: false);
    var done = 0;
    for (final (pos, name) in here) {
      var at = pos - from;
      // Never inside a tag.
      final open = page.lastIndexOf(0x3C, at),
          shut = page.lastIndexOf(0x3E, at);
      if (at > 0 && page[at] != 0x3C && open > shut) at = open;
      if (at < done) continue;
      out
        ..add(page.sublist(done, at))
        ..add(
          wide
              ? utf8.encode('<h2>${_safe(name)}</h2>')
              : latin1.encode(
                  '<h2>${_safe(name).replaceAllMapped(RegExp(r'[^\x00-\x7F]'), (m) => '&#${m[0]!.codeUnitAt(0)};')}</h2>',
                ),
        );
      done = at;
    }
    out.add(page.sublist(done));
    return out.takeBytes();
  }

  static String _safe(String s) =>
      s.replaceAll('&', '&amp;').replaceAll('<', '&lt;');

  /// The pages of an .azw3.
  List<Uint8List> _bones(Uint8List raw) {
    var all = raw;
    if (field(192) case final at?) {
      final d = rec(at);
      // The words come first, styles and drawings after them.
      if (d.length >= 20 && latin1.decode(d.sublist(0, 4)) == 'FDST') {
        final from = _u32(d, 12), to = _u32(d, 16);
        if (from < to && to <= raw.length) all = raw.sublist(from, to);
      }
    }
    final bones = field(252), bits = field(248);
    if (bones == null || bits == null) return [all];
    final (skel, _) = _index(bones);
    final (frag, _) = _index(bits);
    if (skel.isEmpty) return [all];
    final starts = <int>[];
    final pages = <Uint8List>[];
    var next = 0;
    for (final s in skel) {
      final [from, long, ...] = s.tags[6]!;
      var base = from + long;
      var page = all.sublist(from, base);
      for (var i = 0; i < (s.tags[1]?.firstOrNull ?? 0); i++) {
        if (next >= frag.length) throw _spoiled;
        final f = frag[next++];
        final n = f.tags[6]![1], at = int.parse(f.name) - from;
        page =
            (BytesBuilder(copy: false)
                  ..add(page.sublist(0, at))
                  ..add(all.sublist(base, base + n))
                  ..add(page.sublist(at)))
                .takeBytes();
        base += n;
      }
      starts.add(from);
      pages.add(page);
    }
    final chapters = _chapters(
      (piece, off) =>
          piece < frag.length ? int.parse(frag[piece].name) + off : -1,
    );
    final marked = pages.any(
      (p) =>
          _anyHead.hasMatch(latin1.decode(p)) &&
          !_onlyLinks(html.parse(_opened(words(p))).body!),
    );
    return [
      for (final (i, p) in pages.indexed)
        _named(p, starts[i], chapters, marked: marked),
    ];
  }
}

/// The tighter packing: codes of different length stand for whole phrases,
/// which may be packed themselves.
class _Huff {
  final _quick = <(int, bool, int)>[];
  final _least = List.filled(33, 0), _most = List.filled(33, 0);
  final _said = <Uint8List>[];
  final _ready = <bool>[];

  _Huff(List<Uint8List> l) {
    if (l.isEmpty || l[0].length < 24 || l[0][0] != 0x48) throw _spoiled;
    final h = l[0];
    final a = _u32(h, 8), b = _u32(h, 12);
    for (var i = 0; i < 256; i++) {
      final v = _u32(h, a + i * 4), n = v & 0x1F;
      if (n == 0) throw _spoiled;
      _quick.add((n, v & 0x80 != 0, (((v >> 8) + 1) << (32 - n)) - 1));
    }
    for (var n = 1; n <= 32; n++) {
      _least[n] = _u32(h, b + (n - 1) * 8) << (32 - n);
      _most[n] = ((_u32(h, b + (n - 1) * 8 + 4) + 1) << (32 - n)) - 1;
    }
    for (final c in l.skip(1)) {
      final all = _u32(c, 8), bits = _u32(c, 12);
      final left = all - _said.length, room = 1 << bits;
      for (var i = 0; i < (left < room ? left : room); i++) {
        final at = 16 + _u16(c, 16 + i * 2), n = _u16(c, at);
        _said.add(c.sublist(at + 2, at + 2 + (n & 0x7FFF)));
        _ready.add(n & 0x8000 != 0);
      }
    }
  }

  Uint8List open(Uint8List data, [int deep = 0]) {
    if (deep > 32) throw _spoiled;
    final out = BytesBuilder(copy: false);
    var bit = 0;
    final end = data.length * 8;
    int byte(int i) => i < data.length ? data[i] : 0;
    while (bit < end) {
      final at = bit >> 3, off = bit & 7;
      final five =
          byte(at) << 32 |
          byte(at + 1) << 24 |
          byte(at + 2) << 16 |
          byte(at + 3) << 8 |
          byte(at + 4);
      final code = five >> (8 - off) & 0xFFFFFFFF;
      var (n, whole, most) = _quick[code >> 24];
      if (!whole) {
        while (n < 32 && code < _least[n]) {
          n++;
        }
        most = _most[n];
      }
      bit += n;
      if (bit > end) break;
      final i = (most - code) >> (32 - n);
      if (i < 0 || i >= _said.length) throw _spoiled;
      if (!_ready[i]) {
        _ready[i] = true;
        _said[i] = open(_said[i], deep + 1);
      }
      out.add(_said[i]);
    }
    return out.takeBytes();
  }
}

/// Old books are in the letters of Windows: Western ones by their word, but
/// Russian ones say the same and are not.
String _decode1252(Uint8List b) => decodeTextFile(b);

bool _isPicture(Uint8List b) =>
    b.length > 12 &&
    (b[0] == 0xFF && b[1] == 0xD8 ||
        b[0] == 0x89 && b[1] == 0x50 ||
        b[0] == 0x47 && b[1] == 0x49 && b[2] == 0x46 ||
        b[0] == 0x42 && b[1] == 0x4D ||
        b[0] == 0x52 && b[1] == 0x49 && b[8] == 0x57 && b[9] == 0x45);
