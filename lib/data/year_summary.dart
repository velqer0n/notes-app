import 'episodes.dart';
import 'models.dart';
import 'templates.dart';
import 'title_parts.dart';

/// «Итоги года»: what was watched in one year, from the diary and the
/// history of rewatches.
class YearSummary {
  final int year;
  int episodes = 0;
  final Set<String> days = {};
  final Map<int, int> byMonth = {}; // 1–12 → episodes
  final Map<String, int> genres = {};
  final List<Node> finished = [];
  final List<Node> rewatched = [];
  final List<Node> started = [];
  final Set<Node> touched = {};
  String busiestDay = '';
  int busiestCount = 0;
  YearSummary(this.year);

  /// About 24 minutes an episode.
  int get hours => (episodes * 24 / 60).round();

  List<Node> get best {
    final l = [
      for (final n in {...finished, ...rewatched})
        if (n.rating > 0) n,
    ]..sort((a, b) => b.shownRating.compareTo(a.shownRating));
    return l.take(5).toList();
  }
}

bool _isTitle(Node n) =>
    n.type == NodeType.note && n.data['template'] == 'title';

/// Years that have anything in the diary, newest first.
List<int> summaryYears(Iterable<Node> all) {
  final ys = <int>{};
  for (final n in all.where(_isTitle)) {
    for (final e in n.diary) {
      final y = int.tryParse(e.day.length >= 4 ? e.day.substring(0, 4) : '');
      if (y != null) ys.add(y);
    }
    for (final v in n.pastViews) {
      final y = int.tryParse(v.to.length >= 4 ? v.to.substring(0, 4) : '');
      if (y != null) ys.add(y);
    }
  }
  return ys.toList()..sort((a, b) => b.compareTo(a));
}

/// Kinds of titles shown apart in «Итоги»: anime, films, books…
const summaryGroups = <String, Set<String>>{
  'Аниме': {'Аниме'},
  'Фильмы': {'Фильм', 'Мультфильм'},
  'Сериалы': {'Сериал'},
  'Дорамы': {'Дорама'},
  'Манга': {'Манга', 'Манхва'},
  'Книги': {'Книга', 'Ранобэ'},
  'Фанфики': {'Фанфик'},
  'Игры': {'Игра'},
};

/// The group of [n] ('Другое' for the rest).
String summaryGroupOf(Node n) {
  final k = n.str('kind');
  for (final e in summaryGroups.entries) {
    if (e.value.contains(k)) return e.key;
  }
  return 'Другое';
}

/// Groups that have anything in [year], in the order above.
List<String> summaryGroupsIn(Iterable<Node> all, int year) {
  final y = '$year';
  final have = <String>{};
  for (final n in all.where(_isTitle)) {
    if (n.diary.any((e) => e.day.startsWith(y)) ||
        n.pastViews.any((v) => v.to.startsWith(y)) ||
        (currentSpan(n)?.$2.startsWith(y) ?? false)) {
      have.add(summaryGroupOf(n));
    }
  }
  return [
    for (final g in [...summaryGroups.keys, 'Другое'])
      if (have.contains(g)) g,
  ];
}

/// [group]: only titles of that group (null = all).
YearSummary yearSummary(Iterable<Node> all, int year, {String? group}) {
  final s = YearSummary(year);
  final y = '$year';
  final perDay = <String, int>{};
  for (final n in all.where(_isTitle)) {
    if (group != null && summaryGroupOf(n) != group) continue;
    final entries = n.diary.where((e) => e.day.startsWith(y)).toList();
    var eps = 0;
    for (final e in entries) {
      eps += e.count;
      // Rough dates (a month, a year) count in the year, not as days.
      if (e.day.length == 10) {
        s.days.add(e.day);
        perDay[e.day] = (perDay[e.day] ?? 0) + e.count;
      }
      final m = e.day.length >= 7
          ? int.tryParse(e.day.substring(5, 7)) ?? 0
          : 0;
      if (m > 0) s.byMonth[m] = (s.byMonth[m] ?? 0) + e.count;
    }
    if (eps > 0) {
      s.episodes += eps;
      s.touched.add(n);
      for (final g in (n.data['genres'] as List?) ?? const []) {
        s.genres['$g'] = (s.genres['$g'] ?? 0) + eps;
      }
      // Its first episode ever in this year: started this year.
      final first = n.diary
          .where((e) => e.day.isNotEmpty && e.view == 1)
          .map((e) => e.day)
          .fold<String?>(
            null,
            (a, d) => a == null || d.compareTo(a) < 0 ? d : a,
          );
      if (first != null && first.startsWith(y)) s.started.add(n);
    }
    // Finished this time through, in this year.
    final total = progressOf(n).total;
    final span = currentSpan(n);
    final doneNow =
        total > 0 &&
        watchedTotal(n) >= total &&
        (span?.$2.startsWith(y) ?? false);
    final views = n.pastViews;
    final firstTime =
        (doneNow && n.viewNo == 1) ||
        (views.isNotEmpty && views.first.to.startsWith(y));
    final again =
        (doneNow && n.viewNo > 1) ||
        views.skip(1).any((v) => v.to.startsWith(y)) ||
        // A season or film rewatched on its own counts too.
        (n.data['tparts'] is List &&
            n.titleParts.any((p) => p.rewatches.any((d) => d.startsWith(y))));
    if (firstTime) s.finished.add(n);
    if (again) s.rewatched.add(n);
    if (firstTime || again) s.touched.add(n);
  }
  for (final e in perDay.entries) {
    if (e.value > s.busiestCount) {
      s.busiestCount = e.value;
      s.busiestDay = e.key;
    }
  }
  return s;
}
