/// Stories out of what people keep them in: .txt, .fb2, .epub, .docx, .odt,
/// Kindle books, slides, a saved or fetched web page. Everything becomes one text with `# Название`
/// lines for its chapters ([findParts] cuts it) and single letters for its
/// pictures ([PartText]).
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;
import 'package:xml/xml.dart';

import 'models.dart';
import 'ole.dart';
import 'story.dart';

part 'book_mobi.dart';
part 'book_office.dart';
part 'book_page.dart';
part 'web_article.dart';

class Book {
  String title;
  String author;

  /// What it is about.
  String about;
  List<String> genres;
  String text;
  Uint8List? cover;

  /// Pictures by the letter that stands for them in [text].
  final Map<String, Uint8List> pics;

  /// Where it was taken from.
  String source;

  /// Blank lines and torn lines put right.
  int cleaned = 0;

  /// The list of its chapters stood in the text, and was left out.
  bool contents = false;

  /// Its parts, when they are known already (several books put together).
  List<FoundPart>? parts;
  List<FoundPart> get found => parts ?? findParts(text);

  /// Its name stood in the text over it, so it is not a guess.
  bool named = false;

  /// A plain text: «#» stands there as the writer put it.
  bool plain = false;

  /// The files it was read from, as they were: kept beside the story, to be
  /// given back.
  List<(String, Uint8List)> raw = const [];

  /// The file it lay in, when that was a zip.
  String file = '';

  Book({
    this.title = '',
    this.author = '',
    this.about = '',
    this.genres = const [],
    this.text = '',
    this.cover,
    Map<String, Uint8List>? pics,
    this.source = '',
  }) : pics = pics ?? {};

  bool get isEmpty => text.trim().isEmpty;
}

/// Why a file or a page gives no story, in words for the user.
class BookError implements Exception {
  final String message;
  const BookError(this.message);
  @override
  String toString() => message;
}

const bookExtensions = {
  'txt', 'fb2', 'epub', 'docx', 'html', 'htm', 'md', 'odt', 'odp', //
  'mobi', 'azw3', 'azw', 'prc', 'pptx', 'ppsx', 'ppt', 'pps',
};

/// Whether a file of this [name] may be a story (a .zip: fb2 are kept so).
bool looksLikeBook(String name) {
  final n = name.toLowerCase();
  return n.endsWith('.fb2.zip') || bookExtensions.contains(n.split('.').last);
}

/// The story in [bytes], whatever the file is called; [type] = the
/// Content-Type of a page.
Book readBook(Uint8List bytes, {String name = '', String type = ''}) {
  final b = _read(bytes, name, type);
  // The cover stands in the text too: it is shown over it already.
  final cover = b.cover;
  if (cover != null) {
    for (final MapEntry(:key, :value) in b.pics.entries.toList()) {
      if (value.length != cover.length) continue;
      if (base64.encode(value) != base64.encode(cover)) continue;
      b.text = b.text.replaceAll('$key\n', '').replaceAll(key, '');
      b.pics.remove(key);
    }
  }
  final (tidy, n) = tidyText(b.text);
  var (text, contents) = dropContents(tidy);
  // «# Название» over the chapters is the story's name, not a part of it.
  // Books with a name of their own only drop its repeat; Word and pages have
  // headings of one rank, so there it must stand right over a chapter.
  if (liftName(text) case (final title, final rest)?
      when _same(b.title, title) ||
          b.title.isEmpty &&
              (b.plain ||
                  rest.startsWith('#') ||
                  isPartHeading(rest.split('\n').first))) {
    b
      ..title = title
      ..named = true;
    text = rest;
  }
  if (b.title.isEmpty) b.title = fileTitle(b.file.isEmpty ? name : b.file);
  b
    ..title = _line(b.title)
    ..author = _line(b.author)
    ..about = tidyText(b.about).$1
    ..text = text
    ..contents = contents
    ..cleaned = n;
  if (b.isEmpty) throw const BookError('Текста внутри не нашлось');
  return b;
}

Book _read(Uint8List bytes, String name, String type) {
  bool starts(List<int> sign) =>
      bytes.length > sign.length &&
      [for (var i = 0; i < sign.length; i++) bytes[i] == sign[i]]
          .every((x) => x);
  if (starts([0x50, 0x4B, 3, 4])) {
    try {
      return _zip(bytes);
    } on BookError {
      rethrow;
    } catch (_) {
      throw _spoiled;
    }
  }
  if (starts(utf8.encode('%PDF'))) {
    throw const BookError(
      'Из PDF текст не достать — нужен .txt, .fb2, .epub или .docx',
    );
  }
  if (starts([0xD0, 0xCF, 0x11, 0xE0])) {
    var files = const <String, Uint8List>{};
    try {
      files = readOle(bytes);
    } on OleError {
      if (RegExp(r'\.pp[ts]$', caseSensitive: false).hasMatch(name)) {
        throw _spoiled;
      }
    }
    if (files.containsKey('PowerPoint Document')) return _ppt(files);
    if (files.containsKey('EncryptedPackage')) {
      throw const BookError('Файл под паролем — здесь не откроется');
    }
    throw const BookError('Старый .doc не читается — сохраните его как .docx');
  }
  if (starts(utf8.encode(r'{\rtf'))) {
    throw const BookError('.rtf не читается — сохраните его как .docx');
  }
  if (_looksMobi(bytes)) return _mobi(bytes);
  final wide =
      bytes.length > 1 &&
      (bytes[0] == 0xFF && bytes[1] == 0xFE ||
          bytes[0] == 0xFE && bytes[1] == 0xFF);
  // Zero bytes right at the start: a picture or a program, not text.
  if (!wide && bytes.take(4000).contains(0)) {
    throw const BookError('Это не текст — нужен .txt, .fb2, .epub или .docx');
  }
  final text = _decode(bytes, type);
  final head = text
      .substring(0, text.length < 3000 ? text.length : 3000)
      .toLowerCase();
  if (head.contains('<fictionbook')) return _fb2(text);
  final ext = name.toLowerCase().split('.').last;
  if (type.contains('html') ||
      ext == 'html' ||
      ext == 'htm' ||
      head.contains('<!doctype html') ||
      head.contains('<html')) {
    return readPage(text);
  }
  return Book(text: text.replaceAll(_private, ''))..plain = true;
}

bool _same(String a, String b) {
  String bare(String s) =>
      s.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ');
  return bare(a).trim() == bare(b).trim();
}

/// The name of a file as the name of the book in it.
String fileTitle(String name) {
  var n = name.split(RegExp(r'[\\/]')).last;
  n = n.replaceFirst(
    RegExp(
      r'(?:\.fb2)?\.(?:zip|txt|fb2|epub|docx|html?|md|od[tp]|mobi|azw3?|prc|pp[ts]x?)$',
      caseSensitive: false,
    ),
    '',
  );
  return n.replaceAll('_', ' ').trim();
}

String _line(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim();

final _charset = RegExp(
  r'''(?:charset|encoding)\s*=\s*["']?([\w-]+)''',
  caseSensitive: false,
);

/// A page says how it is written; one bad letter in UTF-8 is no reason to
/// read it all as Windows-1251.
String _decode(Uint8List b, String type) {
  final head = latin1.decode(b.sublist(0, b.length < 2000 ? b.length : 2000));
  final said = (_charset.firstMatch(type) ?? _charset.firstMatch(head))?[1]
      ?.toLowerCase();
  if (said == 'utf-8' || said == 'utf8') {
    return utf8.decode(b, allowMalformed: true);
  }
  if (said == 'koi8-r' || said == 'koi8-u') {
    return String.fromCharCodes([
      for (final c in b)
        c < 0x80
            ? c
            : c >= 0xC0
            ? _koi8.codeUnitAt(c - 0xC0)
            : const {0xA3: 0x451, 0xB3: 0x401}[c] ?? 0x20,
    ]);
  }
  return decodeTextFile(b);
}

/// The Russian letters of KOI8-R (lib.ru keeps to it).
const _koi8 =
    'юабцдефгхийклмнопярстужвьызшэщчъ'
    'ЮАБЦДЕФГХИЙКЛМНОПЯРСТУЖВЬЫЗШЭЩЧЪ';

// ---- cleaning ----

/// Letters kept for pictures: not to come from the text itself.
final _private = RegExp('[\uE000-\uF8FF]');
final _ghosts = RegExp('[\u00AD\u200B-\u200F\u2028\u2029\u2060\uFEFF]');

/// Puts a copied text right: at most one blank line in a row, no spaces at
/// the edges, and lines torn in the middle of a sentence joined back.
/// Says how many lines were put right.
(String, int) tidyText(String raw) {
  final lines = [
    for (final l
        in raw
            .replaceAll('\r\n', '\n')
            .replaceAll('\r', '\n')
            .replaceAll(_ghosts, '')
            .split('\n'))
      l.replaceAll(RegExp(r'[\u00A0\t]'), ' ').trimRight(),
  ];
  final joined = _joinTorn(lines);
  final torn = lines.length - joined.length;
  final (text, blanks) = squeeze(joined.map((l) => l.trim()).join('\n'));
  return (text.trim(), torn + blanks);
}

final _endsRe = RegExp(r'''[.!?…:;»"“”)\]*]$''');
final _lowerRe = RegExp(r'^[a-zа-яё]');
final _hyphenRe = RegExp(r'[a-zа-яё]-$', caseSensitive: false);

/// «кто-то», «кое-как», «из-за» keep their hyphen at a line's end.
final _keepHyphen = RegExp(
  r'(?:^|\s)(?:кое|из|по)-$|-\n(?:то|либо|нибудь|за|под|ка|таки|де)(?![а-яё])',
  caseSensitive: false,
);

/// Books typed for paper have every line cut at one width. Only a text that
/// is torn all through is touched: poems and chats are left alone.
List<String> _joinTorn(List<String> lines) {
  final full = [
    for (final l in lines)
      if (l.trim().isNotEmpty) l.trim().length,
  ]..sort();
  if (full.length < 8) return lines;
  final width = full[(full.length * 0.9).floor()];
  if (width < 40 || width > 130) return lines;
  bool goesOn(int i) {
    final a = lines[i].trim();
    final b = lines[i + 1];
    return a.isNotEmpty &&
        b.trim().isNotEmpty &&
        !_endsRe.hasMatch(a) &&
        a.length > width * 0.7 &&
        _lowerRe.hasMatch(b.trim());
  }

  var breaks = 0;
  var torn = 0;
  for (var i = 0; i + 1 < lines.length; i++) {
    if (lines[i].trim().isEmpty || lines[i + 1].trim().isEmpty) continue;
    breaks++;
    if (goesOn(i)) torn++;
  }
  if (torn < 4 || torn < breaks * 0.35) return lines;
  final out = <String>[];
  for (final (i, l) in lines.indexed) {
    final prev = i == 0 ? '' : lines[i - 1];
    // A new paragraph is indented, is a line of speech, or comes after a
    // short line.
    final fresh =
        i == 0 ||
        l.trim().isEmpty ||
        prev.trim().isEmpty ||
        prev.trim().length < width * 0.7 ||
        l.startsWith('  ') && !prev.startsWith('  ') ||
        RegExp(r'^\s*[-–—]\s').hasMatch(l) ||
        l.trim().startsWith('#') ||
        isPartHeading(l) ||
        isPartHeading(prev) ||
        isSceneBreak(l) ||
        isSceneBreak(prev);
    if (fresh) {
      out.add(l);
      continue;
    }
    final before = out.removeLast();
    final next = l.trim();
    if (_hyphenRe.hasMatch(before) && _lowerRe.hasMatch(next)) {
      final keep =
          _keepHyphen.hasMatch('$before\n$next') ||
          _keepHyphen.hasMatch(before);
      out.add('${keep ? before : before.substring(0, before.length - 1)}$next');
    } else {
      out.add('$before $next');
    }
  }
  return out;
}

// ---- pictures ----

class _Pics {
  final map = <String, Uint8List>{};
  final _of = <String, String>{};

  /// The letter for picture [key]; '' when there is none.
  String letter(String key, Uint8List? Function() load) {
    final had = _of[key];
    // The same drawing between all scenes: once is enough.
    if (had != null) return '';
    final b = load();
    if (b == null || b.length < 2500 || map.length > 2000) return '';
    final ch = String.fromCharCode(0xE000 + map.length);
    map[ch] = b;
    return _of[key] = ch;
  }
}

String _wrap(String s, String mark) => s
    .split('\n')
    .map((l) {
      final t = l.trim();
      if (t.isEmpty || t.contains('*')) return l;
      return l.replaceFirst(t, '$mark$t$mark');
    })
    .join('\n');

/// Chapter lines, put together: «Глава 1» and its name right under it are
/// one, the book's own name is none.
class _Text {
  final String book;
  final _out = <String>[];
  String _head = '';
  _Text({this.book = ''});

  void heading(String s) {
    final t = _line(s.replaceAll('*', ''));
    if (t.isEmpty || t.toLowerCase() == book.toLowerCase()) return;
    if (t.length > 90) return line(t);
    if (_head.isNotEmpty && !_isVolume(_head) && _head != t) {
      final both = '$_head${RegExp(r'[.!?…:]$').hasMatch(_head) ? '' : '.'} $t';
      if (both.length <= 90) {
        _head = both;
        return;
      }
    }
    _flush();
    _head = t;
  }

  static bool _isVolume(String s) =>
      isPartHeading(s) &&
      RegExp(
        r'^(?:том|книга|арка|volume|book)\s',
        caseSensitive: false,
      ).hasMatch(s);

  void line(String s) {
    final t = s.trim();
    if (t.isEmpty) return;
    // The contents name the chapter, and so does its first line.
    if (_head.isNotEmpty && _line(t.replaceAll('*', '')) == _head) return;
    _flush();
    _out.add(t);
  }

  void blank() {
    if (_head.isEmpty) _out.add('');
  }

  void _flush() {
    if (_head.isEmpty) return;
    _out.add('# $_head');
    _head = '';
  }

  @override
  String toString() {
    _flush();
    return _out.join('\n');
  }
}

// ---- fb2 ----

XmlDocument _xml(String s) {
  try {
    return XmlDocument.parse(s);
  } on XmlException {
    // Real files have stray ampersands.
    try {
      return XmlDocument.parse(
        s.replaceAll(RegExp(r'&(?!(?:#\d+|#x[\da-fA-F]+|\w+);)'), '&amp;'),
      );
    } on XmlException {
      throw const BookError('Файл повреждён — не читается');
    }
  }
}

extension on XmlElement {
  Iterable<XmlElement> kids(String name) =>
      childElements.where((e) => e.name.local == name);
  XmlElement? kid(String name) => kids(name).firstOrNull;
  Iterable<XmlElement> deep(String name) =>
      descendantElements.where((e) => e.name.local == name);
  String? attr(String name) =>
      attributes.where((a) => a.name.local == name).firstOrNull?.value;
}

Book _fb2(String source) {
  final root = _xml(source).rootElement;
  final info = root.kid('description')?.kid('title-info');
  final binary = {for (final b in root.kids('binary')) b.attr('id') ?? '': b};
  Uint8List? pic(String? href) {
    final b = binary[(href ?? '').replaceFirst('#', '')];
    if (b == null) return null;
    try {
      return base64.decode(b.innerText.replaceAll(RegExp(r'\s'), ''));
    } on FormatException {
      return null;
    }
  }

  String inline(XmlNode n) {
    if (n is XmlText || n is XmlCDATA) {
      return (n.value ?? '').replaceAll(RegExp(r'\s+'), ' ');
    }
    if (n is! XmlElement) return '';
    final s = n.children.map(inline).join();
    return switch (n.name.local) {
      'emphasis' => _wrap(s, '*'),
      'strong' => _wrap(s, '**'),
      // Marks of the notes at the end.
      'a' when n.attr('type') == 'note' => '',
      _ => s,
    };
  }

  final title = _line(info?.kid('book-title')?.innerText ?? '');
  final pics = _Pics();
  final out = _Text(book: title);
  void walk(XmlElement e) {
    for (final c in e.childElements) {
      switch (c.name.local) {
        case 'title':
          for (final p in c.childElements) {
            out.heading(inline(p));
          }
        case 'section' || 'epigraph' || 'cite' || 'poem' || 'annotation':
          walk(c);
        case 'stanza':
          walk(c);
          out.blank();
        case 'empty-line':
          out.blank();
        case 'image':
          final href = c.attr('href');
          out.line(pics.letter(href ?? '', () => pic(href)));
        case 'subtitle':
          final t = inline(c).trim();
          isPartHeading(t) ? out.heading(t) : out.line(_wrap(t, '**'));
        case 'table':
          for (final r in c.deep('tr')) {
            out.line(r.childElements.map((x) => _line(inline(x))).join(' · '));
          }
        default:
          out.line(inline(c));
      }
    }
  }

  // The second body holds the notes.
  for (final b in root.kids('body')) {
    if (b.attr('name') == 'notes' || b.attr('name') == 'comments') continue;
    walk(b);
  }
  String person(XmlElement a) => [
    for (final k in ['first-name', 'middle-name', 'last-name', 'nickname'])
      if (k != 'nickname' ||
          a.kid('last-name') == null && a.kid('first-name') == null)
        a.kid(k)?.innerText.trim() ?? '',
  ].where((s) => s.isNotEmpty).join(' ');
  return Book(
    title: title,
    author: [...?info?.kids('author').map(person)]
        .where((s) => s.isNotEmpty)
        .join(', '),
    about: [
      ...?info?.kid('annotation')?.childElements.map((p) => _line(p.innerText)),
    ].join('\n'),
    genres: {
      for (final g in info?.kids('genre') ?? const <XmlElement>[])
        ?_genres[g.innerText.trim().split('_').first],
    }.toList(),
    text: '$out',
    cover: pic(info?.kid('coverpage')?.kid('image')?.attr('href')),
    pics: pics.map,
  );
}

/// The beginnings of fb2's genre codes worth keeping.
const _genres = {
  'sf': 'Фантастика',
  'love': 'Романтика',
  'det': 'Детектив',
  'detective': 'Детектив',
  'thriller': 'Триллер',
  'adventure': 'Приключения',
  'adv': 'Приключения',
  'humor': 'Комедия',
  'fantasy': 'Фэнтези',
  'popadanec': 'Исекай',
};

// ---- zip: epub, docx, a zipped fb2 or txt ----

Book _zip(Uint8List bytes) {
  final Archive zip;
  try {
    zip = ZipDecoder().decodeBytes(bytes);
  } catch (_) {
    throw const BookError('Файл повреждён — не читается');
  }
  if (zip.files.fold(0, (a, f) => a + f.size) > 400 << 20) {
    throw const BookError('Файл слишком большой');
  }
  final files = {
    for (final f in zip.files)
      if (f.isFile) f.name: f,
  };
  if (files.containsKey('word/document.xml')) return _docx(files);
  if (files.containsKey('ppt/presentation.xml')) return _pptx(files);
  if (files.containsKey('META-INF/container.xml')) return _epub(files);
  if (files.containsKey('content.xml')) return _odf(files);
  final inside = [
    for (final f in files.values)
      if (looksLikeBook(f.name)) f,
  ];
  if (inside.length == 1) {
    final b = _read(_bytes(inside.first), inside.first.name, '');
    return b..file = inside.first.name;
  }
  throw BookError(
    inside.isEmpty
        ? 'В архиве нет рассказа'
        : 'В архиве несколько файлов — распакуйте его и выберите нужные',
  );
}

Uint8List _bytes(ArchiveFile f) => f.readBytes() ?? Uint8List(0);

XmlElement? _xmlIn(Map<String, ArchiveFile> files, String name) {
  final f = files[name];
  return f == null ? null : _xml(_decode(_bytes(f), '')).rootElement;
}

/// `../images/a.jpg` as seen from [from].
String _at(String from, String href) {
  var h = href.split('#').first;
  try {
    h = Uri.decodeComponent(h);
  } catch (_) {}
  if (h.startsWith('/')) return h.substring(1);
  final dir = from.split('/')..removeLast();
  for (final p in h.split('/')) {
    if (p == '..') {
      if (dir.isNotEmpty) dir.removeLast();
    } else if (p != '.' && p.isNotEmpty) {
      dir.add(p);
    }
  }
  return dir.join('/');
}

/// `<title/>` is a whole element in a book and an open one on a page: read
/// as a page, it would swallow the text after it.
String _opened(String xhtml) => xhtml.replaceAllMapped(
  RegExp(r'<([a-zA-Z][\w:]*)((?:\s[^<>]*?)?)/>'),
  (m) =>
      const {
        'br',
        'hr',
        'img',
        'image',
        'meta',
        'link',
        'col',
        'input',
      }.contains(m[1]!.toLowerCase())
      ? m[0]!
      : '<${m[1]}${m[2]}></${m[1]}>',
);

final _contentsRe = RegExp(
  r'^(?:table of contents|contents|содержание|оглавление)$',
  caseSensitive: false,
);

/// A list of the chapters is not a chapter.
bool _onlyLinks(dom.Element body) {
  final links = body
      .querySelectorAll('a')
      .fold(0, (a, e) => a + _line(e.text).length);
  // Not counting how the page is laid out: that may be longer than words.
  final all = _line(body.text).length;
  if (links > 40) return links > all * 0.7;
  // A short one says what it is.
  final head = _line(body.querySelector('h1,h2,h3')?.text ?? '');
  return links > 0 &&
      _contentsRe.hasMatch(head) &&
      links > (all - head.length) * 0.7;
}

Book _epub(Map<String, ArchiveFile> files) {
  if (files.containsKey('META-INF/encryption.xml') &&
      files.containsKey('META-INF/rights.xml')) {
    throw const BookError('Книга защищена от копирования');
  }
  final opfPath = _xmlIn(
    files,
    'META-INF/container.xml',
  )?.deep('rootfile').firstOrNull?.attr('full-path');
  final opf = opfPath == null ? null : _xmlIn(files, opfPath);
  if (opf == null) throw const BookError('Файл повреждён — не читается');
  final meta = opf.kid('metadata');
  final items = {
    for (final i in opf.kid('manifest')?.kids('item') ?? const <XmlElement>[])
      i.attr('id') ?? '': i,
  };
  String path(XmlElement i) => _at(opfPath!, i.attr('href') ?? '');
  final title = _line(meta?.kid('title')?.innerText ?? '');

  // Names of the chapters, for files that do not say them themselves.
  final names = <String, String>{};
  for (final i in items.values) {
    final p = path(i);
    if (i.attr('media-type') == 'application/x-dtbncx+xml') {
      for (final n
          in _xmlIn(files, p)?.deep('navPoint') ?? const <XmlElement>[]) {
        final src = n.kid('content')?.attr('src') ?? '';
        names.putIfAbsent(
          _at(p, src),
          () => _line(n.kid('navLabel')?.innerText ?? ''),
        );
      }
    } else if ((i.attr('properties') ?? '').split(' ').contains('nav')) {
      final f = files[p];
      if (f == null) continue;
      for (final a
          in html.parse(_decode(_bytes(f), '')).querySelectorAll('nav a')) {
        names.putIfAbsent(
          _at(p, a.attributes['href'] ?? ''),
          () => _line(a.text),
        );
      }
    }
  }

  final pics = _Pics();
  final out = _Text(book: title);
  for (final r in opf.kid('spine')?.kids('itemref') ?? const <XmlElement>[]) {
    final item = items[r.attr('idref')];
    if (item == null || r.attr('linear') == 'no') continue;
    if ((item.attr('properties') ?? '').split(' ').contains('nav')) continue;
    final p = path(item);
    final f = files[p];
    if (f == null) continue;
    final body = html.parse(_opened(_decode(_bytes(f), ''))).body;
    if (body == null) continue;
    if (_onlyLinks(body)) continue;
    if (body.querySelector('h1,h2,h3') == null) out.heading(names[p] ?? '');
    _html(
      body,
      out,
      headings: true,
      image: (src) => pics.letter(_at(p, src), () {
        final x = files[_at(p, src)];
        return x == null ? null : _bytes(x);
      }),
    );
  }
  final coverId = meta
      ?.kids('meta')
      .where((m) => m.attr('name') == 'cover')
      .firstOrNull
      ?.attr('content');
  final cover =
      items.values
          .where((i) => (i.attr('properties') ?? '').contains('cover-image'))
          .firstOrNull ??
      items[coverId];
  final coverFile = cover == null ? null : files[path(cover)];
  return Book(
    title: title,
    author: [...?meta?.kids('creator').map((c) => _line(c.innerText))]
        .join(', '),
    about:
        html.parse(meta?.kid('description')?.innerText ?? '').body?.text ?? '',
    text: '$out',
    cover: coverFile == null ? null : _bytes(coverFile),
    pics: pics.map,
  );
}

Book _docx(Map<String, ArchiveFile> files) {
  final body = _xmlIn(files, 'word/document.xml')!.kid('body');
  if (body == null) throw const BookError('Файл повреждён — не читается');
  // In a Russian Word "heading 1" may have the id "1".
  final styles = <String, String>{
    for (final s
        in _xmlIn(files, 'word/styles.xml')?.kids('style') ??
            const <XmlElement>[])
      s.attr('styleId') ?? '': (s.kid('name')?.attr('val') ?? '').toLowerCase(),
  };
  final rels = {
    for (final r
        in _xmlIn(files, 'word/_rels/document.xml.rels')?.childElements ??
            const <XmlElement>[])
      r.attr('Id') ?? '': r.attr('Target') ?? '',
  };
  bool on(XmlElement? e) =>
      e != null && !const {'0', 'false', 'none'}.contains(e.attr('val'));
  final pics = _Pics();
  final out = _Text();
  var title = '';
  for (final p in body.deep('p')) {
    final style = p.kid('pPr')?.kid('pStyle')?.attr('val') ?? '';
    final name = styles[style] ?? style.toLowerCase();
    final head = RegExp(r'^(?:heading|заголовок)\s*[1-4]').hasMatch(name);
    final t = StringBuffer();
    // Neighbours that look the same are one phrase.
    var mark = '';
    var piece = '';
    void close() {
      t.write(mark.isEmpty || head ? piece : _wrap(piece, mark));
      piece = '';
    }

    for (final r in p.deep('r')) {
      final pr = r.kid('rPr');
      final m = '${on(pr?.kid('b')) ? '**' : ''}${on(pr?.kid('i')) ? '*' : ''}';
      if (m != mark) {
        close();
        mark = m;
      }
      for (final c in r.childElements) {
        switch (c.name.local) {
          case 't':
            piece += c.innerText;
          case 'tab':
            piece += ' ';
          case 'br' when c.attr('type') == null:
            piece += '\n';
          case 'drawing':
            final id = c.deep('blip').firstOrNull?.attr('embed');
            final f = files[_at('word/document.xml', rels[id] ?? '')];
            final ch = pics.letter(
              id ?? '',
              () => f == null ? null : _bytes(f),
            );
            if (ch.isNotEmpty) piece += '\n$ch\n';
        }
      }
    }
    close();
    final s = '$t';
    if (name == 'title' || name == 'название') {
      title = title.isEmpty ? _line(s) : title;
    } else if (head) {
      out.heading(s);
    } else if (s.trim().isEmpty) {
      out.blank();
    } else {
      out.line(s);
    }
  }
  final core = _xmlIn(files, 'docProps/core.xml');
  final said = _line(core?.kid('title')?.innerText ?? '');
  return Book(
    title: title.isNotEmpty ? title : said,
    author: '',
    text: '$out',
    pics: pics.map,
  );
}

// ---- pages ----

const _blocks = {
  'p', 'div', 'section', 'article', 'li', 'ul', 'ol', 'blockquote', 'pre', //
  'table', 'tr', 'td', 'figure', 'figcaption', 'main', 'center', 'dl', 'dd',
  'dt', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'body',
};

/// The text under [root]; [headings] = every `h1`…`h3` names a chapter,
/// else only what reads as one.
void _html(
  dom.Element root,
  _Text out, {
  required bool headings,
  String Function(String src)? image,
}) {
  final buf = StringBuffer();
  void flush() {
    final s = '$buf';
    buf.clear();
    if (s.trim().isEmpty) return;
    // Two <br> in a row part paragraphs.
    for (final l in s.trim().split('\n')) {
      l.trim().isEmpty ? out.blank() : out.line(l);
    }
    // Books keep their paragraphs close, pages set them apart.
    if (!headings) out.blank();
  }

  String inline(dom.Node n) {
    if (n is dom.Text) return n.text.replaceAll(RegExp(r'[ \t\r\n]+'), ' ');
    if (n is! dom.Element) return '';
    switch (n.localName) {
      case 'br':
        return '\n';
      case 'script' || 'style' || 'noscript' || 'sup' || 'head':
        return '';
      case 'img' || 'image':
        final src =
            n.attributes['src'] ??
            n.attributes.entries
                .where((e) => '${e.key}'.endsWith('href'))
                .firstOrNull
                ?.value;
        final ch = src == null ? '' : image?.call(src) ?? '';
        return ch.isEmpty ? '' : '\n$ch\n';
    }
    final s = n.nodes.map(inline).join();
    return switch (n.localName) {
      'i' || 'em' => _wrap(s, '*'),
      'b' || 'strong' => _wrap(s, '**'),
      _ => s,
    };
  }

  void walk(dom.Element e) {
    for (final n in e.nodes) {
      if (n is! dom.Element) {
        buf.write(inline(n));
        continue;
      }
      final tag = n.localName!;
      if (tag == 'hr') {
        flush();
        out.line('***');
        continue;
      }
      final level = RegExp(r'^h[1-6]$').hasMatch(tag);
      if (level) {
        flush();
        final t = inline(n);
        // A picture may stand in the heading.
        for (final l in t.split('\n').where((l) => PartText.hasPic(l))) {
          out.line(l);
        }
        final words = _line(
          t.split('\n').where((l) => !PartText.hasPic(l)).join(' '),
        );
        if (headings && tag.compareTo('h3') <= 0 || isPartHeading(words)) {
          out.heading(words);
        } else {
          out.line(_wrap(words, '**'));
        }
        continue;
      }
      if (_blocks.contains(tag) ||
          n.querySelector('p,div,br,h1,h2,h3,li,blockquote') != null) {
        flush();
        walk(n);
        flush();
        continue;
      }
      buf.write(inline(n));
    }
  }

  walk(root);
  flush();
}

final _aside = RegExp(
  r'(?:^|[\s_-])(?:comments?|share|social|related|menu|sidebar|banner|advert\w*|'
  r'ads?|promo|cookies?|breadcrumbs?|pagination|pager|footer|header|nav|'
  r'navigation|rating|subscribe|recommend\w*|popup|modal)(?:$|[\s_-])',
  caseSensitive: false,
);

/// The story of a web page: the block most of the text stands in, without
/// menus, comments and buttons.
Book readPage(String source) {
  final doc = html.parse(source);
  String meta(String key) => _line(
    doc
            .querySelectorAll('meta')
            .where(
              (m) =>
                  m.attributes['property'] == key ||
                  m.attributes['name'] == key,
            )
            .firstOrNull
            ?.attributes['content'] ??
        '',
  );
  final site = meta('og:site_name');
  var title = meta('og:title');
  // «Тоска — Сайт» in the tab, «Тоска» over the text.
  final h1 = _line(doc.querySelector('h1')?.text ?? '');
  if (title.isEmpty || h1.isNotEmpty && title.startsWith(h1)) title = h1;
  if (title.isEmpty) title = _line(doc.querySelector('title')?.text ?? '');
  if (site.isNotEmpty) {
    title = title.replaceFirst(
      RegExp('\\s*[|—–•-]\\s*${RegExp.escape(site)}\\s*\$'),
      '',
    );
  }
  var author = meta('author');
  if (author.isEmpty) {
    author = _line(
      doc.querySelector('[rel=author],[itemprop=author]')?.text ?? '',
    );
  }
  if (author.length > 80) author = '';

  final body = doc.body;
  if (body == null) return Book(title: title);
  for (final e in body.querySelectorAll(
    'script,style,noscript,iframe,svg,select,button,nav,aside,form,footer,'
    '[hidden],[aria-hidden=true]',
  )) {
    e.remove();
  }
  final all = body.text.trim().length;
  for (final e in body.querySelectorAll('[class],[id]')) {
    if (_aside.hasMatch('${e.className} ${e.id}') &&
        e.text.trim().length < all * 0.4) {
      e.remove();
    }
  }

  final best = _mostText(body);
  final out = _Text(book: title);
  _html(best, out, headings: false);
  return Book(title: title, author: author, text: '$out');
}

/// The block most of the text under [body] stands in.
dom.Element _mostText(dom.Element body) {
  // Each paragraph speaks for the block it is in, and half for the next.
  final score = <dom.Element, double>{};
  void add(dom.Element? e, double n) {
    if (e != null) score[e] = (score[e] ?? 0) + n;
  }

  void weigh(dom.Element e) {
    var own = 0;
    for (final n in e.nodes) {
      if (n is dom.Text) own += n.text.trim().length;
      if (n is dom.Element) {
        weigh(n);
        if (!_blocks.contains(n.localName) && n.localName != 'a') {
          own += n.text.trim().length;
        }
      }
    }
    if (own < 25) return;
    final para = const {'p', 'li', 'blockquote', 'pre'}.contains(e.localName);
    final to = para ? e.parent : e;
    add(to, own.toDouble());
    add(to?.parent, own / 2);
  }

  weigh(body);
  var best = body;
  var top = 0.0;
  for (final MapEntry(:key, :value) in score.entries) {
    if (value > top) {
      best = key;
      top = value;
    }
  }
  return best;
}
