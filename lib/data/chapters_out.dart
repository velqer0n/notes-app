/// How many chapters of a manga are out. Shikimori says it only when a title
/// is finished; MangaUpdates counts those of a title still going on too.
library;

import 'models.dart';
import 'vault.dart' show normTitle;

const mangaUpdates = 'https://api.mangaupdates.com/v1';

/// [all]: there will be no more.
typedef ChaptersOut = ({int count, bool all});

class SeriesHit {
  final int id;
  final String title, hit, year, type;
  const SeriesHit(this.id, this.title, this.hit, this.year, this.type);
}

List<SeriesHit> parseSeriesSearch(Object? json) => [
  if (json case {'results': final List l})
    for (final e in l)
      if (e case {'record': final Map r})
        if (r['series_id'] case final num id)
          SeriesHit(
            id.toInt(),
            '${r['title'] ?? ''}',
            '${e['hit_title'] ?? ''}',
            '${r['year'] ?? ''}',
            '${r['type'] ?? ''}',
          ),
];

/// The one of [hits] that is called exactly as one of [names]; of several
/// the one begun nearest to [year]. Null: better none than another's count.
SeriesHit? sameSeries(
  List<SeriesHit> hits,
  Iterable<String> names, {
  int year = 0,
}) {
  final want = {
    for (final n in names)
      if (normTitle(n).isNotEmpty) normTitle(n),
  };
  int far(SeriesHit h) {
    final y = int.tryParse(h.year) ?? 0;
    return y == 0 || year == 0 ? 50 : (y - year).abs();
  }

  final fit = [
    for (final h in hits)
      if (h.type != 'Novel' &&
          h.type != 'Doujinshi' &&
          (want.contains(normTitle(h.title)) ||
              want.contains(normTitle(h.hit))) &&
          (far(h) <= 2 || far(h) == 50))
        h,
  ]..sort((a, b) => far(a).compareTo(far(b)));
  return fit.firstOrNull;
}

/// «22 Volumes | 135 Chapters (Ongoing)»; the number of the last one put out
/// by translators may begin anew with each season, so the words go first.
ChaptersOut? parseChaptersOut(Object? json) {
  if (json is! Map) return null;
  final said = '${json['status'] ?? ''}';
  var count = 0;
  for (final line in said.split('\n')) {
    // «S1: 78 Chapters» is a part of the whole.
    if (RegExp(r'^\s*[\w ]+:').hasMatch(line)) continue;
    for (final m in RegExp(
      r'(\d[\d,]*)\s*\+?\s*(?:\w+\s+)?chapters?',
      caseSensitive: false,
    ).allMatches(line)) {
      final n = int.parse(m[1]!.replaceAll(',', ''));
      if (n > count) count = n;
    }
  }
  final all = json['completed'] == true;
  if (count == 0) {
    // Without words the last one translated is only the least there are.
    final last = json['latest_chapter'];
    if (last is! num || last < 1) return null;
    return (count: last.toInt(), all: false);
  }
  return (count: count, all: all);
}

/// What a title remembers of it: not the whole count, for more may come.
int chaptersOut(Node n) =>
    ((n.data['out'] as Map?)?['n'] as num?)?.toInt() ?? 0;
String chaptersOutBy(Node n) => '${(n.data['out'] as Map?)?['by'] ?? ''}';
DateTime? chaptersOutAt(Node n) =>
    DateTime.tryParse('${(n.data['out'] as Map?)?['at'] ?? ''}');

void setChaptersOut(Node n, int count, {String by = '', DateTime? at}) {
  if (count <= 0) {
    n.data.remove('out');
  } else {
    n.data['out'] = {
      'n': count,
      if (by.isNotEmpty) 'by': by,
      'at': ?at?.toIso8601String(),
    };
  }
}
