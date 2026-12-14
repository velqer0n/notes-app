import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/episodes.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/period_stats.dart';
import 'package:notty/data/vault.dart';
import 'package:notty/ui/screens/stats_screen.dart';

import 'fakes.dart';
import 'helpers.dart';

void main() {
  tearDown(() => episodeClock = DateTime.now);

  Future<Node> title(Vault v, String name, {String kind = 'Аниме'}) async {
    final t = await v.createNode(
      NodeType.note,
      null,
      title: name,
      template: 'title',
    );
    t.data.addAll({'kind': kind, 'count': 400});
    return t;
  }

  test('week, month, year, all: from the diaries, rough dates too', () async {
    final (_, v) = await newVault();
    final bleach = await title(v, 'Блич');
    final manga = await title(v, 'Кагуя', kind: 'Манга');
    markWatched(bleach, 1, 10, day: '2026-12-14'); // Monday
    markWatched(bleach, 11, 12, day: '2026-12-13'); // Sunday before
    markWatched(bleach, 13, 20, day: '2026-11'); // just the month
    markWatched(manga, 1, 30, day: '2026-12-15');
    markWatched(bleach, 21, 21, day: '2025-03-01');

    final at = DateTime(2026, 12, 16);
    final w = periodStats([bleach, manga], Period.week, at);
    expect((w.from, w.to), ('2026-12-14', '2026-12-21'));
    expect(w.watched, 10);
    expect(w.read, 30);
    expect(w.days, {'2026-12-14', '2026-12-15'});
    expect(w.buckets.length, 7);
    expect(w.bestDay, '2026-12-15');
    expect(w.titles.first.$1, manga);

    final m = periodStats([bleach, manga], Period.month, at);
    expect(m.watched, 12);
    expect(m.buckets.length, 31);
    final nov = periodStats([bleach, manga], Period.month, DateTime(2026, 11));
    expect(nov.watched, 8, reason: 'a month-only date counts in its month');
    expect(nov.days, isEmpty);

    final y = periodStats([bleach, manga], Period.year, at);
    expect(y.watched, 20);
    expect(y.buckets['2026-11'], 8);
    expect(y.buckets['2026-12'], 42);

    final all = periodStats([bleach, manga], Period.all, at);
    expect(all.total, 51);
    expect(all.buckets.keys, ['2025', '2026']);

    expect(shiftPeriod(Period.month, at, -1), DateTime(2026, 11));
    expect(
      periodBounds(Period.week, shiftPeriod(Period.week, at, -1)).$1,
      '2026-12-07',
    );

    final r = records([bleach, manga]);
    expect((r.day, r.dayCount), ('2026-12-15', 30));
    expect((r.month, r.monthCount), ('2026-12', 42));
    expect((r.year, r.yearCount), (2026, 50));
    expect(r.streak, 3);
    expect(r.binge!.$1, manga);
  });

  testWidgets('stats screen: periods, arrows, records', (tester) async {
    episodeClock = () => DateTime(2026, 12, 16, 12);
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    await tester.runAsync(() async {
      final t = await title(v, 'Блич');
      markWatched(t, 1, 10, day: '2026-12-14');
      markWatched(t, 11, 15, day: '2026-11-02');
      await v.save(t);
    });
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.byType(Scaffold).first))
        .push(MaterialPageRoute(builder: (_) => const StatsScreen()));
    await tester.pumpAndSettle();

    String tile(String key) => (tester.widget<Text>(
      find
          .descendant(of: find.byKey(Key(key)), matching: find.byType(Text))
          .first,
    )).data!;

    expect(find.text('Декабрь 2026'), findsOneWidget);
    expect(tile('statsEpisodes'), '10');
    await tester.tap(find.byKey(const Key('statsPrev')));
    await tester.pumpAndSettle();
    expect(find.text('Ноябрь 2026'), findsOneWidget);
    expect(tile('statsEpisodes'), '5');

    await tester.tap(find.byKey(const Key('statsYear')));
    await tester.pumpAndSettle();
    expect(tile('statsEpisodes'), '15');
    // A month's column opens that month.
    await tester.tap(find.byKey(const Key('statsCol_2026-11')));
    await tester.pumpAndSettle();
    expect(find.text('Ноябрь 2026'), findsOneWidget);

    await tester.tap(find.byKey(const Key('statsAll')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('statsPeriod')), findsOneWidget);
    expect(find.text('Всё время'), findsNWidgets(2));
    expect(find.byKey(const Key('statsRecords')), findsOneWidget);
  });
}
