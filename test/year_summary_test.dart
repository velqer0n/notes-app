import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/episodes.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/title_parts.dart';
import 'package:notty/data/year_summary.dart';
import 'package:notty/ui/screens/stats_screen.dart';
import 'package:notty/ui/screens/year_screen.dart';

import 'fakes.dart';

Node _title(String id, String name, List<String> genres) {
  final n = Node(id: id, type: NodeType.note, title: name);
  n.data['template'] = 'title';
  n.data['genres'] = genres;
  return n;
}

void main() {
  test('year summary: episodes, finished, rewatched, months', () {
    final a = _title('a', 'Кагуя', ['Комедия']);
    applyParts(a, [TitlePart(count: 4)]);
    markWatched(a, 1, 4, day: '2025-03-01');
    a.data['rating'] = 9;
    startRewatch(a);
    markWatched(a, 1, 2, day: '2026-02-10');
    markWatched(a, 3, 4, day: '2026-02-11');

    final b = _title('b', 'Блич', ['Экшен']);
    applyParts(b, [TitlePart(count: 10)]);
    markWatched(b, 1, 6, day: '2026-05-04');

    expect(summaryYears([a, b]), [2026, 2025]);
    final s = yearSummary([a, b], 2026);
    expect(s.episodes, 10);
    expect(s.days, hasLength(3));
    expect(s.byMonth, {2: 4, 5: 6});
    expect(s.rewatched, [a]);
    expect(s.finished, isEmpty);
    expect(s.started, [b]);
    expect(s.busiestCount, 6);
    expect(s.genres['Экшен'], 6);

    final old = yearSummary([a, b], 2025);
    expect(old.finished, [a]);
    expect(old.episodes, 4);
  });

  test('rough dates: a month counts in the month, a year only in the year', () {
    final a = _title('a', 'Атака титанов', ['Экшен']);
    applyParts(a, [TitlePart(count: 25)]);
    markWatched(a, 1, 2, day: '2025-01');
    markWatched(a, 3, 20, day: '2025-02');
    markWatched(a, 21, 25, day: '2025');
    final s = yearSummary([a], 2025);
    expect(s.episodes, 25);
    expect(s.byMonth, {1: 2, 2: 18});
    expect(s.days, isEmpty);
    expect(s.busiestDay, '');
    expect(s.finished, [a]);
    expect(summaryYears([a]), [2025]);
  });

  testWidgets('year screen from statistics', (tester) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    await io(tester, () async {
      final t = await v.createNode(
        NodeType.note,
        null,
        title: 'Кагуя',
        template: 'title',
      );
      applyParts(t, [TitlePart(count: 3)]);
      markWatched(t, 1, 3, day: '2026-04-02');
      t.data['rating'] = 10;
      await v.save(t);
    });
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.byType(Scaffold).last))
        .push(MaterialPageRoute(builder: (_) => const StatsScreen()));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('yearSummary')));
    await tester.pumpAndSettle();
    expect(find.text('Итоги 2026'), findsOneWidget);
    expect(find.text('Лучшее за год'), findsOneWidget);
    expect(find.text('Досмотрел'), findsOneWidget);
    expect(find.byKey(const Key('yearRecord')), findsOneWidget);
  });

  testWidgets('year by kind, lists behind the numbers, not from the bin', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    late Node anime, fic;
    await io(tester, () async {
      Future<Node> title(String name, String kind, int n) async {
        final t = await v.createNode(
          NodeType.note,
          null,
          title: name,
          template: 'title',
        );
        t.data['kind'] = kind;
        applyParts(t, [TitlePart(count: n)]);
        markWatched(t, 1, n, day: '2026-04-02');
        t.data['rating'] = 9;
        await v.save(t);
        return t;
      }

      anime = await title('Кагуя', 'Аниме', 3);
      fic = await title('Фанфик про Кагую', 'Фанфик', 5);
      // An old copy in the bin: not in the summary.
      final old = await title('Кагуя (старая)', 'Аниме', 2);
      await v.trash(old.id);
    });
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.byType(Scaffold).last))
        .push(MaterialPageRoute(builder: (_) => const YearScreen()));
    await tester.pumpAndSettle();
    expect(find.text('Кагуя (старая)'), findsNothing);
    expect(find.byKey(const Key('yearGroup_Аниме')), findsOneWidget);

    await tester.tap(find.byKey(const Key('yearGroup_Фанфики')));
    await tester.pumpAndSettle();
    expect(find.text('Глав'), findsOneWidget);
    expect(find.text('Дочитано'), findsOneWidget);
    expect(find.text('Кагуя'), findsNothing);

    await tester.tap(find.byKey(const Key('yearFinished')));
    await tester.pumpAndSettle();
    expect(find.text('Дочитано в 2026 · фанфики'), findsOneWidget);
    expect(find.byKey(const Key('pickedGrid')), findsOneWidget);
    expect(find.text(fic.displayTitle), findsWidgets);
    expect(find.text(anime.displayTitle), findsNothing);
  });
}
