import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/episodes.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/title_parts.dart';
import 'package:notty/data/year_summary.dart';
import 'package:notty/ui/screens/stats_screen.dart';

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
}
