import 'models.dart';
import 'templates.dart';
import 'vault.dart';

/// Numbers for the "Статистика" screen.
class Stats {
  int notes = 0;
  int folders = 0;
  int accounts = 0;
  int people = 0;
  int characters = 0;
  int groups = 0;
  int recipes = 0;
  int tops = 0;
  int relations = 0;

  /// Titles by kind ("Аниме" → 12).
  final Map<String, int> byKind = {};

  /// Titles by status.
  final Map<String, int> byStatus = {};

  /// Average rating by group ("Аниме", "Персонаж"…; only rated notes count).
  final Map<String, double> avgRating = {};

  /// Most frequent genres, most common first.
  List<MapEntry<String, int>> genres = [];

  /// Rating 1..10 → how many notes of any kind have it.
  final Map<int, int> ratingSpread = {};
  int episodes = 0;
  int gameHours = 0;
  List<Node> best = [];

  int get titles => byKind.values.fold(0, (a, b) => a + b);
}

Stats computeStats(Vault v) {
  final s = Stats();
  final ratingSum = <String, int>{};
  final ratingCount = <String, int>{};
  final genres = <String, int>{};
  final rated = <Node>[];
  for (final n in v.all) {
    if (v.isHidden(n) || v.isClosed(n)) continue;
    s.relations += n.relationTargetIds.length;
    switch (n.type) {
      case NodeType.folder:
        s.folders++;
        continue;
      case NodeType.account:
        s.accounts++;
      case NodeType.person:
        s.people++;
      case NodeType.note || NodeType.checklist:
        break;
    }
    s.notes++;
    // Every rated note counts: titles, characters, recipes, places…
    if (n.rating > 0) {
      rated.add(n);
      final g = ratingGroup(n);
      ratingSum[g] = (ratingSum[g] ?? 0) + n.rating;
      ratingCount[g] = (ratingCount[g] ?? 0) + 1;
      s.ratingSpread.update(n.shownRating, (x) => x + 1, ifAbsent: () => 1);
    }
    switch (n.template?.id) {
      case 'character':
        s.characters++;
      case 'group':
        s.groups++;
      case 'recipe':
        s.recipes++;
      case 'top' || 'tier':
        s.tops++;
      case 'title':
        final kind = n.str('kind').isEmpty ? 'Без типа' : n.str('kind');
        s.byKind[kind] = (s.byKind[kind] ?? 0) + 1;
        final status = n.str('status');
        if (status.isNotEmpty) {
          s.byStatus[status] = (s.byStatus[status] ?? 0) + 1;
        }
        for (final g in n.fieldValues(
          const TemplateField('genres', '', FieldKind.tags),
        )) {
          genres[g] = (genres[g] ?? 0) + 1;
        }
        final p = progressOf(n);
        // A finished title without progress counts as fully watched.
        s.episodes += p.done > 0
            ? p.done
            : (status == 'Завершено' ? p.total : 0);
        if (kind == 'Игра') {
          s.gameHours += int.tryParse(n.str('hours')) ?? 0;
        }
    }
  }
  for (final k in ratingSum.keys) {
    s.avgRating[k] = ratingSum[k]! / ratingCount[k]!;
  }
  s.genres = genres.entries.toList()
    ..sort((a, b) {
      final c = b.value.compareTo(a.value);
      return c != 0 ? c : a.key.compareTo(b.key);
    });
  rated.sort((a, b) {
    final c = b.shownRating.compareTo(a.shownRating);
    return c != 0 ? c : b.updatedAt.compareTo(a.updatedAt);
  });
  s.best = rated.take(10).toList();
  return s;
}

/// What a rated note is grouped under: a title's type ("Аниме"), otherwise
/// its template ("Персонаж", "Рецепт"…).
String ratingGroup(Node n) {
  final t = n.template;
  if (t == null) return 'Заметки';
  if (t.id == 'title') return n.str('kind').isEmpty ? 'Тайтл' : n.str('kind');
  return t.name;
}
