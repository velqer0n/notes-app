import 'models.dart';
import 'templates.dart';

/// What an outside source knows about a film, a book or a fanfic, ready to
/// go into a title. Empty = not known.
class TitleInfo {
  /// «Википедия», «Google Книги», «Фикбук»…
  final String source;
  String title = '';
  String subtitle = '';
  String kind = '';
  String year = '';
  String author = '';
  String director = '';
  List<String> cast = [];
  String country = '';
  int minutes = 0;
  int pages = 0;
  int episodes = 0;
  List<String> genres = [];
  String description = '';
  String poster = '';
  String cycle = '';
  int cycleNo = 0;
  String url = '';
  // Fanfics.
  String fandom = '';
  List<String> pairing = [];
  String ficRating = '';
  String focus = '';
  String ficSize = '';
  String ficState = '';
  List<String> tropes = [];

  /// Where to read more (a Wikipedia page id, a Google Books id…).
  String ref = '';
  TitleInfo(this.source);

  /// Field key → value, for what is known; lists joined for showing.
  Map<String, Object> get values => {
    if (kind.isNotEmpty) 'kind': kind,
    if (year.isNotEmpty) 'year': year,
    if (author.isNotEmpty) 'author': author,
    if (director.isNotEmpty) 'director': director,
    if (cast.isNotEmpty) 'cast': cast,
    if (country.isNotEmpty) 'country': country,
    if (minutes > 0) 'minutes': '$minutes',
    if (pages > 0) 'pages': '$pages',
    if (genres.isNotEmpty) 'genres': genres,
    if (cycle.isNotEmpty) 'cycle': cycle,
    if (cycleNo > 0) 'cycleNo': '$cycleNo',
    if (url.isNotEmpty) 'url': url,
    if (pairing.isNotEmpty) 'pairing': pairing,
    if (ficRating.isNotEmpty) 'ficRating': ficRating,
    if (focus.isNotEmpty) 'focus': focus,
    if (ficSize.isNotEmpty) 'ficSize': ficSize,
    if (ficState.isNotEmpty) 'ficState': ficState,
    if (tropes.isNotEmpty) 'tropes': tropes,
  };
}

/// Puts the [keys] of [info] into [t]; the title and description only
/// where empty (or [replace] has them). Returns what was set.
List<String> applyTitleInfo(
  Node t,
  TitleInfo info,
  Set<String> keys, {
  Set<String> replace = const {},
}) {
  final set = <String>[];
  final values = info.values;
  for (final k in keys) {
    final v = values[k];
    if (v == null) continue;
    final had = t.data[k];
    final empty =
        had == null ||
        (had is String && had.isEmpty) ||
        (had is List && had.isEmpty);
    if (!empty && !replace.contains(k)) {
      if (v is List && had is List) {
        // Lists are merged.
        final merged = [...had.map((e) => '$e')];
        for (final x in v) {
          if (!merged.any((m) => m.toLowerCase() == '$x'.toLowerCase())) {
            merged.add('$x');
          }
        }
        if (merged.length != had.length) {
          t.data[k] = merged;
          set.add(k);
        }
      }
      continue;
    }
    t.data[k] = v is List ? [...v] : v;
    set.add(k);
  }
  if (keys.contains('name') && info.title.isNotEmpty) {
    if (t.title.trim().isEmpty || replace.contains('name')) {
      t.title = info.title;
      set.add('name');
    }
  }
  if (keys.contains('text') && info.description.isNotEmpty) {
    final now = t.text.trim();
    if (!now.contains(info.description)) {
      t.text = now.isEmpty ? info.description : '$now\n\n${info.description}';
      set.add('text');
    }
  }
  if (keys.contains('episodes') && info.episodes > 0) {
    setProgressTotal(t, info.episodes);
    set.add('episodes');
  }
  return set;
}

/// Words of a genre from anywhere («драматический фильм», «Fantasy») as
/// the notebook's genres.
List<String> genresFrom(Iterable<String> raw) {
  const map = {
    'драм': 'Драма',
    'drama': 'Драма',
    'комед': 'Комедия',
    'comed': 'Комедия',
    'humor': 'Комедия',
    'мелодрам': 'Романтика',
    'романт': 'Романтика',
    'любов': 'Романтика',
    'romance': 'Романтика',
    'фэнтез': 'Фэнтези',
    'fantasy': 'Фэнтези',
    'фантаст': 'Фантастика',
    'science fiction': 'Фантастика',
    'sci-fi': 'Фантастика',
    'ужас': 'Ужасы',
    'horror': 'Ужасы',
    'триллер': 'Триллер',
    'thriller': 'Триллер',
    'боевик': 'Экшен',
    'action': 'Экшен',
    'приключ': 'Приключения',
    'adventure': 'Приключения',
    'детектив': 'Детектив',
    'mystery': 'Детектив',
    'detective': 'Детектив',
    'криминал': 'Детектив',
    'crime': 'Детектив',
    'истори': 'Исторический',
    'histor': 'Исторический',
    'мистик': 'Мистика',
    'психолог': 'Психология',
    'psycholog': 'Психология',
    'музык': 'Музыка',
    'music': 'Музыка',
    'спорт': 'Спорт',
    'sport': 'Спорт',
    'повседнев': 'Повседневность',
    'школ': 'Школа',
  };
  final out = <String>[];
  for (final r in raw) {
    final l = r.toLowerCase();
    // «мелодрама» is romance, not drama.
    for (final e in map.entries) {
      if (l.contains(e.key)) {
        if (e.value == 'Драма' && l.contains('мелодрам')) continue;
        if (!out.contains(e.value)) out.add(e.value);
      }
    }
  }
  return [
    for (final g in out)
      if (genreSuggestions.contains(g)) g,
  ];
}
