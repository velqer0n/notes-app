import 'episodes.dart';
import 'models.dart';
import 'templates.dart';
import 'title_parts.dart';

/// Something coming out: a weekly episode of an ongoing title, or an
/// announced part with its day.
class Release {
  final Node title;

  /// «12 серия», «2 сезон», «Фильм».
  final String what;

  /// The day, with the time when known (00:00 = just the day).
  final DateTime at;

  /// A weekly episode (it comes again next week).
  final bool weekly;

  const Release(this.title, this.what, this.at, {this.weekly = false});

  bool get hasTime => at.hour != 0 || at.minute != 0;

  /// The text for a calendar event.
  String get eventTitle => '${title.displayTitle} — $what';
}

const _quiet = {'Брошено', 'Завершено', 'Отложено'};

String _day(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

/// What comes out between [from] and [days] days after it (by day), the
/// soonest first: ongoing titles being watched and announced parts.
List<Release> upcomingReleases(
  Iterable<Node> all,
  DateTime from, {
  int days = 1,
}) {
  final first = DateTime(from.year, from.month, from.day);
  final last = first.add(Duration(days: days));
  final out = <Release>[];
  for (final n in all) {
    if (n.data['template'] != 'title') continue;
    if (_quiet.contains(n.str('status'))) continue;
    final airs = nextAiring(n, first);
    if (airs != null && airs.isBefore(last)) {
      final ep = progressOf(n).total + 1;
      final word = isRead(n) ? 'глава' : 'серия';
      out.add(Release(n, '$ep $word', airs, weekly: true));
    }
    for (final p in n.titleParts) {
      final d = DateTime.tryParse(p.out);
      if (d == null || d.isBefore(first) || !d.isBefore(last)) continue;
      out.add(Release(n, partLabel(n, p), d));
    }
  }
  out.sort((a, b) => a.at.compareTo(b.at));
  return out;
}

/// What comes out on [day].
List<Release> releasesOn(Iterable<Node> all, DateTime day) =>
    upcomingReleases(all, day);

/// yyyy-MM-dd of [d], for the «seen today» mark.
String releaseDay(DateTime d) => _day(d);
