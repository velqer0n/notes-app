/// The name of a comic's file taken apart: «[Circle (artist)] Title - Other
/// title [English] [Who translated]». What is not understood stays in the
/// title, nothing is lost.
library;

import 'manga.dart' show titleKey;

/// The author of a book of stories by different people; they themselves are
/// its artists.
const manyAuthors = 'Сборник';

final _various = RegExp(
  r'^(?:various|various artists|various authors|anthology|v\.?a\.?|'
  r'アンソロジー|разные авторы|разные|сборник)$',
  caseSensitive: false,
);
final _collection = RegExp(
  r'\banthology\b|アンソロジー|антологи|сборник',
  caseSensitive: false,
);

/// [about] of a comic, with [manyAuthors] when it is such a book: it says so
/// and names several, or three and more made it and no [circle] is named.
Map<String, dynamic> asCollection(
  Map<String, dynamic> about,
  String title, {
  required bool circle,
}) {
  final author = '${about['author'] ?? ''}'.trim();
  final had = <String>{};
  final all = [
    for (final x in [author, ...(about['artists'] as List?) ?? const []])
      if ('$x'.trim() case final s when s.isNotEmpty) s,
  ];
  final people = [
    for (final x in all)
      if (!_various.hasMatch(x) && had.add(x.toLowerCase())) x,
  ];
  final says =
      _collection.hasMatch(title) ||
      ((about['tags'] as List?) ?? const []).any(
        (t) => _collection.hasMatch('$t'),
      );
  if (!all.any(_various.hasMatch) &&
      !(says && people.length > 1) &&
      !(!circle && people.length > 2)) {
    return about;
  }
  return {
    ...about,
    'author': manyAuthors,
    if (people.isNotEmpty) 'artists': people,
  }..removeWhere((k, _) => k == 'artists' && people.isEmpty);
}

class ComicName {
  final String title;

  /// The same title in another language.
  final String other;
  final String author;
  final List<String> artists;
  final String language;
  final List<String> translators;

  /// [author] is a circle, not one of those who drew it.
  final bool circle;
  const ComicName({
    required this.title,
    this.other = '',
    this.author = '',
    this.artists = const [],
    this.language = '',
    this.translators = const [],
    this.circle = false,
  });

  /// More than a bare title: such a name is of a whole comic.
  bool get tells =>
      author.isNotEmpty || artists.isNotEmpty || language.isNotEmpty;

  /// As the fields of a title keep it.
  Map<String, dynamic> get data => asCollection(
    {
      if (author.isNotEmpty) 'author': author,
      if (artists.isNotEmpty) 'artists': artists,
      if (translators.isNotEmpty) 'translators': translators,
      if (language.isNotEmpty) 'langs': [language],
      if (other.isNotEmpty) 'aliases': [other],
    },
    '$title $other',
    circle: circle,
  );
}

const comicLanguages = {
  'Русский': ['russian', 'rus', 'ru', 'русский', 'рус'],
  'Английский': ['english', 'eng', 'en', 'английский'],
  'Китайский': ['chinese', 'chi', 'cn', 'zh', '中国翻訳', '中文', 'китайский'],
  'Японский': ['japanese', 'jap', 'jpn', 'jp', '日本語', 'японский'],
  'Корейский': ['korean', 'kor', 'kr', '한국어', 'корейский'],
  'Испанский': ['spanish', 'esp', 'español', 'испанский'],
  'Французский': ['french', 'français', 'французский'],
  'Немецкий': ['german', 'deutsch', 'немецкий'],
  'Итальянский': ['italian', 'итальянский'],
  'Португальский': ['portuguese', 'pt-br', 'португальский'],
  'Вьетнамский': ['vietnamese', 'вьетнамский'],
  'Тайский': ['thai', 'тайский'],
  'Без слов': ['textless', 'speechless', 'text cleaned', 'без слов'],
};

/// One of [comicLanguages], '' = it is no language.
String comicLanguage(String s) {
  final w = s.trim().toLowerCase();
  for (final e in comicLanguages.entries) {
    if (e.value.contains(w)) return e.key;
  }
  return '';
}

/// Says how the file was made, not who translated it.
final _made = RegExp(
  r'^(?:digital|decensored|uncensored|censored|colou?ri[sz]ed|full colou?r|'
  r'complete|ongoing|incomplete|sample|hd|hq|dl版|無修正|без цензуры|цвет\S*|'
  r'полностью|v?\d[\d\s.,\-–xх×p]*)$',
  caseSensitive: false,
);

final _event = RegExp(r'^\(([^()]+)\)\s*(?=[\[(])');
final _front = RegExp(r'^\[([^\[\]]+)\]\s*(?=\S)');
final _bareFront = RegExp(
  r'^([^()\[\]]{2,60}?)\s*\(([^()\[\]]{2,60})\)\s+(?=\S)',
);
final _tail = RegExp(r'\s*\[([^\[\]]+)\]$');
final _circle = RegExp(r'^(.+?)\s*\(([^()]+)\)$');

List<String> _people(String s) => [
  for (final x in s.split(RegExp(r'\s*[,、&]\s*')))
    if (x.trim().isNotEmpty) x.trim(),
];

/// [file] without its ending; [authors]: those there are already, «Leveen
/// collection» begins with one of them.
/// What a gallery puts in front of the name: «site-426570 - [Author] …».
/// Its number is of the whole work, so the rest is no chapter of anything:
/// «Sketches 55», «Shore 1-4» are the titles.
final _gallery = RegExp(
  r'^(?:[a-z][a-z\d.]{2,24}[-\s])?\d{4,9}\s*[-–—]\s*(?=\[|\([^)]*\)\s*\[)',
  caseSensitive: false,
);
bool isGalleryName(String file) =>
    _gallery.hasMatch(file.replaceAll('_', ' ').trim());

ComicName comicName(String file, {Iterable<String> authors = const []}) {
  var s = file
      .replaceAll('_', ' ')
      // The wide ones of a Chinese or a Japanese keyboard.
      .replaceAll(RegExp('[［【]'), '[')
      .replaceAll(RegExp('[］】]'), ']')
      .replaceAll('（', '(')
      .replaceAll('）', ')')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim()
      .replaceFirst(_gallery, '');
  // A copy the phone made: «… (1)».
  s = s.replaceFirst(RegExp(r'(?<=\S)\s*\(\d\)$'), '');
  final kept = <String>[];
  if (_event.firstMatch(s) case final m?) {
    kept.add('(${m[1]})');
    s = s.substring(m.end);
  }
  var language = '';
  final tails = <String>[];
  for (var m = _tail.firstMatch(s); m != null; m = _tail.firstMatch(s)) {
    // The whole name in brackets.
    if (m.start == 0) break;
    tails.insert(0, m[1]!.trim());
    s = s.substring(0, m.start);
  }
  final who = <String>[];
  for (final t in tails) {
    final l = comicLanguage(t);
    if (l.isNotEmpty && language.isEmpty) {
      language = l;
    } else if (_made.hasMatch(t)) {
      kept.add('[$t]');
    } else {
      who.add(t);
    }
  }
  if (language.isEmpty) {
    // Nothing says that these translated it.
    kept.addAll([for (final t in who) '[$t]']);
    who.clear();
  }

  var author = '';
  var artists = <String>[];
  var circle = false;
  if (_front.firstMatch(s) case final m?) {
    if (_circle.firstMatch(m[1]!) case final c?) {
      author = c[1]!.trim();
      artists = _people(c[2]!);
      circle = true;
    } else if (RegExp(r'^\((.+)\)$').firstMatch(m[1]!.trim()) case final c?) {
      // «[(kano, tori)]»: several, without a circle.
      final l = _people(c[1]!);
      author = l.firstOrNull ?? '';
      artists = l.skip(1).toList();
    } else {
      author = m[1]!.trim();
    }
    s = s.substring(m.end);
  } else if (language.isNotEmpty) {
    final m = _bareFront.firstMatch(s);
    if (m != null && !_made.hasMatch(m[2]!) && comicLanguage(m[2]!).isEmpty) {
      author = m[1]!.trim();
      artists = _people(m[2]!);
      circle = true;
      s = s.substring(m.end);
    }
  }
  if (author.isEmpty) {
    final low = s.toLowerCase();
    final known = [
      for (final a in authors)
        if (a.trim().length > 2 && a.trim() != manyAuthors) a.trim(),
    ]..sort((a, b) => b.length.compareTo(a.length));
    for (final a in known) {
      if (!low.startsWith(a.toLowerCase())) continue;
      final rest = s.substring(a.length);
      final m = RegExp(r'^[\s\-–—:]+(?=[^\s\-–—:])').firstMatch(rest);
      if (m == null) continue;
      author = a;
      s = rest.substring(m.end);
      break;
    }
  }

  var other = '';
  final two = s.contains(' | ')
      ? s.split(' | ')
      : language.isNotEmpty
      ? s.split(RegExp(r'\s+[-–—]\s+'))
      : const <String>[];
  if (two.length == 2 && two.every((x) => titleKey(x).length > 2)) {
    s = two.first.trim();
    other = two.last.trim();
  }
  final title = [s.trim(), ...kept].where((x) => x.isNotEmpty).join(' ');
  return ComicName(
    title: title,
    other: other,
    author: author,
    artists: artists,
    language: language,
    translators: who,
    circle: circle,
  );
}

/// Whether two are, by all signs, one comic in two languages.
bool sameInOtherWords(
  Map<String, dynamic> a,
  int pagesA,
  Map<String, dynamic> b,
  int pagesB,
) {
  String of(Object? v) => titleKey(v is List ? v.join() : '${v ?? ''}');
  final la = of(a['langs']), lb = of(b['langs']);
  return la.isNotEmpty &&
      lb.isNotEmpty &&
      la != lb &&
      of(a['author']).isNotEmpty &&
      of(a['author']) == of(b['author']) &&
      // Not one author, only one word for many.
      a['author'] != manyAuthors &&
      pagesA > 0 &&
      // A page of thanks more or less.
      (pagesA - pagesB).abs() <= 2;
}
