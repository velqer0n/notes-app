part of 'book_reader.dart';

/// Papers of LibreOffice (.odt, .odp) and slides (.pptx, .ppt). A slide is a
/// chapter: its words and its pictures in their order, not its look.

/// A drawing the phone cannot show is said, not dropped in silence.
const _unseen = '[рисунок такого вида здесь не показать]';

String _picture(_Pics pics, String key, Uint8List? b) {
  if (b == null) return '';
  // Tiny ones are bullets and lines.
  if (!_isPicture(b)) return b.length < 2500 ? '' : _unseen;
  return pics.letter(key, () => b);
}

/// Chapters «Слайд 1. Название».
class _Slides {
  final out = _Text();
  final pics = _Pics();
  int no = 0;

  void add(String title, List<String> lines) {
    no++;
    final t = _line(title.replaceAll('*', ''));
    final long = t.length > 70;
    out.heading(t.isEmpty || long ? 'Слайд $no' : 'Слайд $no. $t');
    final said = [
      if (long) '**$t**',
      for (final l in lines)
        if (l.trim().isNotEmpty) l,
    ];
    // Two headings in a row would become one.
    if (said.isEmpty) said.add(t.isEmpty ? '(пустой слайд)' : '—');
    said.forEach(out.line);
  }

  Book book({String title = '', String author = ''}) {
    if (no == 0) throw const BookError('В презентации нет слайдов');
    return Book(title: title, author: author, text: '$out', pics: pics.map);
  }
}

// ---- LibreOffice

Book _odf(Map<String, ArchiveFile> files) {
  if ((_xmlIn(files, 'META-INF/manifest.xml')?.deep('encryption-data') ??
          const [])
      .isNotEmpty) {
    throw const BookError('Файл под паролем — здесь не откроется');
  }
  final root = _xmlIn(files, 'content.xml');
  final body = root?.kid('body');
  if (body == null) throw _spoiled;
  final bold = <String>{}, slant = <String>{}, names = <String, String>{};
  for (final from in [_xmlIn(files, 'styles.xml'), root]) {
    for (final s in from?.deep('style') ?? const <XmlElement>[]) {
      final name = s.attr('name') ?? '';
      names[name] = s.attr('parent-style-name') ?? '';
      final p = s.kid('text-properties');
      if (p?.attr('font-weight') == 'bold') bold.add(name);
      if (p?.attr('font-style') == 'italic') slant.add(name);
    }
  }
  bool isTitle(XmlElement p) {
    final s = p.attr('style-name') ?? '';
    return s == 'Title' || names[s] == 'Title';
  }

  final slides = _Slides();
  final pics = slides.pics;
  String image(XmlElement frame) {
    // One drawing may be kept in several ways: the first that can be shown.
    var got = '';
    for (final i in frame.kids('image')) {
      final href = i.attr('href') ?? '';
      final f = files[_at('content.xml', href)];
      final s = _picture(pics, href, f == null ? null : _bytes(f));
      if (s.isNotEmpty) got = s;
      if (s.isNotEmpty && s != _unseen) break;
    }
    return got;
  }

  String inline(XmlNode n) {
    if (n is XmlText || n is XmlCDATA) {
      return (n.value ?? '').replaceAll(RegExp(r'\s+'), ' ');
    }
    if (n is! XmlElement) return '';
    switch (n.name.local) {
      case 's':
        return ' ';
      case 'tab':
        return ' ';
      case 'line-break':
        return '\n';
      case 'note' || 'annotation' || 'annotation-end' || 'tracked-changes':
        return '';
      case 'frame':
        final s = image(n);
        if (s.isNotEmpty) return '\n$s\n';
        return n.kids('text-box').expand((b) => b.children).map((c) {
          return '\n${inline(c)}\n';
        }).join();
    }
    final s = n.children.map(inline).join();
    if (n.name.local != 'span') return s;
    final st = n.attr('style-name') ?? '';
    final mark =
        '${bold.contains(st) ? '**' : ''}${slant.contains(st) ? '*' : ''}';
    return mark.isEmpty ? s : _wrap(s, mark);
  }

  String row(XmlElement r) => [
    for (final c in r.childElements)
      if (c.name.local == 'table-cell')
        _line(c.childElements.map(inline).join(' ')),
  ].join(' · ');

  if (body.kid('presentation') case final show?) {
    for (final page in show.kids('page')) {
      var title = '';
      final lines = <String>[];
      void walk(XmlElement e, {bool first = false}) {
        for (final c in e.childElements) {
          switch (c.name.local) {
            case 'notes':
              break;
            case 'p' || 'h':
              final s = inline(c);
              first
                  ? title = '$title ${_line(s)}'.trim()
                  : lines.addAll(s.split('\n'));
            case 'table-row':
              lines.add(row(c));
            case 'object':
              lines.add('[диаграмма здесь не показывается]');
            case 'frame':
              // A drawing of the table or the diagram stands beside it.
              final live = c.kid('table') != null || c.kid('object') != null;
              final s = live ? '' : image(c);
              if (s.isNotEmpty) lines.add(s);
              walk(c, first: c.attr('class') == 'title' && title.isEmpty);
            default:
              walk(c, first: first);
          }
        }
      }

      walk(page);
      slides.add(title, lines);
    }
    return slides.book(title: _odfSaid(files, 'title'));
  }

  final text = body.kid('text');
  if (text == null) throw const BookError('Внутри не текст и не презентация');
  final out = _Text();
  var title = '';
  void walk(XmlElement e) {
    for (final c in e.childElements) {
      switch (c.name.local) {
        case 'h':
          out.heading(inline(c));
        case 'p' when isTitle(c) && title.isEmpty:
          title = _line(inline(c));
        case 'p':
          final s = inline(c);
          s.trim().isEmpty ? out.blank() : s.split('\n').forEach(out.line);
        case 'table-row':
          out.line(row(c));
        case 'frame':
          inline(c).split('\n').forEach(out.line);
        case 'tracked-changes' ||
            'table-of-content' ||
            'forms' ||
            'sequence-decls':
          break;
        default:
          walk(c);
      }
    }
  }

  walk(text);
  return Book(
    title: title.isNotEmpty ? title : _odfSaid(files, 'title'),
    text: '$out',
    pics: pics.map,
  );
}

String _odfSaid(Map<String, ArchiveFile> files, String what) =>
    _line(_xmlIn(files, 'meta.xml')?.kid('meta')?.kid(what)?.innerText ?? '');

// ---- .pptx

Book _pptx(Map<String, ArchiveFile> files) {
  Map<String, String> links(String of) {
    final cut = of.lastIndexOf('/') + 1;
    final rels = '${of.substring(0, cut)}_rels/${of.substring(cut)}.rels';
    return {
      for (final r
          in _xmlIn(files, rels)?.childElements ?? const <XmlElement>[])
        if (r.attr('TargetMode') != 'External')
          r.attr('Id') ?? '': _at(of, r.attr('Target') ?? ''),
    };
  }

  const at = 'ppt/presentation.xml';
  final all = links(at);
  final slides = _Slides();
  for (final s
      in _xmlIn(files, at)?.kid('sldIdLst')?.kids('sldId') ??
          const <XmlElement>[]) {
    // `id` is there twice: its number and its link.
    final path =
        all[s.attributes
            .where((a) => a.name.local == 'id' && a.name.prefix != null)
            .firstOrNull
            ?.value];
    final root = path == null ? null : _xmlIn(files, path);
    if (root == null) {
      slides.add('', const ['[слайд не прочитался]']);
      continue;
    }
    final rel = links(path!);
    var title = '';
    final lines = <String>[];
    String para(XmlElement p) => p.childElements.map((r) {
      if (r.name.local == 'br') return '\n';
      if (r.name.local != 'r' && r.name.local != 'fld') return '';
      final t = r.kid('t')?.innerText ?? '';
      final pr = r.kid('rPr');
      final mark =
          '${pr?.attr('b') == '1' ? '**' : ''}${pr?.attr('i') == '1' ? '*' : ''}';
      return mark.isEmpty ? t : _wrap(t, mark);
    }).join();
    void walk(XmlElement e) {
      for (final c in e.childElements) {
        switch (c.name.local) {
          case 'Fallback':
            break;
          case 'sp':
            final kind = c.deep('ph').firstOrNull?.attr('type');
            if (const {'sldNum', 'dt', 'ftr'}.contains(kind)) break;
            final said = [
              for (final p in c.kid('txBody')?.kids('p') ?? <XmlElement>[])
                para(p),
            ];
            if ((kind == 'title' || kind == 'ctrTitle') && title.isEmpty) {
              title = _line(said.join(' '));
            } else {
              for (final l in said) {
                lines.addAll(l.split('\n'));
              }
            }
          case 'pic':
            final to = rel[c.deep('blip').firstOrNull?.attr('embed')];
            final f = files[to];
            lines.add(
              _picture(slides.pics, to ?? '', f == null ? null : _bytes(f)),
            );
          case 'graphicFrame':
            final rows = c.deep('tr').toList();
            for (final r in rows) {
              lines.add(
                r
                    .kids('tc')
                    .map((x) => _line(x.deep('p').map(para).join(' ')))
                    .join(' · '),
              );
            }
            if (rows.isEmpty) lines.add('[диаграмма здесь не показывается]');
          default:
            walk(c);
        }
      }
    }

    walk(root);
    slides.add(title, lines);
  }
  final core = _xmlIn(files, 'docProps/core.xml');
  final said = _line(core?.kid('title')?.innerText ?? '');
  // What PowerPoint calls everything by itself.
  return slides.book(
    title: said == 'PowerPoint Presentation' || said == 'Презентация PowerPoint'
        ? ''
        : said,
  );
}

// ---- .ppt

Book _ppt(Map<String, Uint8List> files) {
  try {
    return _Ppt(files).read();
  } on BookError {
    rethrow;
  } catch (_) {
    throw _spoiled;
  }
}

/// A record of the file: what it is and where its insides lie.
typedef _Rec = ({int kind, int inst, bool box, int from, int to});

class _Ppt {
  final Uint8List b;
  final Uint8List user, drawn;
  late final ByteData d = ByteData.sublistView(b);
  _Ppt(Map<String, Uint8List> files)
    : b = files['PowerPoint Document'] ?? Uint8List(0),
      user = files['Current User'] ?? Uint8List(0),
      drawn = files['Pictures'] ?? Uint8List(0);

  int u32(int at) => d.getUint32(at, Endian.little);

  _Rec rec(int at) {
    final v = d.getUint16(at, Endian.little);
    final to = at + 8 + u32(at + 4);
    return (
      kind: d.getUint16(at + 2, Endian.little),
      inst: v >> 4,
      box: v & 15 == 15,
      from: at + 8,
      to: to > b.length ? b.length : to,
    );
  }

  Iterable<_Rec> kids(_Rec r) sync* {
    for (var at = r.from; at + 8 <= r.to;) {
      var x = rec(at);
      // A spoiled one must not reach out of its box.
      if (x.to > r.to) {
        x = (kind: x.kind, inst: x.inst, box: x.box, from: x.from, to: r.to);
      }
      yield x;
      at = x.to;
    }
  }

  Iterable<_Rec> deep(_Rec r) sync* {
    for (final x in kids(r)) {
      yield x;
      if (x.box) yield* deep(x);
    }
  }

  /// Words of a text record, null for other ones.
  String? words(_Rec r) => switch (r.kind) {
    4000 => String.fromCharCodes([
      for (var i = r.from; i + 2 <= r.to; i += 2) d.getUint16(i, Endian.little),
    ]),
    4008 => latin1.decode(b.sublist(r.from, r.to)),
    _ => null,
  };

  static List<String> lines(String s) =>
      s.replaceAll('\v', '\n').split(RegExp(r'[\r\n]'));

  Book read() {
    if (user.length < 20) throw _spoiled;
    final u = ByteData.sublistView(user);
    const secret = BookError('Файл под паролем — здесь не откроется');
    if (u.getUint32(12, Endian.little) == 0xF3D1C4DF) throw secret;
    // Every saving adds to the end; the newest place of a thing counts.
    final places = <int, int>{};
    int? doc;
    var edit = u.getUint32(16, Endian.little);
    for (var n = 0; n < 1000; n++) {
      final e = rec(edit);
      if (e.kind != 4085) throw _spoiled;
      if (e.to - e.from >= 32) throw secret;
      doc ??= u32(e.from + 16);
      final list = rec(u32(e.from + 12));
      for (var at = list.from; at + 4 <= list.to;) {
        final v = u32(at), first = v & 0xFFFFF;
        at += 4;
        for (var i = 0; i < v >> 20; i++, at += 4) {
          places.putIfAbsent(first + i, () => u32(at));
        }
      }
      edit = u32(e.from + 8);
      if (edit == 0) break;
    }
    final root = rec(places[doc] ?? b.length);
    final blips = <int>[
      for (final r in deep(root))
        if (r.kind == 0xF007) r.to - r.from >= 36 ? u32(r.from + 28) : -1,
    ];
    // The slides in their order, each with the words of its outline.
    final slides = <(int, List<(int, String)>)>[];
    for (final l in kids(root)) {
      if (l.kind != 4080 || l.inst != 0) continue;
      var kind = 4;
      for (final r in kids(l)) {
        if (r.kind == 1011) slides.add((u32(r.from), []));
        if (r.kind == 3999) kind = u32(r.from);
        // A place of words may be empty: its number is kept all the same.
        if (r.kind == 3999 && slides.isNotEmpty) slides.last.$2.add((kind, ''));
        final s = words(r);
        if (s == null || slides.isEmpty || slides.last.$2.isEmpty) continue;
        slides.last.$2.last = (kind, s);
      }
    }
    final out = _Slides();
    for (final (id, outline) in slides) {
      final at = places[id];
      final used = <int>{};
      var title = '';
      final said = <String>[];
      void put(int kind, String s) {
        if ((kind == 0 || kind == 6) && title.isEmpty) {
          title = _line(lines(s).join(' '));
        } else {
          said.addAll(lines(s));
        }
      }

      void shape(_Rec r) {
        for (final x in kids(r)) {
          if (x.kind == 0xF00B) {
            for (var i = 0; i < x.inst && x.from + i * 6 + 6 <= x.to; i++) {
              final p = x.from + i * 6;
              if (d.getUint16(p, Endian.little) & 0x3FFF != 260) continue;
              final n = u32(p + 2);
              if (n < 1 || n > blips.length) continue;
              said.add(_picture(out.pics, '$n', _blip(blips[n - 1])));
            }
          } else if (x.kind == 0xF011) {
            if (kids(x).any((t) => t.kind == 3009)) {
              said.add('[диаграмма здесь не показывается]');
            }
          } else if (x.kind == 0xF00D) {
            var kind = 4;
            for (final t in kids(x)) {
              if (t.kind == 3999) kind = u32(t.from);
              if (t.kind == 3998) {
                final n = u32(t.from);
                if (n < outline.length && used.add(n)) {
                  put(outline[n].$1, outline[n].$2);
                }
              }
              // A lone star is the number of the slide or its date.
              if (words(t) case final s? when s.trim() != '*') put(kind, s);
            }
          } else if (x.box) {
            shape(x);
          }
        }
      }

      if (at != null) {
        for (final x in kids(rec(at))) {
          if (x.kind == 1036) shape(x);
        }
      }
      for (final (i, (kind, s)) in outline.indexed) {
        if (!used.contains(i)) put(kind, s);
      }
      out.add(title, said);
    }
    return out.book();
  }

  Uint8List? _blip(int at) {
    if (at < 0 || at + 8 > drawn.length) return null;
    final x = ByteData.sublistView(drawn);
    final end = at + 8 + x.getUint32(at + 4, Endian.little);
    final all = drawn.sublist(at + 8, end > drawn.length ? drawn.length : end);
    // One or two marks of 16 bytes and one byte stand before it.
    for (final skip in const [17, 33]) {
      if (all.length > skip && _isPicture(all.sublist(skip))) {
        return all.sublist(skip);
      }
    }
    return all;
  }
}
