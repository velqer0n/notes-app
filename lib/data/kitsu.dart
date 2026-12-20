/// Kitsu: posters by MyAnimeList's id (the same as Shikimori's).
library;

/// The mapping of MyAnimeList's [mal] to Kitsu's entry, with the entry.
String kitsuMappingUrl(int mal, {bool manga = false}) =>
    'https://kitsu.app/api/edge/mappings'
    '?filter%5BexternalSite%5D=myanimelist%2F${manga ? 'manga' : 'anime'}'
    '&filter%5BexternalId%5D=$mal&include=item';

/// The largest poster in Kitsu's answer (550×780), or null.
String? parseKitsuPoster(Object? json) {
  if (json is! Map) return null;
  final inc = json['included'];
  if (inc is! List) return null;
  for (final e in inc) {
    if (e is! Map) continue;
    final a = e['attributes'];
    final p = a is Map ? a['posterImage'] : null;
    if (p is! Map) continue;
    for (final k in const ['original', 'large', 'medium']) {
      final u = p[k];
      if (u is String && u.startsWith('http')) return u;
    }
  }
  return null;
}
