import 'title_info.dart';

// ------------------------------------------------------------- helpers

int _int(Object? v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? 0;
String _str(Object? v) => v is String ? v.trim() : '';
String _enc(String s) => Uri.encodeQueryComponent(s.trim());

/// HTML → plain text, paragraphs kept.
String plainHtml(String s) => s
    .replaceAll(
      RegExp(r'<br\s*/?>|</p>|</div>|</li>', caseSensitive: false),
      '\n',
    )
    .replaceAll(RegExp(r'<[^>]+>'), '')
    .replaceAll('&nbsp;', ' ')
    .replaceAll('&quot;', '"')
    .replaceAll('&#39;', "'")
    .replaceAll('&laquo;', '«')
    .replaceAll('&raquo;', '»')
    .replaceAll('&mdash;', '—')
    .replaceAll('&ndash;', '–')
    .replaceAll('&hellip;', '…')
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&amp;', '&')
    .replaceAll(RegExp(r'[ \t]+'), ' ')
    .replaceAll(RegExp(r'\n\s*\n\s*(\n\s*)+'), '\n\n')
    .trim();

// ------------------------------------------------------------- books

String googleBooksUrl(String q) =>
    'https://www.googleapis.com/books/v1/volumes?q=${_enc(q)}'
    '&maxResults=15&printType=books';

/// Books found on Google Books.
List<TitleInfo> parseGoogleBooks(Object? json) {
  final out = <TitleInfo>[];
  if (json is! Map || json['items'] is! List) return out;
  for (final it in json['items'] as List) {
    if (it is! Map || it['volumeInfo'] is! Map) continue;
    final v = it['volumeInfo'] as Map;
    final i = TitleInfo('Google Книги')
      ..ref = _str(it['id'])
      ..title = _str(v['title'])
      ..kind = 'Книга'
      ..author = [for (final a in (v['authors'] as List?) ?? const []) '$a']
          .join(', ')
      ..pages = _int(v['pageCount'])
      ..description = plainHtml(_str(v['description']))
      ..genres = genresFrom([
        for (final c in (v['categories'] as List?) ?? const []) '$c',
      ]);
    final d = _str(v['publishedDate']);
    if (d.length >= 4) i.year = d.substring(0, 4);
    final img = v['imageLinks'];
    if (img is Map) {
      i.poster = _str(img['thumbnail'] ?? img['smallThumbnail'])
          .replaceFirst('http://', 'https://')
          .replaceAll('&edge=curl', '');
    }
    final sub = _str(v['subtitle']);
    i.subtitle = [
      i.author,
      i.year,
      if (i.pages > 0) '${i.pages} стр.',
      if (sub.isNotEmpty) sub,
    ].where((x) => x.isNotEmpty).join(' · ');
    if (i.title.isNotEmpty) out.add(i);
  }
  return out;
}

String openLibraryUrl(String q) =>
    'https://openlibrary.org/search.json?q=${_enc(q)}&limit=15'
    '&fields=key,title,author_name,first_publish_year,'
    'number_of_pages_median,cover_i,subject';

/// Books found on Open Library (when Google says no).
List<TitleInfo> parseOpenLibrary(Object? json) {
  final out = <TitleInfo>[];
  if (json is! Map || json['docs'] is! List) return out;
  for (final d in json['docs'] as List) {
    if (d is! Map) continue;
    final i = TitleInfo('Open Library')
      ..ref = _str(d['key'])
      ..title = _str(d['title'])
      ..kind = 'Книга'
      ..author = [for (final a in (d['author_name'] as List?) ?? const []) '$a']
          .take(3)
          .join(', ')
      ..pages = _int(d['number_of_pages_median'])
      ..genres = genresFrom([
        for (final s in ((d['subject'] as List?) ?? const []).take(20)) '$s',
      ]);
    final y = _int(d['first_publish_year']);
    if (y > 0) i.year = '$y';
    final c = _int(d['cover_i']);
    if (c > 0) i.poster = 'https://covers.openlibrary.org/b/id/$c-L.jpg';
    i.subtitle = [
      i.author,
      i.year,
      if (i.pages > 0) '${i.pages} стр.',
    ].where((x) => x.isNotEmpty).join(' · ');
    if (i.title.isNotEmpty) out.add(i);
  }
  return out;
}

// ------------------------------------------------- Wikipedia + Wikidata

const wikiApi = 'https://ru.wikipedia.org/w/api.php';
const wikidataApi = 'https://www.wikidata.org/w/api.php';

String wikiSearchUrl(String q) =>
    '$wikiApi?action=query&format=json&generator=search'
    '&gsrsearch=${_enc(q)}&gsrlimit=10&prop=description|pageimages|pageprops'
    '&piprop=thumbnail&pithumbsize=200&ppprop=wikibase_item';

/// Pages found on Wikipedia, in its order; [TitleInfo.ref] is the
/// Wikidata id (Q…) when the page has one.
List<TitleInfo> parseWikiSearch(Object? json) {
  final pages = json is Map && json['query'] is Map
      ? (json['query'] as Map)['pages']
      : null;
  if (pages is! Map) return const [];
  final list = [
    for (final p in pages.values)
      if (p is Map) p,
  ]..sort((a, b) => _int(a['index']).compareTo(_int(b['index'])));
  return [
    for (final p in list)
      TitleInfo('Википедия')
        ..title = _str(p['title'])
        ..subtitle = _str(p['description'])
        ..poster = p['thumbnail'] is Map
            ? _str((p['thumbnail'] as Map)['source'])
            : ''
        ..ref = p['pageprops'] is Map
            ? _str((p['pageprops'] as Map)['wikibase_item'])
            : ''
        ..url = 'pageid:${_int(p['pageid'])}',
  ];
}

String wikiPageUrl(int pageId) =>
    '$wikiApi?action=query&format=json&prop=extracts|pageimages'
    '&exintro=1&explaintext=1&piprop=original&pageids=$pageId';

/// The first paragraphs and the big picture of a Wikipedia page into [i].
void parseWikiPage(Object? json, TitleInfo i) {
  final pages = json is Map && json['query'] is Map
      ? (json['query'] as Map)['pages']
      : null;
  if (pages is! Map || pages.isEmpty) return;
  final p = pages.values.first;
  if (p is! Map) return;
  i.description = _str(p['extract']);
  final o = p['original'];
  if (o is Map && _str(o['source']).isNotEmpty) i.poster = _str(o['source']);
}

String wikidataClaimsUrl(String q) =>
    '$wikidataApi?action=wbgetentities&format=json&props=claims&ids=$q';

String wikidataLabelsUrl(Iterable<String> ids) =>
    '$wikidataApi?action=wbgetentities&format=json&props=labels'
    '&languages=ru|en&ids=${ids.join('|')}';

/// What a Wikidata item says, by property; ids of other items still to be
/// named ([needLabels]).
class WikiClaims {
  final List<String> instanceOf;
  final List<String> directors;
  final List<String> cast;
  final List<String> countries;
  final List<String> genres;
  final String date;
  final int minutes;
  final int episodes;
  const WikiClaims({
    this.instanceOf = const [],
    this.directors = const [],
    this.cast = const [],
    this.countries = const [],
    this.genres = const [],
    this.date = '',
    this.minutes = 0,
    this.episodes = 0,
  });

  Set<String> get needLabels => {
    ...directors,
    ...cast,
    ...countries,
    ...genres,
  };
}

WikiClaims parseWikidataClaims(Object? json, String q) {
  final e = json is Map && json['entities'] is Map
      ? (json['entities'] as Map)[q]
      : null;
  final claims = e is Map ? e['claims'] : null;
  if (claims is! Map) return const WikiClaims();
  List<Object?> values(String p) => [
    for (final c in (claims[p] as List?) ?? const [])
      if (c is Map && c['mainsnak'] is Map)
        ((c['mainsnak'] as Map)['datavalue'] as Map?)?['value'],
  ];
  List<String> ids(String p, [int max = 99]) => [
    for (final v in values(p))
      if (v is Map && v['id'] is String) v['id'] as String,
  ].take(max).toList();
  final date = values('P577').whereType<Map>().map((v) => _str(v['time']));
  final dur = values('P2047').whereType<Map>().firstOrNull;
  var minutes = 0;
  if (dur != null) {
    final amount =
        double.tryParse(_str(dur['amount']).replaceAll('+', '')) ?? 0;
    // Minutes (Q7727) or hours (Q25235).
    minutes = '${dur['unit']}'.endsWith('Q25235')
        ? (amount * 60).round()
        : amount.round();
  }
  final eps = values('P1113').whereType<Map>().firstOrNull;
  return WikiClaims(
    instanceOf: ids('P31'),
    directors: ids('P57', 3),
    cast: ids('P161', 8),
    countries: ids('P495', 2),
    genres: ids('P136', 6),
    date: date.isEmpty ? '' : date.first,
    minutes: minutes,
    episodes: eps == null
        ? 0
        : (double.tryParse(_str(eps['amount']).replaceAll('+', '')) ?? 0)
              .round(),
  );
}

Map<String, String> parseWikidataLabels(Object? json) {
  final out = <String, String>{};
  final es = json is Map ? json['entities'] : null;
  if (es is! Map) return out;
  for (final e in es.entries) {
    final labels = e.value is Map ? (e.value as Map)['labels'] : null;
    if (labels is! Map) continue;
    final l = labels['ru'] ?? labels['en'];
    if (l is Map && _str(l['value']).isNotEmpty) {
      out['${e.key}'] = _str(l['value']);
    }
  }
  return out;
}

const _seriesItems = {
  'Q5398426', // телесериал
  'Q581714', // мультсериал
  'Q1259759', // мини-сериал
  'Q63952888', // аниме-сериал
  'Q117467246', // дорама
};
const _animatedItems = {'Q202866', 'Q581714'};
const _dramaCountries = {'Корея', 'Китай', 'Япония', 'Тайвань', 'Таиланд'};

String _country(String label) {
  final l = label.toLowerCase();
  if (l.contains('коре')) return 'Корея';
  if (l.contains('кита') || l.contains('кнр')) return 'Китай';
  if (l.contains('япон')) return 'Япония';
  if (l.contains('тайван')) return 'Тайвань';
  if (l.contains('таиланд')) return 'Таиланд';
  if (l.contains('соединённые штаты') || l == 'сша') return 'США';
  if (l.contains('великобритан')) return 'Великобритания';
  if (l.contains('росси')) return 'Россия';
  if (l.contains('франц')) return 'Франция';
  return label;
}

/// The claims, named with [labels], into [i]: kind, year, director, cast…
void putWikiClaims(TitleInfo i, WikiClaims c, Map<String, String> labels) {
  String name(String id) => labels[id] ?? '';
  i.director = c.directors.map(name).where((x) => x.isNotEmpty).join(', ');
  i.cast = c.cast.map(name).where((x) => x.isNotEmpty).toList();
  final countries = c.countries.map(name).where((x) => x.isNotEmpty).toList();
  i.country = countries.isEmpty ? '' : _country(countries.first);
  i.genres = genresFrom(c.genres.map(name));
  final y = RegExp(r'(\d{4})').firstMatch(c.date);
  if (y != null) i.year = y.group(1)!;
  i.minutes = c.minutes;
  i.episodes = c.episodes;
  final series = c.instanceOf.any(_seriesItems.contains);
  final animated = c.instanceOf.any(_animatedItems.contains);
  i.kind = animated
      ? 'Мультфильм'
      : series
      ? (_dramaCountries.contains(i.country) ? 'Дорама' : 'Сериал')
      : 'Фильм';
  if (series) i.minutes = 0;
}

// ----------------------------------------------------- fanfics by link

/// A fanfic's page (Фикбук, AO3 or any with Open Graph tags) read into a
/// title: name, summary, picture, and what the page lists — fandom,
/// pairing, rating, direction, size, state, tags, parts.
TitleInfo parseFicPage(String html, String url) {
  final host = Uri.tryParse(url)?.host ?? '';
  final i = TitleInfo(
    host.contains('ficbook')
        ? 'Фикбук'
        : host.contains('archiveofourown')
        ? 'AO3'
        : host,
  )..kind = 'Фанфик';
  i.url = url;
  String meta(String prop) {
    final m = RegExp(
      '<meta[^>]+(?:property|name)=["\']$prop["\'][^>]*content=["\']([^"\']*)',
      caseSensitive: false,
    ).firstMatch(html);
    final m2 = RegExp(
      '<meta[^>]+content=["\']([^"\']*)["\'][^>]*(?:property|name)=["\']$prop["\']',
      caseSensitive: false,
    ).firstMatch(html);
    return plainHtml((m ?? m2)?.group(1) ?? '');
  }

  i.title = meta('og:title');
  if (i.title.isEmpty) {
    final t = RegExp(
      r'<title>([^<]*)</title>',
      caseSensitive: false,
    ).firstMatch(html);
    i.title = plainHtml(t?.group(1) ?? '').split(RegExp(r'\s[|—–-]\s')).first;
  }
  i.description = meta('og:description');
  if (i.description.isEmpty) i.description = meta('description');
  i.poster = meta('og:image');

  final text = plainHtml(html).replaceAll('\n', ' ');
  const labels = [
    'Направленность',
    'Автор',
    'Соавторы',
    'Бета',
    'Гамма',
    'Фэндом',
    'Фандом',
    'Пэйринг и персонажи',
    'Пейринг и персонажи',
    'Рейтинг',
    'Размер',
    'Статус',
    'Метки',
    'Описание',
    'Примечания',
    'Посвящение',
    'Публикация на других ресурсах',
    // AO3
    'Rating',
    'Archive Warning',
    'Category',
    'Fandom',
    'Fandoms',
    'Relationship',
    'Relationships',
    'Characters',
    'Additional Tags',
    'Language',
    'Stats',
    'Published',
    'Updated',
    'Completed',
    'Words',
    'Chapters',
    'Comments',
    'Kudos',
    'Bookmarks',
    'Hits',
    'Summary',
    'Notes',
  ];
  final labelRe = labels.map(RegExp.escape).join('|');
  String field(List<String> names) {
    for (final n in names) {
      final m = RegExp(
        '${RegExp.escape(n)}\\s*:\\s*(.*?)(?=\\s(?:$labelRe)\\s*:|\$)',
      ).firstMatch(text);
      if (m != null) return m.group(1)!.trim();
    }
    return '';
  }

  List<String> list(String s) => [
    for (final x in s.split(RegExp(r',\s*')))
      if (x.trim().isNotEmpty && x.trim().length < 60) x.trim(),
  ];

  i.author = list(field(['Автор'])).take(2).join(', ');
  i.fandom =
      list(field(['Фэндом', 'Фандом', 'Fandom', 'Fandoms'])).firstOrNull
          ?.replaceAll(RegExp(r'\s*\(.*$'), '') ??
      '';
  i.pairing = list(
    field([
      'Пэйринг и персонажи',
      'Пейринг и персонажи',
      'Relationship',
      'Relationships',
    ]),
  ).take(8).toList();
  if (i.pairing.isEmpty) {
    i.pairing = list(field(['Characters'])).take(8).toList();
  }
  i.tropes = list(field(['Метки', 'Additional Tags'])).take(12).toList();

  final rating = field(['Рейтинг', 'Rating']);
  i.ficRating = switch (rating.toLowerCase()) {
    final r when r.startsWith('nc-21') => 'NC-21',
    final r when r.startsWith('nc-17') || r.startsWith('explicit') => 'NC-17',
    final r when r.startsWith('pg-13') || r.startsWith('teen') => 'PG-13',
    final r when r.startsWith('r') || r.startsWith('mature') => 'R',
    final r when r.startsWith('g') => 'G',
    _ => '',
  };
  final focus = field(['Направленность', 'Category']).toLowerCase();
  i.focus = focus.isEmpty
      ? ''
      : focus.contains('смешан') || focus.contains('multi')
      ? 'Смешанная'
      : focus.contains('фемслэш') || focus.contains('f/f')
      ? 'Фемслэш'
      : focus.contains('слэш') || focus.contains('m/m')
      ? 'Слэш'
      : focus.contains('гет') || focus.contains('f/m')
      ? 'Гет'
      : focus.contains('джен') || focus.contains('gen')
      ? 'Джен'
      : '';
  final size = field(['Размер']);
  final sl = size.toLowerCase();
  i.ficSize = sl.startsWith('драббл')
      ? 'Драббл'
      : sl.startsWith('мини')
      ? 'Мини'
      : sl.startsWith('миди')
      ? 'Миди'
      : sl.startsWith('макси')
      ? 'Макси'
      : '';
  final pages = RegExp(r'(\d+)\s*страниц').firstMatch(size);
  if (pages != null) i.pages = int.parse(pages.group(1)!);
  final parts = RegExp(r'(\d+)\s*част').firstMatch(size);
  if (parts != null) i.episodes = int.parse(parts.group(1)!);
  final ch = RegExp(r'(\d+)\s*/\s*(\d+|\?)').firstMatch(field(['Chapters']));
  if (ch != null) {
    i.episodes = int.parse(ch.group(1)!);
    i.ficState = ch.group(2) == ch.group(1) ? 'Завершён' : 'В процессе';
  }
  final state = field(['Статус']).toLowerCase();
  if (state.startsWith('заверш')) i.ficState = 'Завершён';
  if (state.startsWith('в процессе')) i.ficState = 'В процессе';
  if (state.startsWith('заморож')) i.ficState = 'Заморожен';
  if (i.ficSize.isEmpty) {
    final words = _int(field(['Words']).replaceAll(RegExp(r'[,\s]'), ''));
    if (words > 0) {
      i.ficSize = words < 1000
          ? 'Драббл'
          : words < 20000
          ? 'Мини'
          : words < 70000
          ? 'Миди'
          : 'Макси';
    }
  }
  final d = RegExp(r'(?:Published|Публикация)[^\d]{0,5}(\d{4})')
      .firstMatch(text);
  if (d != null) i.year = d.group(1)!;
  i.subtitle = [
    i.fandom,
    i.ficRating,
    i.focus,
    i.ficSize,
  ].where((x) => x.isNotEmpty).join(' · ');
  return i;
}
