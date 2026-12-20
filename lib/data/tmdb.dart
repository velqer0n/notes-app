/// TMDB: posters by name and year, with the user's own key (v3 "API Key").
library;

const _api = 'https://api.themoviedb.org/3';

/// 780 px wide: sharper than Shikimori's, a few hundred KB.
const tmdbImage = 'https://image.tmdb.org/t/p/w780';

/// A key that checks nothing: the cheapest call that needs one.
String tmdbCheckUrl(String key) =>
    '$_api/configuration?api_key=${Uri.encodeQueryComponent(key)}';

/// A pasted key: the short "API Key" (32 letters and digits) works; the
/// long "Read Access Token" (eyJ…) is for another kind of request.
String? tmdbKeyProblem(String key) {
  final k = key.trim();
  if (k.isEmpty) return null;
  if (k.startsWith('eyJ')) {
    return 'Это «токен доступа», нужен короткий «Ключ API» (32 знака) — '
        'он на той же странице, выше';
  }
  if (!RegExp(r'^[0-9a-fA-F]{32}$').hasMatch(k)) {
    return 'Ключ API — 32 знака из цифр и латинских букв a–f';
  }
  return null;
}

/// Search for a film ([movie]) or series by [name]; [year] narrows it.
String tmdbSearchUrl(
  String key,
  String name, {
  required bool movie,
  int? year,
}) {
  final p = {
    'api_key': key,
    'query': name,
    'language': 'ja-JP', // the original poster, as Shikimori's
    'include_adult': 'false',
    if (year != null && year > 0)
      movie ? 'primary_release_year' : 'first_air_date_year': '$year',
  };
  return Uri.parse('$_api/search/${movie ? 'movie' : 'tv'}')
      .replace(queryParameters: p)
      .toString();
}

/// A series with its seasons (each has its own poster).
String tmdbTvUrl(String key, int id) =>
    Uri.parse('$_api/tv/$id')
        .replace(queryParameters: {'api_key': key, 'language': 'ja-JP'})
        .toString();

/// A found film or series.
typedef TmdbHit = ({int id, String poster, int year, bool asian});

/// Search results with a poster; Japanese, Chinese and Korean ones
/// (anime and donghua) first, as TMDB ordered them otherwise.
List<TmdbHit> parseTmdbSearch(Object? json) {
  final r = json is Map ? json['results'] : null;
  if (r is! List) return const [];
  final out = <TmdbHit>[];
  for (final x in r) {
    if (x is! Map) continue;
    final p = x['poster_path'];
    final id = x['id'];
    if (p is! String || p.isEmpty || id is! int) continue;
    final date = '${x['release_date'] ?? x['first_air_date'] ?? ''}';
    out.add((
      id: id,
      poster: '$tmdbImage$p',
      year: int.tryParse(date.length >= 4 ? date.substring(0, 4) : '') ?? 0,
      asian: const ['ja', 'zh', 'ko'].contains(x['original_language']),
    ));
  }
  final asian = [...out.where((h) => h.asian)];
  return [...asian, ...out.where((h) => !h.asian)];
}

/// The poster of the season of [json] (a series) that came out in [year];
/// null when none did (not guessed: another season's would be wrong).
String? parseTmdbSeasonPoster(Object? json, int year) {
  final s = json is Map ? json['seasons'] : null;
  if (s is! List || year <= 0) return null;
  for (final x in s) {
    if (x is! Map || x['season_number'] == 0) continue; // specials
    final d = '${x['air_date'] ?? ''}';
    final p = x['poster_path'];
    if (d.startsWith('$year') && p is String && p.isNotEmpty) {
      return '$tmdbImage$p';
    }
  }
  return null;
}

/// How many seasons [json] (a series) has, specials not counted.
int tmdbSeasonCount(Object? json) {
  final s = json is Map ? json['seasons'] : null;
  if (s is! List) return 0;
  return s.where((x) => x is Map && x['season_number'] != 0).length;
}
