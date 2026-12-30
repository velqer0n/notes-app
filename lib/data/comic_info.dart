/// What a small file lying by the pages says of a comic: `meta.json` and
/// `info.json` of galleries, `details.json` of readers, `ComicInfo.xml`.
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'comic_name.dart';
import 'manga.dart' show titleKey;
import 'page_zip.dart';

class ComicInfo {
  final String title;

  /// Fields of a title as [ComicName.data] gives them, and `tags`.
  final Map<String, dynamic> data;

  /// How many pages there must be, 0 = not said.
  final int pages;

  /// It speaks of these very pages, not of a series with chapters.
  final bool whole;
  const ComicInfo(this.title, this.data, this.pages, {required this.whole});
}

bool isComicInfo(String name) {
  final n = name.split('/').last.toLowerCase();
  return n.endsWith('.json') || n == 'comicinfo.xml';
}

/// Bigger is something else.
const comicInfoMost = 1 << 20;

/// Null = it speaks of no comic. [authors]: those there are already.
ComicInfo? readComicInfo(
  String name,
  Uint8List bytes, {
  Iterable<String> authors = const [],
}) {
  if (bytes.length > comicInfoMost) return null;
  final text = utf8.decode(bytes, allowMalformed: true);
  try {
    return name.toLowerCase().endsWith('.xml')
        ? _xml(text)
        : _json(jsonDecode(text.replaceFirst('\ufeff', '')), authors);
  } catch (_) {
    return null;
  }
}

/// The same out of an archive; the first that says something.
Future<ComicInfo?> comicInfoIn(
  PageZip z, {
  Iterable<String> authors = const [],
}) async {
  var left = 4;
  for (final e in z.entries) {
    if (!isComicInfo(e.name) || e.size > comicInfoMost || e.locked) continue;
    if (left-- == 0) break;
    try {
      final i = readComicInfo(e.name, await z.read(e), authors: authors);
      if (i != null) return i;
    } catch (_) {
      // Spoiled: the pages may still be whole.
    }
  }
  return null;
}

/// What is missing in [to] is taken from [from].
Map<String, dynamic> fillAbout(
  Map<String, dynamic> to,
  Map<String, dynamic> from,
) {
  for (final e in from.entries) {
    final was = to[e.key];
    if (was == null || was == '' || was is List && was.isEmpty) {
      to[e.key] = e.value;
    }
  }
  return to;
}

String _xmlOf(String t, String tag) {
  final m = RegExp('<$tag>([^<]*)</$tag>', caseSensitive: false).firstMatch(t);
  return (m?[1] ?? '')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'")
      .replaceAll('&#39;', "'")
      .replaceAll('&amp;', '&')
      .trim();
}

ComicInfo? _xml(String t) {
  if (!t.contains('<ComicInfo')) return null;
  final writers = _list(_xmlOf(t, 'Writer'));
  final artists = _list(_xmlOf(t, 'Penciller'));
  final d = asCollection(
    _fields(
      author: writers.firstOrNull ?? artists.firstOrNull ?? '',
      artists: {...writers.skip(1), ...artists},
      translators: _list(_xmlOf(t, 'Translator')),
      languages: [_xmlOf(t, 'LanguageISO')],
      tags: [..._list(_xmlOf(t, 'Genre')), ..._list(_xmlOf(t, 'Tags'))],
    ),
    _xmlOf(t, 'Series'),
    circle: writers.isNotEmpty,
  );
  return d.isEmpty
      ? null
      : ComicInfo(
          _xmlOf(t, 'Series'),
          d,
          int.tryParse(_xmlOf(t, 'PageCount')) ?? 0,
          whole: false,
        );
}

/// Words of a value however it is written: a list, a string with commas,
/// `{name: …}`.
List<String> _list(Object? v) => switch (v) {
  null || bool() => const [],
  final List l => [for (final x in l) ..._one(x)],
  final Map m => _one(m),
  _ => [
    for (final x in '$v'.split(RegExp(r'\s*[,;]\s*')))
      if (x.trim().isNotEmpty) x.trim(),
  ],
};
List<String> _one(Object? x) {
  final s = (x is Map ? '${x['name'] ?? x['tag'] ?? ''}' : '$x').trim();
  return s.isEmpty || x == null ? const [] : [s];
}

ComicInfo? _json(Object? j, Iterable<String> authors) {
  if (j is! Map) return null;
  final m = switch (j['gallery_info'] ?? j['manga_info']) {
    final Map x => x,
    _ => j,
  };
  Object? any(List<String> keys) => [
    for (final k in keys)
      if (m[k] case final v? when '$v'.trim().isNotEmpty) v,
  ].firstOrNull;

  // The title: a word, or one for each language.
  var title = '', second = '';
  if (m['title'] case final Map t) {
    String of(String k) => '${t[k] ?? ''}'.trim();
    title = [
      of('english'),
      of('pretty'),
      of('japanese'),
    ].firstWhere((x) => x.isNotEmpty, orElse: () => '');
    if (of('japanese') != title) second = of('japanese');
  } else {
    title = '${m['title'] ?? ''}'.trim();
    second =
        '${any(const ['title_jp', 'title_original', 'original_title', 'title_jpn', 'subtitle']) ?? ''}'
            .trim();
  }

  // Tags with what each of them is: `{type, name}`, «artist:kano», or a list
  // under the name of the kind.
  final by = <String, List<String>>{};
  void put(String kind, Iterable<String> l) {
    final k = kind.toLowerCase().trim();
    (by[k.length > 1 && k.endsWith('s') ? k.substring(0, k.length - 1) : k] ??=
            [])
        .addAll(l);
  }

  switch (m['tags']) {
    case final Map t:
      t.forEach((k, v) => put('$k', _list(v)));
    case final Object t:
      for (final x in t is List ? t : _list(t)) {
        if (x is Map) {
          put('${x['type'] ?? x['namespace'] ?? 'tag'}', _one(x));
          continue;
        }
        final s = '$x'.trim();
        final k = RegExp(r'^([a-z]+):\s*(.+)$').firstMatch(s);
        k == null ? put('tag', _one(s)) : put(k[1]!, [k[2]!]);
      }
  }
  for (final k in const [
    'artist', 'group', 'circle', 'author', 'language', 'parody', //
    'character', 'characters', 'genre', 'genres', 'translator', 'scanlator',
  ]) {
    if (m[k] != null) put(k, _list(m[k]));
  }
  for (final k in const [
    'artist', 'group', 'circle', 'author', 'language', 'translator', //
  ]) {
    if (m['${k}s'] case final List l) {
      put(k, [
        for (final x in l) ...x is Map ? _list(x[k] ?? x['name']) : _list(x),
      ]);
    }
  }
  final galleryLike = [
    'num_pages',
    'gallery_id',
    'gallery_info',
    'manga_info',
    'media_id',
  ].any(j.containsKey);
  if (title.isEmpty || by.isEmpty && !galleryLike) return null;

  final n = comicName(title, authors: authors);
  final n2 = second.isEmpty ? null : comicName(second);
  // «kano» is written «Kano» where the title says it so.
  String cased(String s) {
    // «kano» of the tags is «Kanox5» of the title: a site cuts such names.
    final said = [
      for (final c in [n, ?n2]) ...[c.author, ...c.artists],
    ];
    final low = s.toLowerCase();
    if (low.length > 2 && !said.any((x) => x.toLowerCase() == low)) {
      for (final x in said) {
        if (x.toLowerCase().startsWith(low) &&
            RegExp(r'^[a-z]?\d+$')
                .hasMatch(x.toLowerCase().substring(low.length))) {
          return x;
        }
      }
    }
    if (s != s.toLowerCase()) return s;
    for (final from in ['$title $second', ...authors]) {
      final at = from.toLowerCase().indexOf(s);
      if (at >= 0 && from.length >= at + s.length) {
        final w = from.substring(at, at + s.length);
        if (w != s) return w;
      }
    }
    return s.replaceAllMapped(
      RegExp(r'(^|\s)(\p{L})', unicode: true),
      (m) => '${m[1]}${m[2]!.toUpperCase()}',
    );
  }

  final artists = [for (final x in by['artist'] ?? const []) cased(x)];
  final groups = [
    for (final k in const ['author', 'group', 'circle'])
      for (final x in by[k] ?? const <String>[]) cased(x),
  ];
  final here = {for (final a in authors) a.toLowerCase()};
  final author =
      // The one whose works are here already.
      [
        ...groups,
        ...artists,
      ].where((x) => here.contains(x.toLowerCase())).firstOrNull ??
      groups.firstOrNull ??
      artists.firstOrNull ??
      n.author;
  final others = {...artists.isEmpty ? n.artists : artists, ...groups}
    ..removeWhere((x) => x.toLowerCase() == author.toLowerCase());
  final d = asCollection(
    _fields(
      author: author,
      artists: others,
      translators: {
        ...?by['translator'],
        ...?by['scanlator'],
        ...n.translators,
      },
      languages: [...?by['language'], n.language],
      aliases: [
        n.other,
        if (n2 != null) ...[n2.title, n2.other],
      ].where((x) => titleKey(x) != titleKey(n.title)),
      tags: [
        for (final e in by.entries)
          if (!const {
            'artist', 'group', 'circle', 'author', 'language', 'translator', //
            'scanlator', 'category', 'reclass', 'uploader',
          }.contains(e.key))
            for (final x in e.value)
              if (e.key != 'parody' || x.toLowerCase() != 'original') x,
      ],
    ),
    '$title $second',
    circle: groups.isNotEmpty || n.circle,
  );
  final pages = int.tryParse(
    '${any(const ['num_pages', 'pages', 'count', 'page_count', 'filecount']) ?? ''}',
  );
  return ComicInfo(n.title, d, math.max(0, pages ?? 0), whole: galleryLike);
}

const _codes = {
  'ru': 'Русский', 'en': 'Английский', 'zh': 'Китайский', //
  'ja': 'Японский', 'ko': 'Корейский', 'es': 'Испанский',
  'fr': 'Французский', 'de': 'Немецкий', 'it': 'Итальянский',
  'pt': 'Португальский', 'vi': 'Вьетнамский', 'th': 'Тайский',
};

Map<String, dynamic> _fields({
  required String author,
  required Iterable<String> artists,
  required Iterable<String> translators,
  required Iterable<String> languages,
  required Iterable<String> tags,
  Iterable<String> aliases = const [],
}) {
  List<String> once(Iterable<String> l) {
    final had = <String>{};
    return [
      for (final x in l)
        if (x.trim().isNotEmpty && had.add(x.trim().toLowerCase())) x.trim(),
    ];
  }

  final langs = once([
    for (final l in languages)
      _codes[l.toLowerCase().split('-').first] ?? comicLanguage(l),
  ]);
  return {
    if (author.isNotEmpty) 'author': author,
    if (once(artists) case final l when l.isNotEmpty) 'artists': l,
    if (once(translators) case final l when l.isNotEmpty) 'translators': l,
    if (langs.isNotEmpty) 'langs': langs,
    if (once(aliases) case final l when l.isNotEmpty) 'aliases': l,
    if (once(tags) case final l when l.isNotEmpty) 'tags': l,
  };
}
