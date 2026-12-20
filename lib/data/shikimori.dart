/// Autofill from Shikimori: its public API, no account.
/// Only what is typed into the search goes out; nothing from the notebook.
library;

import 'dart:math' as math;

/// The addresses Shikimori answers on: a domain gets blocked now and then,
/// so the others are tried and the one that answered is used next.
/// shikimori.io first: Shikimori moved there, .one sends on to it. .me is
/// left out: it hangs for 20 s and fails, which made every failed picture
/// cost minutes.
const shikiMirrors = ['https://shikimori.io', 'https://shikimori.one'];

/// The address in use: the last one that answered.
String shikiBase = shikiMirrors.first;

/// [url] on another of Shikimori's addresses (as is when it is not one).
String shikiOn(String url, String base) {
  for (final m in shikiMirrors) {
    if (url.startsWith(m)) return base + url.substring(m.length);
  }
  return url;
}

/// The addresses to try for [url], the one in use first; just [url] when
/// it is not Shikimori's.
List<String> shikiTries(String url) {
  if (!shikiMirrors.any(url.startsWith)) return [url];
  return [
    for (final b in [shikiBase, ...shikiMirrors.where((m) => m != shikiBase)])
      shikiOn(url, b),
  ];
}

String shikiSearchUrl(String query, {bool manga = false}) =>
    '$shikiBase/api/${manga ? 'mangas' : 'animes'}'
    '?search=${Uri.encodeQueryComponent(query.trim())}&limit=30'
    // Shikimori hides 18+ titles from the API unless asked: a search for
    // one then finds some other, loosely similar title instead.
    '&censored=false';

/// What to look for on Shikimori without a name: genres in or out, kind,
/// years, status, a lowest score and the order of the results.
class ShikiFilter {
  final Set<int> genres;
  final Set<int> notGenres;
  final Set<String> kinds;
  final int from;
  final int to;
  final String status;
  final int score;
  final String order;
  const ShikiFilter({
    this.genres = const {},
    this.notGenres = const {},
    this.kinds = const {},
    this.from = 0,
    this.to = 0,
    this.status = '',
    this.score = 0,
    this.order = 'popularity',
  });

  /// Anything besides the order chosen.
  int get count =>
      genres.length +
      notGenres.length +
      kinds.length +
      (from > 0 || to > 0 ? 1 : 0) +
      (status.isEmpty ? 0 : 1) +
      (score > 0 ? 1 : 0);
  bool get active => count > 0;

  ShikiFilter copyWith({
    Set<int>? genres,
    Set<int>? notGenres,
    Set<String>? kinds,
    int? from,
    int? to,
    String? status,
    int? score,
    String? order,
  }) => ShikiFilter(
    genres: genres ?? this.genres,
    notGenres: notGenres ?? this.notGenres,
    kinds: kinds ?? this.kinds,
    from: from ?? this.from,
    to: to ?? this.to,
    status: status ?? this.status,
    score: score ?? this.score,
    order: order ?? this.order,
  );

  /// The query part of the address ("&genre=4,!22&kind=tv…").
  String get query {
    final g = [...genres.map((x) => '$x'), ...notGenres.map((x) => '!$x')];
    final years = from > 0 || to > 0
        ? from > 0 && to > 0
              ? from == to
                    ? '$from'
                    : '${math.min(from, to)}_${math.max(from, to)}'
              : from > 0
              ? '${from}_${DateTime.now().year + 5}'
              : '1917_$to'
        : '';
    return [
      if (g.isNotEmpty) 'genre=${g.join(',')}',
      if (kinds.isNotEmpty) 'kind=${kinds.join(',')}',
      if (years.isNotEmpty) 'season=$years',
      if (status.isNotEmpty) 'status=$status',
      if (score > 0) 'score=$score',
      'order=$order',
    ].map((e) => '&$e').join();
  }
}

/// Search by name, by [f], or both; [page] from 1.
String shikiFindUrl(
  String query,
  ShikiFilter f, {
  bool manga = false,
  int page = 1,
}) =>
    // A plain search by name stays the address it always was.
    !f.active && page == 1 && f.order == 'popularity' && query.trim().isNotEmpty
    ? shikiSearchUrl(query, manga: manga)
    : '$shikiBase/api/${manga ? 'mangas' : 'animes'}?limit=30&page=$page'
          '${query.trim().isEmpty ? '' : '&search=${Uri.encodeQueryComponent(query.trim())}'}'
          '${f.query}&censored=false';

/// Shikimori genres (ids differ for anime and manga), by Russian name.
const shikiAnimeGenres = {
  5: 'Безумие',
  17: 'Боевые искусства',
  32: 'Вампиры',
  38: 'Военное',
  35: 'Гарем',
  543: 'Гурман',
  6: 'Демоны',
  7: 'Детектив',
  15: 'Детское',
  43: 'Дзёсей',
  8: 'Драма',
  11: 'Игры',
  13: 'Исторический',
  4: 'Комедия',
  29: 'Космос',
  16: 'Магия',
  3: 'Машины',
  18: 'Меха',
  19: 'Музыка',
  20: 'Пародия',
  36: 'Повседневность',
  39: 'Полиция',
  2: 'Приключения',
  40: 'Психологическое',
  541: 'Работа',
  22: 'Романтика',
  21: 'Самураи',
  37: 'Сверхъестественное',
  30: 'Спорт',
  31: 'Супер сила',
  42: 'Сэйнэн',
  25: 'Сёдзё',
  26: 'Сёдзё-ай',
  27: 'Сёнен',
  28: 'Сёнен-ай',
  41: 'Триллер',
  14: 'Ужасы',
  24: 'Фантастика',
  10: 'Фэнтези',
  12: 'Хентай',
  23: 'Школа',
  1: 'Экшен',
  539: 'Эротика',
  9: 'Этти',
  34: 'Юри',
  33: 'Яой',
};
const shikiMangaGenres = {
  90: 'Безумие',
  66: 'Боевые искусства',
  64: 'Вампиры',
  70: 'Военное',
  71: 'Гарем',
  544: 'Гурман',
  72: 'Демоны',
  46: 'Детектив',
  77: 'Детское',
  87: 'Дзёсей',
  61: 'Додзинси',
  50: 'Драма',
  79: 'Игры',
  69: 'Исторический',
  49: 'Комедия',
  85: 'Космос',
  58: 'Магия',
  84: 'Машины',
  83: 'Меха',
  78: 'Музыка',
  86: 'Пародия',
  54: 'Повседневность',
  89: 'Полиция',
  68: 'Приключения',
  67: 'Психологическое',
  542: 'Работа',
  62: 'Романтика',
  88: 'Самураи',
  48: 'Сверхъестественное',
  74: 'Смена пола',
  76: 'Спорт',
  82: 'Супер сила',
  52: 'Сэйнэн',
  63: 'Сёдзё',
  73: 'Сёдзё-ай',
  47: 'Сёнен',
  55: 'Сёнен-ай',
  81: 'Триллер',
  80: 'Ужасы',
  53: 'Фантастика',
  57: 'Фэнтези',
  59: 'Хентай',
  60: 'Школа',
  56: 'Экшен',
  540: 'Эротика',
  51: 'Этти',
  75: 'Юри',
  65: 'Яой',
};
const shikiAnimeKinds = {
  'tv': 'Сериал',
  'movie': 'Фильм',
  'ova': 'OVA',
  'ona': 'ONA',
  'special': 'Спешл',
};
const shikiMangaKinds = {
  'manga': 'Манга',
  'manhwa': 'Манхва',
  'manhua': 'Маньхуа',
  'light_novel': 'Ранобэ',
  'one_shot': 'Ваншот',
};
const shikiStatuses = {
  'released': 'Вышло',
  'ongoing': 'Выходит',
  'anons': 'Анонс',
};
const shikiOrders = {
  'popularity': 'Популярное',
  'ranked': 'По оценке',
  'aired_on': 'Новые',
};

String shikiItemUrl(ShikiRef r) => '$shikiBase/api/${r.path}/${r.id}';
String shikiRolesUrl(ShikiRef r) => '${shikiItemUrl(r)}/roles';
String shikiFranchiseUrl(ShikiRef r) => '${shikiItemUrl(r)}/franchise';

/// Several anime at once (episodes, status — the franchise has neither).
String shikiAnimesUrl(Iterable<int> ids) =>
    '$shikiBase/api/animes?ids=${ids.join(',')}&limit=50';

/// Anime or manga number on Shikimori.
class ShikiRef {
  final int id;
  final bool manga;
  const ShikiRef(this.id, {this.manga = false});
  String get path => manga ? 'mangas' : 'animes';

  /// Kept in a note as "a37999" / "m12345".
  String get key => '${manga ? 'm' : 'a'}$id';
  static ShikiRef? parse(Object? s) {
    if (s is! String || s.length < 2) return null;
    final id = int.tryParse(s.substring(1));
    if (id == null) return null;
    return switch (s[0]) {
      'a' => ShikiRef(id),
      'm' => ShikiRef(id, manga: true),
      _ => null,
    };
  }

  @override
  bool operator ==(Object other) =>
      other is ShikiRef && other.id == id && other.manga == manga;
  @override
  int get hashCode => Object.hash(id, manga);
}

String? _abs(Object? path) {
  if (path is! String || path.isEmpty || path.contains('missing')) return null;
  return path.startsWith('http') ? path : '$shikiBase$path';
}

/// A smaller copy of a Shikimori picture for a small box: lists and dialogs
/// stay light. Some providers stall every connection to the site after about
/// 16 KB, so a full-size poster (30–70 KB) came only after minutes of retries
/// while the small ones (5–10 KB) come whole at once.
String? shikiSized(String? url, {String size = 'x96'}) {
  if (url == null || !url.contains('/system/')) return url;
  return url.replaceFirst('/original/', '/$size/');
}

int _int(Object? v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? 0;

String _str(Object? v) => v is String ? v.trim() : '';

/// One found title (search results, franchise entries).
class ShikiItem {
  final ShikiRef ref;
  final String name;
  final String russian;
  final String kind; // tv, movie, ova, manga, light_novel…
  final int year;
  final int episodes;
  final int volumes;
  final int chapters;
  final String? image;
  final String status; // anons, ongoing, released

  /// The first day it aired or airs (yyyy-MM-dd), if Shikimori knows it.
  final String airedOn;

  /// Shikimori's score (0 = none yet).
  final double score;

  const ShikiItem({
    required this.ref,
    required this.name,
    this.russian = '',
    this.kind = '',
    this.year = 0,
    this.episodes = 0,
    this.volumes = 0,
    this.chapters = 0,
    this.image,
    this.status = '',
    this.airedOn = '',
    this.score = 0,
  });

  String get title => russian.isNotEmpty ? russian : name;

  bool get announced => status == 'anons';
  bool get ongoing => status == 'ongoing';

  /// This franchise entry with what the full anime record knows.
  ShikiItem withInfo(ShikiItem i) => ShikiItem(
    ref: ref,
    name: name.isNotEmpty ? name : i.name,
    russian: i.russian.isNotEmpty ? i.russian : russian,
    kind: i.kind.isNotEmpty ? i.kind : kind,
    year: i.year > 0 ? i.year : year,
    episodes: i.episodes,
    volumes: i.volumes,
    chapters: i.chapters,
    image: i.image ?? image,
    status: i.status,
    airedOn: i.airedOn.isNotEmpty ? i.airedOn : airedOn,
  );

  /// How many episodes / chapters there are (aired so far for ongoing).
  int get count => ref.manga ? chapters : episodes;

  static ShikiItem? fromJson(Object? j, {bool manga = false}) {
    if (j is! Map) return null;
    final id = _int(j['id']);
    if (id == 0) return null;
    final aired = _str(j['aired_on']);
    final eps = _int(j['episodes']);
    final epsAired = _int(j['episodes_aired']);
    final img = j['image'];
    return ShikiItem(
      ref: ShikiRef(id, manga: manga),
      name: _str(j['name']),
      russian: _str(j['russian']),
      kind: _str(j['kind']),
      year: aired.length >= 4 ? int.tryParse(aired.substring(0, 4)) ?? 0 : 0,
      episodes: eps > 0 ? eps : epsAired,
      volumes: _int(j['volumes']),
      chapters: _int(j['chapters']),
      image: img is Map ? _abs(img['original'] ?? img['preview']) : null,
      status: _str(j['status']),
      airedOn: aired.length == 10 ? aired : '',
      score: double.tryParse('${j['score']}') ?? 0,
    );
  }
}

List<ShikiItem> parseShikiList(Object? json, {bool manga = false}) => [
  if (json is List)
    for (final j in json) ?ShikiItem.fromJson(j, manga: manga),
];

/// The title kind in the notebook for a Shikimori kind.
String shikiTitleKind(ShikiItem i) {
  if (!i.ref.manga) return i.kind == 'movie' ? 'Фильм' : 'Аниме';
  return switch (i.kind) {
    'manhwa' || 'manhua' => 'Манхва',
    'light_novel' || 'novel' => 'Ранобэ',
    _ => 'Манга',
  };
}

/// Seasons, films and TV specials that continue the story — checked by
/// default; OVA, specials, ads and announcements only when asked.
bool shikiMainPart(ShikiItem f) =>
    const {'tv', 'movie', 'tv_special'}.contains(f.kind) &&
    !f.announced &&
    !shikiRecap(f);

/// "12 эп.", "выходит", "анонс" — empty when nothing is known.
String shikiEpisodesLabel(ShikiItem f) {
  if (f.announced) return 'анонс';
  if (f.ongoing) {
    return f.episodes > 0 ? 'выходит, ${f.episodes} эп.' : 'выходит';
  }
  if (f.episodes > 0) return '${f.episodes} эп.';
  return '';
}

/// TV entries that are one season split in cours (Bleach: «Тысячелетняя
/// кровавая война», «… — Разлад», «… — Конфликт»): id → (season name,
/// the part's own name, '' for the first one).
Map<int, ({String season, String name})> shikiSeasonGroups(
  List<ShikiItem> franchise,
) {
  final tv = [
    for (final f in franchise)
      if (f.kind == 'tv') f,
  ];
  if (tv.length < 2) return const {};
  String trim(String s) =>
      s.replaceAll(RegExp(r'^[\s:—–\-.,]+|[\s:—–\-.,]+$'), '');
  bool continues(String head, String t) =>
      t.length > head.length &&
      t.startsWith(head) &&
      RegExp(r'^[\s:—–\-.,]').hasMatch(t.substring(head.length));
  // The franchise's own name is a prefix of everything: no season there.
  var root = tv.first.title;
  for (final f in tv) {
    var i = 0;
    while (i < root.length && i < f.title.length && root[i] == f.title[i]) {
      i++;
    }
    root = root.substring(0, i);
  }
  final out = <int, ({String season, String name})>{};
  for (var i = 0; i < tv.length; i++) {
    final head = tv[i].title;
    if (trim(head) == trim(root)) continue;
    var j = i;
    while (j + 1 < tv.length && continues(head, tv[j + 1].title)) {
      j++;
    }
    if (j == i) continue;
    final season = trim(head.substring(root.length)).isEmpty
        ? head
        : trim(head.substring(root.length));
    out[tv[i].ref.id] = (season: season, name: '');
    for (var k = i + 1; k <= j; k++) {
      out[tv[k].ref.id] = (
        season: season,
        name: trim(tv[k].title.substring(head.length)),
      );
    }
    i = j;
  }
  return out;
}

/// Season numbers of TV entries as Shikimori counts them: a season in
/// cours counts once («Тысячелетняя кровавая война» is 2 after Блич).
Map<int, int> shikiSeasonNumbers(List<ShikiItem> franchise) {
  final groups = shikiSeasonGroups(franchise);
  final out = <int, int>{};
  var no = 0;
  for (final f in franchise) {
    if (f.kind != 'tv') continue;
    final g = groups[f.ref.id];
    if (g == null || g.name.isEmpty) no++;
    out[f.ref.id] = no;
  }
  return out;
}

/// A recap of earlier episodes («Прощание. Рекап»): not checked by default.
bool shikiRecap(ShikiItem f) {
  final t = '${f.name} ${f.russian}'.toLowerCase();
  return t.contains('рекап') || t.contains('recap');
}

/// A part's kind for a franchise entry. [main]: it is the main story
/// (the sequel chain): an ONA there is a season — Chinese and other web
/// series come out as ONA, seasons and all («Маг на полную ставку»).
String shikiPartKind(String kind, {bool main = false}) => switch (kind) {
  'tv' => 'Сезон',
  'ona' when main => 'Сезон',
  'movie' => 'Фильм',
  'ova' || 'ona' || 'special' || 'tv_special' => 'OVA / спешл',
  _ => 'Другое',
};

String shikiKindLabel(ShikiItem i) => i.ref.manga
    ? shikiTitleKind(i)
    : switch (i.kind) {
        'tv' => 'ТВ',
        'movie' => 'Фильм',
        'ova' => 'OVA',
        'ona' => 'ONA',
        'special' => 'Спешл',
        'tv_special' => 'ТВ-спецвыпуск',
        'music' => 'Клип',
        'cm' => 'Реклама',
        'pv' => 'Проморолик',
        _ => i.kind,
      };

/// Everything about one title.
class ShikiDetails {
  final ShikiItem item;
  final List<String> genres;
  final List<String> studios;
  final String description;
  final List<String> synonyms;

  /// The Russian release name, when it differs: «Её заветное желание» for
  /// «Жозе, тигр и рыба».
  final String licenseRu;

  /// When the next episode of an ongoing airs (local time), if known.
  final DateTime? nextEpisodeAt;
  const ShikiDetails({
    required this.item,
    this.nextEpisodeAt,
    this.genres = const [],
    this.studios = const [],
    this.description = '',
    this.synonyms = const [],
    this.licenseRu = '',
  });

  static ShikiDetails? fromJson(Object? j, {bool manga = false}) {
    final item = ShikiItem.fromJson(j, manga: manga);
    if (item == null || j is! Map) return null;
    List<String> names(Object? l, String key) => [
      if (l is List)
        for (final x in l)
          if (x is Map && _str(x[key]).isNotEmpty) _str(x[key]),
    ];
    final genres = [
      if (j['genres'] is List)
        for (final g in j['genres'] as List)
          if (g is Map)
            _str(g['russian']).isNotEmpty
                ? _str(g['russian'])
                : _str(g['name']),
    ].where((g) => g.isNotEmpty).toList();
    return ShikiDetails(
      item: item,
      nextEpisodeAt: DateTime.tryParse(_str(j['next_episode_at']))?.toLocal(),
      genres: genres,
      studios: manga
          ? names(j['publishers'], 'name')
          : names(j['studios'], 'name'),
      description: cleanShikiText(_str(j['description'])),
      licenseRu: _str(j['license_name_ru']),
      synonyms: [
        for (final s in [j['english'], j['japanese'], j['synonyms']])
          if (s is List)
            for (final x in s)
              if (x is String && x.trim().isNotEmpty) x.trim(),
      ],
    );
  }
}

/// A link in Shikimori's text: «[character=1]Имя[/character]», the newer
/// «[character=1 имя-фамилия]» alone, or «[character=1 slug]Имя[/character]».
typedef ShikiLink = ({int start, int end, String tag, int id, String text});

final _linkOpen = RegExp(r'\[(\w+)=(\d+)(?:\s+([^\]]*))?\]');

/// "алиса-михайловна-кудзё" → "Алиса Михайловна Кудзё".
String _slugName(String? slug) => (slug ?? '')
    .split(RegExp(r'[-_\s]+'))
    .where((w) => w.isNotEmpty)
    .map((w) => w[0].toUpperCase() + w.substring(1))
    .join(' ');

/// Every link of [raw], in order; a link alone shows its name.
List<ShikiLink> shikiLinks(String raw) {
  final out = <ShikiLink>[];
  var pos = 0;
  while (pos < raw.length) {
    final m = _linkOpen.allMatches(raw, pos).firstOrNull;
    if (m == null) break;
    final tag = m.group(1)!;
    final close = '[/$tag]';
    final shut = raw.indexOf(close, m.end);
    final next = raw.indexOf('[$tag=', m.end);
    final paired = shut >= 0 && (next < 0 || shut < next);
    var text = paired ? raw.substring(m.end, shut) : '';
    if (text.trim().isEmpty) text = _slugName(m.group(3));
    final end = paired ? shut + close.length : m.end;
    out.add((
      start: m.start,
      end: end,
      tag: tag,
      id: int.tryParse(m.group(2)!) ?? 0,
      text: text,
    ));
    pos = end;
  }
  return out;
}

/// Description without Shikimori's markup: links become the names.
String cleanShikiText(String s) {
  final b = StringBuffer();
  var at = 0;
  for (final l in shikiLinks(s)) {
    b
      ..write(s.substring(at, l.start))
      ..write(l.text);
    at = l.end;
  }
  b.write(s.substring(at));
  return b
      .toString()
      .replaceAllMapped(
        RegExp(r'\[(\w+)(=[^\]]*)?\](.*?)\[/\1\]', dotAll: true),
        (m) => m.group(3) ?? '',
      )
      .replaceAll(RegExp(r'\[/?\w+(=[^\]]*)?\]'), '')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();
}

/// Text saved before the newer links were understood: the links left in
/// it become names ("[character=1 масатика-кудзэ]" → "Масатика Кудзэ"; one
/// glued to a word, "[character=2 алиса]Алю", leaves just "Алю").
String fixShikiLeftovers(String text) {
  final links = [
    for (final l in shikiLinks(text))
      if (const {
        'character',
        'anime',
        'manga',
        'person',
        'ranobe',
      }.contains(l.tag))
        l,
  ];
  if (links.isEmpty) return text;
  final b = StringBuffer();
  var at = 0;
  for (final l in links) {
    b.write(text.substring(at, l.start));
    final glued =
        l.end < text.length &&
        RegExp(r'[\p{L}]', unicode: true).hasMatch(text[l.end]);
    final paired = text.substring(l.start, l.end).contains('[/');
    if (paired || !glued) b.write(l.text);
    at = l.end;
  }
  b.write(text.substring(at));
  return b.toString();
}

/// A character of a title.
class ShikiCharacter {
  final int id;
  final String name;
  final String russian;
  final bool main;
  final String? image;
  const ShikiCharacter({
    required this.id,
    required this.name,
    this.russian = '',
    this.main = false,
    this.image,
  });

  String get title => russian.isNotEmpty ? russian : name;
}

List<ShikiCharacter> parseShikiRoles(Object? json) {
  final out = <ShikiCharacter>[];
  final seen = <int>{};
  if (json is! List) return out;
  for (final r in json) {
    if (r is! Map) continue;
    final c = r['character'];
    if (c is! Map) continue;
    final id = _int(c['id']);
    if (id == 0 || !seen.add(id)) continue;
    final roles = [for (final x in (r['roles'] as List?) ?? const []) '$x'];
    final img = c['image'];
    out.add(
      ShikiCharacter(
        id: id,
        name: _str(c['name']),
        russian: _str(c['russian']),
        main: roles.contains('Main'),
        image: img is Map ? _abs(img['original'] ?? img['preview']) : null,
      ),
    );
  }
  // Main ones first, keeping Shikimori's order otherwise.
  out.sort((a, b) => (b.main ? 1 : 0) - (a.main ? 1 : 0));
  return out;
}

/// Links of a franchise graph that do not make one story: «прочее»
/// (adverts, crossovers), shared characters, adaptations.
const _looseLinks = {
  'other',
  'character',
  'adaptation',
  'прочее',
  'другое',
  'персонаж',
  'адаптация',
};

/// Kinds that are extras of whatever they hang on, never a story of
/// their own.
const _extraKinds = {
  'cm',
  'pv',
  'music',
  'special',
  'tv_special',
  'ova',
  'ona',
  'реклама',
  'проморолик',
  'клип',
  'спешл',
  'tv спецвыпуск',
  'tv спешл',
};

/// The word a franchise is known by: «Наруто», «Твоё имя» → «твое».
String _stem(String name) {
  final words = name
      .toLowerCase()
      .replaceAll('ё', 'е')
      .split(RegExp(r'[^a-zа-я0-9]+'))
      .where((w) => w.isNotEmpty)
      .toList();
  return words.firstWhere((w) => w.length >= 4, orElse: () => words.join());
}

/// Entries of a franchise graph that look like another title: linked to
/// [from] only loosely («прочее», a cameo, a shared advert) and named
/// differently — «Дитя погоды» in the graph of «Твоё имя» — and their own
/// adverts and specials. Naruto's films are linked loosely too, but are
/// called «Наруто…», so they stay. Empty when the graph has no links.
Set<int> shikiApartIds(Object? json, int from) {
  if (json is! Map || from == 0) return const {};
  final links = json['links'];
  final nodes = json['nodes'];
  if (links is! List || links.isEmpty || nodes is! List) return const {};
  final kinds = <int, String>{};
  final names = <int, String>{};
  for (final n in nodes) {
    if (n is! Map) continue;
    kinds[_int(n['id'])] = _str(n['kind']).toLowerCase();
    names[_int(n['id'])] = _str(n['name']);
  }
  final story = <int, Set<int>>{};
  final any = <int, Set<int>>{};
  for (final l in links) {
    if (l is! Map) continue;
    final rel = _str(l['relation']).toLowerCase().trim();
    final a = _int(l['source_id'] ?? l['source']);
    final b = _int(l['target_id'] ?? l['target']);
    if (a == 0 || b == 0) continue;
    any.putIfAbsent(a, () => {}).add(b);
    any.putIfAbsent(b, () => {}).add(a);
    if (_looseLinks.contains(rel)) continue;
    story.putIfAbsent(a, () => {}).add(b);
    story.putIfAbsent(b, () => {}).add(a);
  }
  final stem = _stem(names[from] ?? '');
  bool named(int id) =>
      stem.isNotEmpty &&
      (names[id] ?? '').toLowerCase().replaceAll('ё', 'е').contains(stem);
  // One story: the found title, everything named like it, and what story
  // links reach from those.
  final ours = {
    from,
    for (final id in names.keys)
      if (named(id)) id,
  };
  final todo = [...ours];
  while (todo.isNotEmpty) {
    for (final n in story[todo.removeLast()] ?? const <int>{}) {
      if (ours.add(n)) todo.add(n);
    }
  }
  // Extras hanging straight on it (its adverts, clips) are its own —
  // unless named after the other title: «Дитя погоды: Рекламные ролики» is
  // linked to «Твоё имя» too, but it is the other film's.
  final others = {
    for (final id in names.keys)
      if (!ours.contains(id) && !_extraKinds.contains(kinds[id]))
        _stem(names[id]!),
  }..removeWhere((x) => x.isEmpty || x == stem);
  bool theirs(int id) {
    final n = (names[id] ?? '').toLowerCase().replaceAll('ё', 'е');
    return !named(id) && others.any(n.contains);
  }

  ours.addAll([
    for (final s in ours)
      for (final n in any[s] ?? const <int>{})
        if (_extraKinds.contains(kinds[n]) && !theirs(n)) n,
  ]);
  return {
    for (final id in names.keys)
      if (!ours.contains(id)) id,
  };
}

/// The franchise entries that are the main story of [from]: what sequel
/// and prequel links chain to it (Avatar of the King 1, 2, 3 and its film,
/// all ONA), and TV or films told as a side story of one of those («Святое
/// королевство»). Not main: recaps (summary, full story), spin-offs and
/// what is linked only as «other» (chibi «Пле-пле-плеяды», «Урок хороших
/// манер»), specials and adverts even inside the chain. Null when the
/// graph has no links: then the kind decides ([shikiMainPart]).
Set<int>? shikiStoryIds(Object? json, int from) {
  if (json is! Map || from == 0) return null;
  final links = json['links'];
  final nodes = json['nodes'];
  if (links is! List || links.isEmpty || nodes is! List) return null;
  final kinds = <int, String>{};
  final names = <int, String>{};
  for (final n in nodes) {
    if (n is! Map) continue;
    kinds[_int(n['id'])] = _str(n['kind']).toLowerCase();
    names[_int(n['id'])] = _str(n['name']).toLowerCase();
  }
  final chain = <int, Set<int>>{};
  final side = <int, Set<int>>{};
  for (final l in links) {
    if (l is! Map) continue;
    final rel = _str(l['relation']).toLowerCase().trim();
    final a = _int(l['source_id'] ?? l['source']);
    final b = _int(l['target_id'] ?? l['target']);
    if (a == 0 || b == 0) continue;
    final to = switch (rel) {
      'sequel' || 'prequel' => chain,
      'side_story' || 'parent_story' || 'alternative_version' => side,
      _ => null,
    };
    to?.putIfAbsent(a, () => {}).add(b);
    to?.putIfAbsent(b, () => {}).add(a);
  }
  bool special(int id) {
    final n = names[id] ?? '';
    // ONA are not here: Chinese series are ONA, seasons and all.
    return const {
          'cm',
          'pv',
          'music',
          'special',
          'ova',
          'реклама',
          'проморолик',
          'клип',
          'спецвыпуск',
          'спешл',
        }.contains(kinds[id]) ||
        RegExp(r'спецвыпуск|special|рекап|recap|chibi|чиби|мини-театр')
            .hasMatch(n);
  }

  bool big(int id) => const {
    'tv сериал',
    'tv',
    'фильм',
    'movie',
    'tv спецвыпуск',
    'tv_special',
  }.contains(kinds[id]);
  final story = {from};
  final todo = [from];
  while (todo.isNotEmpty) {
    for (final n in chain[todo.removeLast()] ?? const <int>{}) {
      if (story.add(n)) todo.add(n);
    }
  }
  // TV and films hanging on the chain as its side story.
  final more = {
    for (final s in story)
      for (final n in side[s] ?? const <int>{})
        if (!story.contains(n) && big(n) && !special(n)) n,
  };
  return {
    for (final id in {...story, ...more})
      if (!special(id)) id,
  };
}

/// Anime of a franchise in order of release (TV, films, OVA…), for parts.
/// All of it: what looks like another title is told by [shikiApartIds].
List<ShikiItem> parseShikiFranchise(Object? json) {
  if (json is! Map || json['nodes'] is! List) return const [];
  final out = <(int, ShikiItem)>[];
  for (final n in json['nodes'] as List) {
    if (n is! Map) continue;
    final url = _str(n['url']);
    // Only anime: mangas of the franchise are their own titles.
    if (!url.contains('/animes/')) continue;
    final id = _int(n['id']);
    if (id == 0) continue;
    final kind = _str(n['kind']).toLowerCase();
    out.add((
      _int(n['date']),
      ShikiItem(
        ref: ShikiRef(id),
        name: _str(n['name']),
        kind: switch (kind) {
          'tv сериал' || 'tv' => 'tv',
          'фильм' || 'movie' => 'movie',
          'ova' => 'ova',
          'ona' => 'ona',
          'спешл' || 'special' => 'special',
          'tv спецвыпуск' || 'tv спешл' || 'tv_special' => 'tv_special',
          'реклама' || 'cm' => 'cm',
          'проморолик' || 'pv' => 'pv',
          'клип' || 'music' => 'music',
          _ => kind,
        },
        year: _int(n['year']),
        image: _abs(n['image_url']),
      ),
    ));
  }
  out.sort((a, b) => a.$1.compareTo(b.$1));
  return [for (final e in out) e.$2];
}

// -------------------------------------------------------------- characters

String shikiCharSearchUrl(String query) =>
    '$shikiBase/api/characters/search'
    '?search=${Uri.encodeQueryComponent(query.trim())}';

String shikiCharUrl(int id) => '$shikiBase/api/characters/$id';

/// Found characters (no roles: search results).
List<ShikiCharacter> parseShikiCharList(Object? json) => [
  if (json is List)
    for (final c in json)
      if (c is Map && _int(c['id']) > 0)
        ShikiCharacter(
          id: _int(c['id']),
          name: _str(c['name']),
          russian: _str(c['russian']),
          image: c['image'] is Map
              ? _abs((c['image'] as Map)['original'] ?? c['image']['preview'])
              : null,
        ),
];

/// One character in full: names, description, photo, voice.
class ShikiCharDetails {
  final ShikiCharacter character;
  final String japanese;
  final List<String> altNames;
  final String description;

  /// Voice actors (сэйю), Russian name if there is one.
  final List<String> seyu;

  /// Other characters its description links to, with the relation guessed
  /// from the words around the link.
  final List<ShikiMention> mentions;
  const ShikiCharDetails({
    required this.character,
    this.japanese = '',
    this.altNames = const [],
    this.description = '',
    this.seyu = const [],
    this.mentions = const [],
  });

  /// All its names (Russian, original, Japanese, others), each once.
  List<String> get names {
    final out = <String>[];
    for (final n in [
      character.russian,
      character.name,
      japanese,
      ...altNames,
    ]) {
      final t = n.trim();
      if (t.isEmpty) continue;
      if (out.any((x) => x.toLowerCase() == t.toLowerCase())) continue;
      out.add(t);
    }
    return out;
  }

  static ShikiCharDetails? fromJson(Object? j) {
    final c = parseShikiCharList([j]).firstOrNull;
    if (c == null || j is! Map) return null;
    return ShikiCharDetails(
      character: c,
      japanese: _str(j['japanese']),
      altNames: [
        for (final a in _str(j['altname']).split(RegExp(r'[,;/]')))
          if (a.trim().isNotEmpty) a.trim(),
      ],
      description: cleanShikiText(_str(j['description'])),
      mentions: shikiMentions(_str(j['description']), self: c.id),
      seyu: japaneseVoices([
        if (j['seyu'] is List)
          for (final s in j['seyu'] as List)
            if (s is Map)
              (
                _str(s['russian']).isNotEmpty
                    ? _str(s['russian'])
                    : _str(s['name']),
                _str(s['name']),
              ),
      ]),
    );
  }
}

// ------------------------------------------------------- relations

/// A character linked from another one's description:
/// "Младшая сестра [character=123]Кэй[/character]".
class ShikiMention {
  final int id;
  final String name;

  /// What the linked character is to the described one, as a relation
  /// type ('sibling', 'parent', 'mentor'…); '' when the words say nothing.
  final String type;

  /// The words it was guessed from ("младшая сестра").
  final String note;
  final bool former;
  const ShikiMention(
    this.id,
    this.name, {
    this.type = '',
    this.note = '',
    this.former = false,
  });
}

/// Word stem → (relation when "его/её WORD X" or "X — её WORD",
/// relation when "WORD X" = "the described one is X's WORD").
const _relWords = <String, (String, String)>{
  'близнец': ('sibling', 'sibling'),
  'брат': ('sibling', 'sibling'),
  'сестр': ('sibling', 'sibling'),
  'отец': ('parent', 'child'),
  'отц': ('parent', 'child'),
  'мать': ('parent', 'child'),
  'матер': ('parent', 'child'),
  'мама': ('parent', 'child'),
  'папа': ('parent', 'child'),
  'родител': ('parent', 'child'),
  'сын': ('child', 'parent'),
  'дочь': ('child', 'parent'),
  'дочер': ('child', 'parent'),
  'муж': ('spouse', 'spouse'),
  'жена': ('spouse', 'spouse'),
  'жены': ('spouse', 'spouse'),
  'жене': ('spouse', 'spouse'),
  'супруг': ('spouse', 'spouse'),
  'невест': ('partner', 'partner'),
  'жених': ('partner', 'partner'),
  'влюбл': ('partner', 'partner'),
  'возлюбл': ('partner', 'partner'),
  'встречает': ('partner', 'partner'),
  'дяд': ('relative', 'relative'),
  'тёт': ('relative', 'relative'),
  'тет': ('relative', 'relative'),
  'племянн': ('relative', 'relative'),
  'кузен': ('relative', 'relative'),
  'кузин': ('relative', 'relative'),
  'двоюродн': ('relative', 'relative'),
  'дед': ('relative', 'relative'),
  'бабушк': ('relative', 'relative'),
  'внук': ('relative', 'relative'),
  'внучк': ('relative', 'relative'),
  'учител': ('mentor', 'student'),
  'наставни': ('mentor', 'student'),
  'сенсей': ('mentor', 'student'),
  'сэнсэй': ('mentor', 'student'),
  'ученик': ('student', 'mentor'),
  'учениц': ('student', 'mentor'),
  'друг': ('friend', 'friend'),
  'друз': ('friend', 'friend'),
  'подруг': ('friend', 'friend'),
  'дружит': ('friend', 'friend'),
  'соперни': ('rival', 'rival'),
  'конкурент': ('rival', 'rival'),
  'враг': ('enemy', 'enemy'),
  'противни': ('enemy', 'enemy'),
  'напарни': ('teammate', 'teammate'),
  'одноклассни': ('teammate', 'teammate'),
  'сокурсни': ('teammate', 'teammate'),
  'коллег': ('teammate', 'teammate'),
};

const _relAdj = ['старш', 'младш', 'лучш', 'бывш', 'приёмн', 'приемн', 'родн'];
const _possessive = {
  'его',
  'её',
  'ее',
  'их',
  'свой',
  'своя',
  'своего',
  'своей',
  'своим',
  'своему',
  'своих',
};

/// Characters linked from a raw Shikimori description, each once, with the
/// relation guessed from the nearest relation word in the same sentence.
List<ShikiMention> shikiMentions(String raw, {int self = 0}) {
  final all = [
    for (final l in shikiLinks(raw))
      if (l.tag == 'character') l,
  ];
  final out = <ShikiMention>[];
  for (var i = 0; i < all.length; i++) {
    final m = all[i];
    final id = m.id;
    if (id <= 0 || id == self || out.any((x) => x.id == id)) continue;
    final name = cleanShikiText(m.text).trim();
    // Words before: back to the previous link or sentence end.
    var from = i > 0 ? all[i - 1].end : 0;
    final before0 = raw.substring(from, m.start);
    final cut = before0.lastIndexOf(RegExp(r'[.!?\n;]'));
    final before = cleanShikiText(
      cut >= 0 ? before0.substring(cut + 1) : before0,
    ).toLowerCase();
    // Words after: up to the next link or sentence end.
    final to = i + 1 < all.length ? all[i + 1].start : raw.length;
    var after = raw.substring(m.end, to);
    final stop = after.indexOf(RegExp(r'[.!?\n;]'));
    if (stop >= 0) after = after.substring(0, stop);
    after = cleanShikiText(after).toLowerCase();

    List<String> words(String s) =>
        s.split(RegExp(r'[^a-zа-яё]+')).where((w) => w.isNotEmpty).toList();
    (String, int)? find(List<String> ws, {required bool last}) {
      final range = last
          ? [for (var k = ws.length - 1; k >= 0; k--) k]
          : [for (var k = 0; k < ws.length && k < 4; k++) k];
      for (final k in range) {
        for (final stem in _relWords.keys) {
          if (ws[k].startsWith(stem)) return (stem, k);
        }
      }
      return null;
    }

    final bw = words(before);
    final aw = words(after);
    var type = '';
    var note = '';
    var former = false;
    String phrase(List<String> ws, int k) {
      final p = k > 0 && _relAdj.any(ws[k - 1].startsWith)
          ? '${ws[k - 1]} '
          : '';
      return '$p${ws[k]}';
    }

    final b = find(bw, last: true);
    if (b != null) {
      final (stem, k) = b;
      final (mine, theirs) = _relWords[stem]!;
      // "его отец X": X is the father; "отец X": the described one is.
      final own =
          (k > 0 && _possessive.contains(bw[k - 1])) ||
          (k > 1 && _possessive.contains(bw[k - 2])) ||
          before.contains('—') ||
          before.contains(':');
      type = own ? mine : theirs;
      note = phrase(bw, k);
      former = k > 0 && bw[k - 1].startsWith('бывш');
    } else {
      final a = find(aw, last: false);
      if (a != null) {
        // "X — её отец", "X является его учителем".
        final (stem, k) = a;
        type = _relWords[stem]!.$1;
        note = phrase(aw, k);
        former = k > 0 && aw[k - 1].startsWith('бывш');
      }
    }
    out.add(ShikiMention(id, name, type: type, note: note, former: former));
  }
  return out;
}

// ------------------------------------------------------------- user lists

String shikiRatesUrl(String nick, {bool manga = false}) =>
    '$shikiBase/api/users/${Uri.encodeComponent(nick.trim())}/'
    '${manga ? 'manga' : 'anime'}_rates?limit=5000';

/// One line of someone's Shikimori list.
class ShikiRate {
  final ShikiItem item;
  final int score; // 0 = none
  final String
  status; // planned, watching, rewatching, completed, on_hold, dropped
  final int progress; // episodes or chapters
  final int rewatches;
  const ShikiRate({
    required this.item,
    this.score = 0,
    this.status = '',
    this.progress = 0,
    this.rewatches = 0,
  });

  /// The status in Notty.
  String get notty => switch (status) {
    'planned' => 'Хочу',
    'watching' || 'rewatching' => 'В процессе',
    'completed' => 'Завершено',
    'on_hold' => 'Отложено',
    'dropped' => 'Брошено',
    _ => 'Хочу',
  };
}

List<ShikiRate> parseShikiRates(Object? json, {bool manga = false}) => [
  if (json is List)
    for (final j in json)
      if (j is Map)
        if (ShikiItem.fromJson(j[manga ? 'manga' : 'anime'], manga: manga)
            case final item?)
          ShikiRate(
            item: item,
            score: _int(j['score']),
            status: _str(j['status']),
            progress: manga ? _int(j['chapters']) : _int(j['episodes']),
            rewatches: _int(j['rewatches']),
          ),
];

// ------------------------------------------------------- big pictures

String get shikiGraphqlUrl => '$shikiBase/api/graphql';

/// The GraphQL query for full-size posters (the REST API gives ~225 px).
Map<String, Object> shikiPostersQuery(
  Iterable<int> ids, {
  String kind = 'animes',
}) {
  final list = ids.toSet().toList();
  final arg = kind == 'characters'
      ? 'ids: [${list.map((i) => '"$i"').join(', ')}]'
      : 'ids: "${list.join(',')}", limit: ${list.length}';
  return {'query': '{ $kind($arg) { id poster { originalUrl mainUrl } } }'};
}

/// id → URL of the full-size picture, from a GraphQL answer.
Map<int, String> parseShikiPosters(Object? json, {String kind = 'animes'}) {
  final out = <int, String>{};
  final data = json is Map ? json['data'] : null;
  final list = data is Map ? data[kind] : null;
  if (list is! List) return out;
  for (final x in list) {
    if (x is! Map) continue;
    final id = _int(x['id']);
    final p = x['poster'];
    if (id == 0 || p is! Map) continue;
    final url = _abs(p['originalUrl'] ?? p['mainUrl']);
    if (url != null && !url.contains('missing')) out[id] = url;
  }
  return out;
}

/// Descriptions and release dates of several anime at once (GraphQL).
Map<String, Object> shikiPartInfoQuery(Iterable<int> ids) {
  final list = ids.toSet().toList();
  return {
    'query':
        '{ animes(ids: "${list.join(',')}", limit: ${list.length}) '
        '{ id description duration airedOn { year month day } } }',
  };
}

/// id → (description, release day as far as known: yyyy, yyyy-MM or
/// yyyy-MM-dd).
Map<int, (String, String)> parseShikiPartInfo(Object? json) {
  final out = <int, (String, String)>{};
  final data = json is Map ? json['data'] : null;
  final list = data is Map ? data['animes'] : null;
  if (list is! List) return out;
  String two(int n) => n.toString().padLeft(2, '0');
  for (final x in list) {
    if (x is! Map) continue;
    final id = _int(x['id']);
    if (id == 0) continue;
    final a = x['airedOn'];
    var when = '';
    if (a is Map && _int(a['year']) > 0) {
      final y = _int(a['year']), m = _int(a['month']), d = _int(a['day']);
      when = m == 0
          ? '$y'
          : d == 0
          ? '$y-${two(m)}'
          : '$y-${two(m)}-${two(d)}';
    }
    out[id] = (cleanShikiText(_str(x['description'])), when);
  }
  return out;
}

/// id → minutes an episode (a film: all of it), as Shikimori gives it.
Map<int, int> parseShikiMinutes(Object? json) {
  final out = <int, int>{};
  final data = json is Map ? json['data'] : null;
  final list = data is Map ? data['animes'] : null;
  if (list is! List) return out;
  for (final x in list) {
    if (x is! Map) continue;
    final id = _int(x['id']), m = _int(x['duration']);
    if (id > 0 && m > 0) out[id] = m;
  }
  return out;
}

/// What the library update needs of one anime.
class ShikiAnimeNow {
  final int id;
  final String status;

  /// tv, movie, ova… as in the search.
  final String kind;
  final int episodes;
  final String description;

  /// yyyy, yyyy-MM or yyyy-MM-dd.
  final String due;

  /// The full-size poster, if there is one.
  final String? poster;

  /// Minutes an episode; 0 = not known.
  final int minutes;

  /// Its names (for TMDB, which finds posters by name).
  final String name;
  final String russian;

  /// The year it came out (or comes out), 0 = not known.
  int get year => int.tryParse(due.length >= 4 ? due.substring(0, 4) : '') ?? 0;
  const ShikiAnimeNow({
    this.minutes = 0,
    this.name = '',
    this.russian = '',
    required this.id,
    this.status = '',
    this.kind = '',
    this.episodes = 0,
    this.description = '',
    this.due = '',
    this.poster,
  });
}

Map<String, Object> shikiNowQuery(Iterable<int> ids) {
  final list = ids.toSet().toList();
  return {
    'query':
        '{ animes(ids: "${list.join(',')}", limit: ${list.length}) '
        '{ id name russian status kind episodes episodesAired duration '
        'description airedOn { year month day } '
        'poster { originalUrl mainUrl } } }',
  };
}

Map<int, ShikiAnimeNow> parseShikiNow(Object? json) {
  final out = <int, ShikiAnimeNow>{};
  final info = parseShikiPartInfo(json);
  final posters = parseShikiPosters(json);
  final data = json is Map ? json['data'] : null;
  final list = data is Map ? data['animes'] : null;
  if (list is! List) return out;
  for (final x in list) {
    if (x is! Map) continue;
    final id = _int(x['id']);
    if (id == 0) continue;
    final eps = _int(x['episodes']);
    final (text, due) = info[id] ?? ('', '');
    out[id] = ShikiAnimeNow(
      id: id,
      status: _str(x['status']),
      kind: _str(x['kind']),
      episodes: eps > 0 ? eps : _int(x['episodesAired']),
      description: text,
      due: due,
      poster: posters[id],
      minutes: _int(x['duration']),
      name: _str(x['name']),
      russian: _str(x['russian']),
    );
  }
  return out;
}

/// The profile line where the voice actors go.
const seyuProfileKey = 'Озвучка (сэйю)';

final _romaji = RegExp(
  r'^(?:(?:kk|ss|tt|pp|ch|sh|ts|[kgsztdnhbpmyrwfj])?y?[aeiouāēīōū]h?|n)+$',
  caseSensitive: false,
);
final _kana = RegExp(
  r'^(?:(?:кк|сс|тт|пп|дз|дж|[кгсзтднхбпмрвфцчш])?[аиуэоеёяюы]й?|н)+$',
  caseSensitive: false,
);

/// A name that reads as Japanese: every word is made of Japanese syllables
/// (Latin romaji or the usual Russian spelling).
bool looksJapanese(String name) {
  final words = name
      .toLowerCase()
      .replaceAll(RegExp(r"[-'’.]"), '')
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty)
      .toList();
  if (words.isEmpty) return false;
  return words.every((w) => _romaji.hasMatch(w) || _kana.hasMatch(w));
}

/// Shikimori lists voices of every dub (English, Spanish…) as "seyu".
/// Keeps the Japanese ones: (shown name, romaji name). When none reads
/// as Japanese, the first one stays.
List<String> japaneseVoices(List<(String, String)> all) {
  final named = all.where((v) => v.$1.isNotEmpty).toList();
  final jp = [
    for (final v in named)
      if (looksJapanese(v.$2) || looksJapanese(v.$1)) v.$1,
  ];
  if (jp.isNotEmpty) return jp.toSet().toList();
  return [if (named.isNotEmpty) named.first.$1];
}

/// A saved "сэйю" line with several names: only the Japanese ones.
String japaneseVoicesLine(String line) {
  final names = [
    for (final n in line.split(','))
      if (n.trim().isNotEmpty) n.trim(),
  ];
  if (names.length < 2) return line;
  return japaneseVoices([for (final n in names) (n, n)]).join(', ');
}
