/// Studios, authors, artists and translators by the scores of their works:
/// of three works with 5, 7 and 9 the one who made them has 7.
library;

import 'comic_name.dart' show manyAuthors;
import 'day_log.dart' show isSecret;
import 'models.dart';
import 'story.dart' show isStory;
import 'title_parts.dart' show isRead;
import 'vault.dart';

enum MakerRole {
  studio('Студии', 'Студия'),
  author('Авторы', 'Автор'),
  artist('Художники', 'Художник'),
  translator('Переводчики', 'Переводчик');

  final String many, one;
  const MakerRole(this.many, this.one);
}

class Maker {
  final MakerRole role;
  final String key, name;

  /// Best first, those without a score last.
  final List<Node> works;
  const Maker(this.role, this.key, this.name, this.works);

  Iterable<Node> get _rated => works.where((n) => n.rating > 0);
  int get rated => _rated.length;
  double get score =>
      rated == 0 ? 0 : _rated.fold(0, (a, n) => a + n.rating) / rated;

  /// For the order only: one work with a 10 does not go before ten with a 9.
  /// Each is given two more works of a [usual] score.
  double weighed(double usual) =>
      (_rated.fold(0, (a, n) => a + n.rating) + 2 * usual) / (rated + 2);
}

/// Who made [n], by role; a name written in several notes differently but for
/// case and signs is one.
List<(MakerRole, String)> makersOf(Node n) {
  final title = n.data['template'] == 'title', story = isStory(n);
  if (n.isFolder || !title && !story) return const [];
  Iterable<String> names(Object? v) => [
    for (final x in v is List ? v : '${v ?? ''}'.split(','))
      if ('$x'.trim() case final s when normTitle(s).isNotEmpty) s,
  ];
  final many = normTitle(manyAuthors);
  return [
    for (final s in names(n.data['author']))
      if (normTitle(s) != many)
        (story || isRead(n) ? MakerRole.author : MakerRole.studio, s),
    for (final s in names(n.data['artists'])) (MakerRole.artist, s),
    for (final s in names(n.data['translators'])) (MakerRole.translator, s),
  ];
}

/// All of them, or only those of [of]. What lies behind a password or is
/// hidden by age is not counted and not named.
List<Maker> makersIn(Vault v, {Node? of}) {
  final want = of == null
      ? null
      : {for (final (r, s) in makersOf(of)) (r, normTitle(s))};
  if (want != null && want.isEmpty) return const [];
  final works = <(MakerRole, String), List<Node>>{};
  final spelt = <(MakerRole, String), Map<String, int>>{};
  for (final n in v.all) {
    final made = makersOf(n);
    if (made.isEmpty) continue;
    final keys = {for (final (r, s) in made) (r, normTitle(s)): s}
      ..removeWhere((k, _) => want != null && !want.contains(k));
    if (keys.isEmpty || v.isHidden(n) || v.isClosed(n) || isSecret(v, n)) {
      continue;
    }
    for (final MapEntry(key: k, value: s) in keys.entries) {
      (works[k] ??= []).add(n);
      (spelt[k] ??= {}).update(s, (c) => c + 1, ifAbsent: () => 1);
    }
  }
  return [
    for (final MapEntry(key: k, value: l) in works.entries)
      Maker(
        k.$1,
        k.$2,
        spelt[k]!.entries.reduce((a, b) => b.value > a.value ? b : a).key,
        l..sort((a, b) {
          final c = b.shownRating - a.shownRating;
          return c != 0 ? c : a.displayTitle.compareTo(b.displayTitle);
        }),
      ),
  ];
}

enum MakerOrder {
  score('По оценке'),
  works('По числу работ'),
  name('По имени');

  final String label;
  const MakerOrder(this.label);
}

/// Those without a single score go last in the order by it.
List<Maker> sortMakers(List<Maker> list, MakerOrder by) {
  final rated = list.where((m) => m.rated > 0).toList();
  final usual = rated.isEmpty
      ? 0.0
      : rated.fold(0.0, (a, m) => a + m.score) / rated.length;
  int name(Maker a, Maker b) =>
      a.name.toLowerCase().compareTo(b.name.toLowerCase());
  return [...list]..sort((a, b) {
    final c = switch (by) {
      MakerOrder.score =>
        (a.rated > 0) != (b.rated > 0)
            ? (a.rated > 0 ? -1 : 1)
            : b.weighed(usual).compareTo(a.weighed(usual)),
      MakerOrder.works => b.works.length - a.works.length,
      MakerOrder.name => 0,
    };
    return c != 0 ? c : name(a, b);
  });
}

/// «7», «7,3».
String scoreWords(double s) {
  final t = s.toStringAsFixed(1);
  return (t.endsWith('.0') ? t.substring(0, t.length - 2) : t).replaceAll(
    '.',
    ',',
  );
}
