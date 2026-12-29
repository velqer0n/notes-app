/// Where chapters begin in one long run of pages: by what is written on
/// them, by how the files are called, by what lies beside them. Nothing is
/// cut here; it is only found and said why.
library;

import 'dart:convert';
import 'dart:math' as math;

import 'manga.dart' show Chapter;
import 'page_text.dart';
import 'page_zip.dart';
import 'manga.dart' show parseChapterName;

/// Why a chapter is thought to begin somewhere, the surest first.
enum CutWhy {
  list('указано в файле комикса', true),
  heading('написано на странице', true),
  folder('страницы лежали в отдельной папке', true),
  names('номера страниц в файлах начинаются заново', true),
  twin('так же разбит этот комикс на другом языке', true),
  hand('указано вами', true),
  ending('перед ней написано, что глава закончилась', false),
  order('номер на странице не по порядку', false),
  repeat('здесь повторяется одна и та же страница', false),
  size('дальше страницы другого размера', false);

  final String said;
  final bool sure;
  const CutWhy(this.said, this.sure);
}

/// A chapter begins with [page] (from 0).
class Cut {
  int page;
  String number;
  String name;
  final CutWhy why;

  /// The words it was told by.
  final String said;
  bool on;
  Cut(
    this.page, {
    this.number = '',
    this.name = '',
    required this.why,
    this.said = '',
    bool? on,
  }) : on = on ?? why.sure;
}

/// What a page says of chapters. [ends]: the chapter ends with it.
typedef Heading = ({String number, String name, bool ends, String said});

// ------------------------------------------------------------ inscriptions

const _count = {
  'one': 1, 'two': 2, 'three': 3, 'four': 4, 'five': 5, 'six': 6, //
  'seven': 7, 'eight': 8, 'nine': 9, 'ten': 10, 'eleven': 11, 'twelve': 12,
  'thirteen': 13, 'fourteen': 14, 'fifteen': 15, 'sixteen': 16,
  'seventeen': 17, 'eighteen': 18, 'nineteen': 19, 'twenty': 20,
  'первая': 1, 'вторая': 2, 'третья': 3, 'четвертая': 4, 'пятая': 5, //
  'шестая': 6, 'седьмая': 7, 'восьмая': 8, 'девятая': 9, 'десятая': 10,
  'одиннадцатая': 11, 'двенадцатая': 12, 'тринадцатая': 13,
  'четырнадцатая': 14, 'пятнадцатая': 15, 'шестнадцатая': 16,
  'семнадцатая': 17, 'восемнадцатая': 18, 'девятнадцатая': 19,
  'двадцатая': 20,
};

const _word =
    r'chapter|chap|ch|episode|ep|глава|эпизод|серия|выпуск|'
    r'chapitre|épisode|cap[ií]tulo|episodio|kapitel|folge|'
    r'エピソード|チャプター';
// A digit is easily taken for a letter like it.
const _digits = r'[lI|]?[0-9０-９][0-9０-９lIOОoЗз|]{0,3}(?:[.,][0-9]{1,2})?';
final _named = RegExp(
  '^[^\\p{L}\\p{N}]*($_word)(?=[^\\p{L}]|\\p{N})[\\s.:#№°\\-–—]*'
  '($_digits|[lI|]{1,2}(?![\\p{L}])|[ivxIVX]{1,6}(?![\\p{L}])|\\p{L}+)(.*)\$',
  caseSensitive: false,
  unicode: true,
);
// «пятая глава», «5 глава».
final _turned = RegExp(
  r'^[^\p{L}\p{N}]*(\d{1,4}|\p{L}+)(?:-?я)?\s+(глава|серия)(?!\p{L})(.*)$',
  caseSensitive: false,
  unicode: true,
);
final _east = RegExp(
  r'第\s*([0-9０-９lIOo.]{1,6}|[〇零一二三四五六七八九十百]{1,6})\s*'
  r'([話话章回集幕])(?:目)?(.*)$',
);
// Its last sign was not read. Alone it may be «the first», so it only fills
// a gap between chapters that are sure.
final _eastBare = RegExp(
  r'^\W*第\s*([0-9]{1,4}|[一二三四五六七八九十百]{1,6})[\s\-–—ー.]*$',
);
final _ended = RegExp(
  r'^[^\p{L}]*(?:(?:the\s+)?end\s+of\s+(?:the\s+)?|конец\s+|fin\s+(?:du|de)\s+)'
  '(?:$_word|главы|эпизода|серии|выпуска)(?!\\p{L})[\\s.:#№]*($_digits)?',
  caseSensitive: false,
  unicode: true,
);
final _eastEnd = RegExp(r'^\s*[・:：。\s]*(完|終|终|おわり|了)\s*[。!！]*$');
final _eastNext = RegExp(r'(次回|次号|下回|下一|下集|つづく|待续|待續|未完)');
final _next = RegExp(
  r'(next\s+(?:time|chapter|episode)|to be continued|следующ|продолжение)',
  caseSensitive: false,
);

int? _eastNumber(String s) {
  const d = '〇一二三四五六七八九';
  if (!s.contains(RegExp('[十百]'))) {
    return int.tryParse(
      s.replaceAll('零', '〇').split('').map((c) => d.indexOf(c)).join(),
    );
  }
  var sum = 0, now = 0;
  for (final c in s.split('')) {
    switch (c) {
      case '百':
        sum += math.max(1, now) * 100;
        now = 0;
      case '十':
        sum += math.max(1, now) * 10;
        now = 0;
      default:
        now = math.max(0, d.indexOf(c));
    }
  }
  return sum + now;
}

int? _roman(String s) {
  const v = {'I': 1, 'V': 5, 'X': 10};
  final u = s.toUpperCase();
  if (!RegExp(r'^X{0,3}(IX|IV|V?I{0,3})$').hasMatch(u) || u.isEmpty) {
    return null;
  }
  var sum = 0;
  for (var i = 0; i < u.length; i++) {
    final a = v[u[i]]!, b = i + 1 < u.length ? v[u[i + 1]]! : 0;
    sum += a < b ? -a : a;
  }
  return sum;
}

String? _number(String s) {
  final word = _count[s.toLowerCase().replaceAll('ё', 'е')];
  if (word != null) return '$word';
  if (RegExp(r'^[〇零一二三四五六七八九十百]+$').hasMatch(s)) {
    final n = _eastNumber(s);
    return n == null ? null : '$n';
  }
  final r = _roman(s);
  if (r != null) return '$r';
  final t = s
      .replaceAllMapped(
        RegExp('[０-９]'),
        (m) => String.fromCharCode(m[0]!.codeUnitAt(0) - 0xFF10 + 0x30),
      )
      .replaceAll(RegExp('[lI|]'), '1')
      .replaceAll(RegExp('[OОo]'), '0')
      .replaceAll(RegExp('[Зз]'), '3')
      .replaceAll(',', '.');
  final n = double.tryParse(t);
  if (n == null || n >= 3000) return null;
  return n == n.roundToDouble() ? '${n.round()}' : '$n';
}

String _title(String s) {
  final t = s
      .replaceFirst(RegExp(r'^[\s:：.,\-–—~〜・|「『"«]+'), '')
      .replaceFirst(RegExp(r'[\s:：\-–—~〜・|」』"»]+$'), '')
      .trim();
  return t.length < 2 && !RegExp(r'[\u3040-\u9fff]').hasMatch(t) ? '' : t;
}

// Badly read by a letter: «pisode 18», «Глaва 5», «CHAPIER 7».
final _slipped = RegExp(
  '^[^\\p{L}\\p{N}]*(\\p{L}{4,9})[\\s.:#№]*($_digits)(?!\\p{L})(.*)\$',
  unicode: true,
);
const _whole = ['chapter', 'episode', 'chapitre', 'глава', 'эпизод'];

/// Whether [a] is [b] but for one letter.
bool _near(String a, String b) {
  if ((a.length - b.length).abs() > 1) return false;
  var i = 0;
  while (i < a.length && i < b.length && a[i] == b[i]) {
    i++;
  }
  final x = a.length >= b.length ? i + 1 : i;
  final y = b.length >= a.length ? i + 1 : i;
  return a.substring(math.min(x, a.length)) ==
      b.substring(math.min(y, b.length));
}

/// What one line says; null: nothing of chapters.
Heading? headingOf(String line) {
  final s = line.trim();
  if (s.length > 90) return null;
  if (_ended.firstMatch(s) case final m?) {
    return (
      number: m[1] == null ? '' : _number(m[1]!) ?? '',
      name: '',
      ends: true,
      said: s,
    );
  }
  if (_east.firstMatch(s) case final m?) {
    final before = s.substring(0, m.start);
    final n = _number(m[1]!);
    if (n == null) return null;
    if (_eastNext.hasMatch(s)) return null;
    // In the middle of a phrase it is only spoken of.
    if (before.trim().length > 14 || _middle.hasMatch(m[3]!)) return null;
    return _eastEnd.hasMatch(m[3]!)
        ? (number: n, name: '', ends: true, said: s)
        : (number: n, name: _title(m[3]!), ends: false, said: s);
  }
  if (_eastBare.firstMatch(s) case final m?) {
    final n = _number(m[1]!);
    return n == null ? null : (number: n, name: '', ends: false, said: s);
  }
  if (_next.hasMatch(s)) return null;
  String? n;
  var rest = '';
  if (_named.firstMatch(s) case final m?) {
    n = _number(m[2]!);
    rest = m[3]!;
    // «ch» and «ep» say little alone.
    if (m[1]!.length < 3 && !RegExp(r'\d').hasMatch(m[2]!)) return null;
  } else if (_turned.firstMatch(s) case final m?) {
    n = _number(m[1]!);
    rest = m[3]!;
  }
  if (n == null) {
    final m = _slipped.firstMatch(s);
    final w = m?[1]!.toLowerCase();
    // «Chapters 5», «главы 5»: spoken of, not misread.
    if (w == null || RegExp(r'^(chapters|episodes|глав[^а])$').hasMatch(w)) {
      return null;
    }
    if (!_whole.any((x) => _near(w, x))) return null;
    n = _number(m![2]!);
    rest = m[3]!;
  }
  if (n == null) return null;
  // «Chapter 5 was the best one»: said, not written over a chapter.
  if (RegExp(r'^\s*,?\s+\p{Ll}', unicode: true).hasMatch(rest)) return null;
  if (RegExp(r'^\s*[?!]').hasMatch(rest)) return null;
  return (number: n, name: _title(rest), ends: false, said: s);
}

// A particle right after: «第5話を読んだ», «第三章的».
final _middle = RegExp(r'^\s*(を|は|が|に|の|で|と|も|から|まで|的|里|中|是|就)');

final _alone = RegExp(
  '^[^\\p{L}\\p{N}]*($_word)[\\s.:#№]*\$',
  caseSensitive: false,
  unicode: true,
);
final _bare = RegExp('^\\W*($_digits)\\W*\$');

/// What a page says of chapters by its [lines]. More than two numbers are a
/// table of contents: nothing begins there, but it knows the names, put
/// into [names].
Heading? pageHeading(List<TextLine> lines, {Map<String, String>? names}) {
  final l = [...lines]..sort((a, b) => a.box.t.compareTo(b.box.t));
  final got = <(Heading, TextLine)>[];
  TextLine? near(TextLine a, bool Function(TextLine) fits) {
    TextLine? best;
    var far = double.infinity;
    for (final b in l) {
      if (identical(a, b) || !fits(b)) continue;
      final dx = math.max(0.0, math.max(b.box.l - a.box.r, a.box.l - b.box.r));
      final dy = math.max(0.0, math.max(b.box.t - a.box.b, a.box.t - b.box.b));
      if (b.box.b < a.box.t) continue;
      final d = dx + dy;
      if (d < far && d < 2.2 * math.max(a.box.size, b.box.size)) {
        far = d;
        best = b;
      }
    }
    return best;
  }

  for (final x in l) {
    var h = headingOf(x.text);
    var at = x;
    // «CHAPTER» over a big «18».
    if (h == null && _alone.hasMatch(x.text)) {
      final n = near(x, (b) => _bare.hasMatch(b.text));
      if (n != null) {
        h = headingOf('${x.text.trim()} ${n.text.trim()}');
        at = n;
      }
    }
    if (h == null) continue;
    if (h.name.isEmpty && !h.ends) {
      final t = near(
        at,
        (b) =>
            !identical(b, x) &&
            headingOf(b.text) == null &&
            !_bare.hasMatch(b.text) &&
            b.box.size > at.box.size * 0.45 &&
            b.text.length <= 60,
      );
      if (t != null) {
        h = (number: h.number, name: _title(t.text), ends: false, said: h.said);
      }
    }
    got.add((h, x));
  }
  final starts = [
    for (final (h, _) in got)
      if (!h.ends) h,
  ];
  if ({for (final h in starts) h.number}.length > 2) {
    for (final h in starts) {
      if (h.name.isNotEmpty) names?[h.number] ??= h.name;
    }
    return null;
  }
  if (got.isEmpty) return null;
  // Two numbers: the one written bigger.
  got.sort((a, b) {
    if (a.$1.ends != b.$1.ends) return a.$1.ends ? 1 : -1;
    return b.$2.box.size.compareTo(a.$2.box.size);
  });
  return got.first.$1;
}

/// Which lines of a page are worth reading when only a heading is looked
/// for: the biggest and those at the edges.
List<LineBox> headingLines(List<LineBox> all) {
  if (all.length <= 9) return all;
  final by = [...all]..sort((a, b) => b.size.compareTo(a.size));
  final down = [...all]..sort((a, b) => a.t.compareTo(b.t));
  return {...by.take(5), ...down.take(3), down.last}.toList();
}

double? _value(String s) => double.tryParse(s);

/// Chapters by what is written on the pages: [said] is by page.
List<Cut> cutsBySaid(Map<int, Heading> said, {Map<String, String>? names}) {
  final pages = said.keys.toList()..sort();
  final all = <(int, Heading)>[];
  final ends = <(int, Heading)>[];
  final bare = <(int, Heading)>[];
  for (final p in pages) {
    final h = said[p]!;
    if (h.ends) {
      ends.add((p, h));
    } else if (_value(h.number) != null) {
      (_eastBare.hasMatch(h.said) ? bare : all).add((p, h));
    }
  }
  // The longest run that grows: what falls out of it was read or meant
  // otherwise. Steps by one weigh more than leaps.
  final n = all.length;
  final best = List<double>.filled(n, 1), from = List<int>.filled(n, -1);
  var top = -1;
  for (var i = 0; i < n; i++) {
    final a = _value(all[i].$2.number)!;
    for (var j = 0; j < i; j++) {
      final d = a - _value(all[j].$2.number)!;
      if (d <= 0) continue;
      final w = best[j] + (d <= 1 ? 1 : 1 / (1 + math.log(d) * 0.5));
      if (w > best[i]) {
        best[i] = w;
        from[i] = j;
      }
    }
    if (top < 0 || best[i] > best[top]) top = i;
  }
  final run = <int>{};
  for (var i = top; i >= 0; i = from[i]) {
    run.add(i);
  }
  // The same number at the head of every page: the first of the run counts.
  final had = {for (final i in run) all[i].$2.number};
  final kept = <(int, Heading, bool)>[
    for (final (i, (p, h)) in all.indexed)
      if (run.contains(i))
        (p, h, true)
      else if (had.add(h.number))
        (p, h, false),
  ];
  for (final (p, h) in bare) {
    final v = _value(h.number)!;
    final sure = kept.where((k) => k.$3);
    final a = sure.where((k) => k.$1 < p).lastOrNull;
    final b = sure.where((k) => k.$1 > p).firstOrNull;
    if (a == null || _value(a.$2.number)! >= v) continue;
    if (b != null && _value(b.$2.number)! <= v) continue;
    if (b == null && _value(a.$2.number)! + 1 != v) continue;
    kept
      ..removeWhere((k) => k.$2.number == h.number)
      ..add((p, h, true))
      ..sort((x, y) => x.$1.compareTo(y.$1));
    had.add(h.number);
  }
  final out = <Cut>[
    for (final (p, h, ok) in kept)
      Cut(
        p,
        number: h.number,
        name: h.name.isNotEmpty ? h.name : names?[h.number] ?? '',
        why: ok ? CutWhy.heading : CutWhy.order,
        said: h.said,
      ),
  ];
  for (final (p, h) in ends) {
    // Known already: a chapter begins within a few pages after.
    if (out.any((c) => c.page > p && c.page <= p + 3)) continue;
    final no = int.tryParse(h.number);
    out.add(
      Cut(
        p + 1,
        number: no == null || had.contains('${no + 1}') ? '' : '${no + 1}',
        why: CutWhy.ending,
        said: h.said,
      ),
    );
  }
  return out..sort((a, b) => a.page.compareTo(b.page));
}

/// Whole numbers missing between those found: «главу 19 не нашёл».
List<int> missing(Iterable<Cut> cuts) {
  final have = [
    for (final c in cuts)
      if (c.on) ?_value(c.number)?.floor(),
  ]..sort();
  if (have.length < 2 || have.last - have.first > 2000) return const [];
  final set = have.toSet();
  return [
    for (var i = have.first; i < have.last; i++)
      if (!set.contains(i)) i,
  ];
}

// ------------------------------------------------------------------ files

final _nums = RegExp(r'\d+');

/// By folders and by page numbers that begin anew («05_001», «c012_p01»).
List<Cut> cutsByNames(List<String> names) {
  if (names.length < 4) return const [];
  final dirs = [
    for (final n in names)
      n.contains('/') ? n.substring(0, n.lastIndexOf('/')) : '',
  ];
  final out = <Cut>[];
  if (dirs.toSet().length > 1) {
    for (final (i, d) in dirs.indexed) {
      if (i > 0 && d == dirs[i - 1]) continue;
      final n = parseChapterName(d.split('/').last);
      out.add(
        Cut(
          i,
          number: n?.number ?? '',
          name: n?.name ?? d.split('/').last,
          why: CutWhy.folder,
          said: d,
        ),
      );
    }
    // A folder for every page or two is something else.
    if (out.length * 2 <= names.length) return out;
    out.clear();
  }
  final t = [
    for (final n in names)
      [
        for (final m in _nums.allMatches(n.split('/').last.split('.').first))
          int.tryParse(m[0]!) ?? 0,
      ],
  ];
  if (t.any((l) => l.isEmpty)) return const [];
  for (var i = 0; i < t.length; i++) {
    if (i > 0 && t[i].last > t[i - 1].last) continue;
    if (i > 0 && t[i].last > 3) continue;
    // The number that stands for the chapter: the last but one, when it
    // changes just here.
    var no = '';
    if (t[i].length > 1) {
      final a = t[i][t[i].length - 2];
      final before = i > 0 && t[i - 1].length > 1
          ? t[i - 1][t[i - 1].length - 2]
          : null;
      if (before == null || before < a) no = '$a';
    }
    out.add(Cut(i, number: no, why: CutWhy.names, said: names[i]));
  }
  if (out.length < 2 || out.length * 3 > names.length) return const [];
  // The number of the comic itself is the same everywhere.
  if (out.length > 1 && out[0].number == out[1].number) out[0].number = '';
  return out;
}

final _mark = RegExp(r'<Page\b[^>]*>');
String? _attr(String tag, String name) =>
    RegExp('\\b$name="([^"]*)"').firstMatch(tag)?[1];

/// By the list a reader or a site put beside the pages.
List<Cut> cutsByPaper(String file, String text, int pages) {
  final got = <(int, String)>[];
  var fromZero = true;
  if (file.toLowerCase().endsWith('.xml')) {
    for (final m in _mark.allMatches(text)) {
      final at = int.tryParse(_attr(m[0]!, 'Image') ?? '');
      final name = _attr(m[0]!, 'Bookmark') ?? '';
      if (at != null && name.trim().isNotEmpty) got.add((at, name.trim()));
    }
  } else {
    Object? j;
    try {
      j = jsonDecode(text);
    } catch (_) {
      return const [];
    }
    void look(Object? x, int deep) {
      if (deep > 5 || got.isNotEmpty) return;
      if (x is Map) {
        for (final e in x.entries) {
          final k = '${e.key}'.toLowerCase();
          final v = e.value;
          if (v is List &&
              const {
                'chapters', 'toc', 'bookmarks', 'contents', 'index', //
              }.contains(k)) {
            for (final c in v) {
              if (c is! Map) continue;
              final at = [
                for (final n in const [
                  'page', 'start', 'startpage', 'start_page', 'first', //
                  'firstpage', 'first_page', 'from',
                ])
                  for (final y in c.entries)
                    if ('${y.key}'.toLowerCase() == n)
                      int.tryParse('${y.value}'),
              ].nonNulls.firstOrNull;
              if (at == null) continue;
              final no = c['number'] ?? c['chapter'] ?? c['no'];
              final name = c['title'] ?? c['name'] ?? '';
              got.add((
                at,
                no == null || parseChapterName('$name') != null
                    ? '$name'
                    : 'Chapter $no $name'.trim(),
              ));
            }
          }
          look(v, deep + 1);
        }
      } else if (x is List) {
        for (final y in x.take(50)) {
          look(y, deep + 1);
        }
      }
    }

    look(j, 0);
    fromZero = got.any((g) => g.$1 == 0);
  }
  final out = <int, Cut>{};
  for (final (at, name) in got) {
    final p = fromZero ? at : at - 1;
    if (p < 0 || p >= pages) continue;
    final h = headingOf(name);
    final n = h == null ? parseChapterName(name) : null;
    out[p] ??= Cut(
      p,
      number: h?.number ?? n?.number ?? '',
      name: h?.name ?? (n == null ? name : n.name),
      why: CutWhy.list,
      said: name,
    );
  }
  return out.length < 2
      ? const []
      : (out.values.toList()..sort((a, b) => a.page.compareTo(b.page)));
}

/// By the same comic beside it, cut already: chapters one after another that
/// have just as many pages together.
List<Cut> cutsByTwin(int pages, List<Chapter> others) {
  for (var i = 0; i < others.length; i++) {
    var sum = 0;
    for (var k = i; k < others.length && sum < pages; k++) {
      if (others[k].pages == 0) break;
      sum += others[k].pages;
      if (sum != pages || k == i) continue;
      var at = 0;
      return [
        for (final c in others.sublist(i, k + 1))
          () {
            final cut = Cut(
              at,
              number: c.number,
              name: '',
              why: CutWhy.twin,
              said: c.label,
            );
            at += c.pages;
            return cut;
          }(),
      ];
    }
  }
  return const [];
}

/// By the look of the files alone: the same page again and again (who made
/// it), or another size from some page on. Weak: only shown.
List<Cut> cutsByLook(List<ZipEntry> pages, List<(int, int)?> sizes) {
  final out = <int, Cut>{};
  final by = <String, List<int>>{};
  for (final (i, e) in pages.indexed) {
    (by['${e.crc}_${e.size}'] ??= []).add(i);
  }
  for (final l in by.values) {
    if (l.length < 2) continue;
    // Near the beginning it opens chapters, else it closes them.
    final opens = l.first <= 2;
    for (final i in l) {
      final p = opens ? i : i + 1;
      if (p < pages.length) out[p] ??= Cut(p, why: CutWhy.repeat);
    }
    if (opens) out.remove(l.first);
  }
  int? wide(int i) => i < sizes.length ? sizes[i]?.$1 : null;
  var since = 0;
  for (var i = 1; i < pages.length; i++) {
    final a = wide(i - 1), b = wide(i);
    if (a == null || b == null || (a - b).abs() <= a * 0.03) continue;
    // A spread among single pages is no change.
    final stays =
        i + 3 < pages.length &&
        [1, 2, 3].every((k) => ((wide(i + k) ?? 0) - b).abs() <= b * 0.03);
    if (stays && i - since >= 4) {
      out[i] ??= Cut(i, why: CutWhy.size);
    }
    since = i;
  }
  return out.values.toList()..sort((a, b) => a.page.compareTo(b.page));
}

/// Everything found put together: the surer stands, what is told of nearly
/// the same page twice is told once. The first always begins with page 0.
List<Cut> joinCuts(List<List<Cut>> all) {
  final out = <Cut>[];
  final flat = [for (final l in all) ...l]
    ..sort((a, b) => a.why.index.compareTo(b.why.index));
  for (final c in flat) {
    final same = out.where(
      (o) =>
          (o.page - c.page).abs() <= 2 &&
          (o.number.isEmpty || c.number.isEmpty || o.number == c.number),
    );
    if (same.isEmpty) {
      if (c.number.isNotEmpty && out.any((o) => o.number == c.number)) {
        c.on = false;
      }
      out.add(c);
      continue;
    }
    final o = same.first;
    if (o.number.isEmpty) o.number = c.number;
    if (o.name.isEmpty) o.name = c.name;
    // The words may stand on the second page; the files know the first.
    if (o.why == CutWhy.heading && c.why.sure) o.page = c.page;
  }
  out.sort((a, b) => a.page.compareTo(b.page));
  if (out.isEmpty) return out;
  final first = out.firstWhere((c) => c.on, orElse: () => out.first);
  if (first.page > 0) {
    // A cover and a contents page go with the first chapter; more than that
    // before «Глава 2» is chapter 1.
    final no = int.tryParse(first.number);
    if (first.page <= 6 && first.on && no != 2) {
      out.removeWhere((c) => c.page < first.page);
      first.page = 0;
    } else if (out.first.page > 0) {
      out.insert(
        0,
        Cut(0, number: no == 2 ? '1' : '', why: first.why, said: '', on: true),
      );
    } else {
      out.first.on = true;
    }
  }
  return out;
}

/// Equal parts of [each] pages.
List<Cut> cutsEvery(int pages, int each) => [
  for (var i = 0; i < pages; i += each)
    Cut(i, number: '${i ~/ each + 1}', why: CutWhy.hand),
];

/// The chapters [cuts] make, each with a number so that they stand in the
/// order of their pages: what has none gets the one that fits between its
/// neighbours. [made]: the number is such a guess.
List<({int page, int to, String number, String name, bool made})> chaptersBy(
  List<Cut> cuts,
  int pages,
) {
  final on = [
    for (final c in cuts)
      if (c.on && c.page < pages) c,
  ]..sort((a, b) => a.page.compareTo(b.page));
  if (on.isEmpty || on.first.page > 0) {
    on.insert(0, Cut(0, why: CutWhy.hand));
  }
  // Numbers that do not grow would mix the pages up.
  final no = <double?>[];
  var last = double.negativeInfinity;
  for (final c in on) {
    final v = _value(c.number);
    final ok = v != null && v > last;
    no.add(ok ? v : null);
    if (ok) last = v;
  }
  final made = [for (final v in no) v == null];
  for (var i = 0; i < no.length;) {
    if (no[i] != null) {
      i++;
      continue;
    }
    var k = i;
    while (k < no.length && no[k] == null) {
      k++;
    }
    final n = k - i;
    final a = i == 0 ? null : no[i - 1], b = k == no.length ? null : no[k];
    for (var j = 0; j < n; j++) {
      no[i + j] = a == null
          ? (b == null
                ? j + 1.0
                // «Глава 5» is the first said: before it are 3 and 4.
                : b - n >= 1
                ? b.ceilToDouble() - n + j
                : b * (j + 1) / (n + 1))
          : b == null
          ? a.floorToDouble() + 1 + j
          : b - a > n
          ? a.floorToDouble() + 1 + j
          : a + (b - a) * (j + 1) / (n + 1);
    }
    i = k;
  }
  String say(double v) => v == v.roundToDouble()
      ? '${v.round()}'
      : v.toStringAsFixed(2).replaceFirst(RegExp(r'0$'), '');
  return [
    for (final (i, c) in on.indexed)
      (
        page: c.page,
        to: i + 1 < on.length ? on[i + 1].page : pages,
        number: say(no[i]!),
        name: c.name,
        made: made[i],
      ),
  ];
}
