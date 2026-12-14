import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/episodes.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/templates.dart';
import 'package:notty/data/title_parts.dart';
import 'package:notty/ui/navigation.dart';
import 'package:notty/ui/screens/editor_screen.dart';

import 'fakes.dart';

Finder get _list => find
    .descendant(
      of: find.byType(EditorScreen),
      matching: find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      ),
    )
    .first;

Future<void> _go(WidgetTester tester, String key) async {
  final f = find.byKey(Key(key));
  if (f.evaluate().isEmpty) {
    await tester.scrollUntilVisible(f, 200, scrollable: _list);
  }
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
  await tester.tap(f);
  await pumpIo(tester);
  await tester.pumpAndSettle();
}

void main() {
  test('rewatch keeps the first time; diary knows which time', () {
    episodeClock = () => DateTime(2026, 12, 13);
    addTearDown(() => episodeClock = DateTime.now);
    final t = Node(id: 't', type: NodeType.note, title: 'Кагуя')
      ..data['template'] = 'title';
    setProgressTotal(t, 12);
    t.setEpisode(3, EpisodeMark(rating: 9));
    markWatched(t, 1, 12, day: '2020-03-01');
    t.data['rating'] = 8;
    expect(t.diary.single.day, '2020-03-01');
    expect(t.timesWatched, 1);

    startRewatch(t);
    expect(progressOf(t).done, 0);
    expect(t.viewNo, 2);
    expect(t.pastViews.single.from, '2020-03-01');
    expect(t.pastViews.single.rating, 8);
    expect(t.pastViews.single.count, 12);
    expect(t.episodeMarks[3]!.rating, 9); // ratings stay

    toggleWatched(t, 1);
    expect(t.diary.last.view, 2);
    expect(t.diary.last.day, '2026-12-13');
    expect(t.timesWatched, 2);

    // "Long ago": watched, but not in the diary.
    markWatched(t, 2, 12, day: '');
    expect(t.diary.length, 2);
    expect(progressOf(t).done, 12);
  });

  testWidgets('when watched, rewatch, part screen', (tester) async {
    episodeClock = () => DateTime(2026, 12, 13);
    addTearDown(() => episodeClock = DateTime.now);
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final t = await io(tester, () async {
      final t = await v.createNode(
        NodeType.note,
        null,
        title: 'Кагуя',
        template: 'title',
      );
      applyParts(t, [TitlePart(count: 12), TitlePart(count: 13)]);
      await v.save(t);
      return t;
    });
    await tester.pumpAndSettle();
    unawaited(openNode(tester.element(find.byType(Scaffold).last), t));
    for (var i = 0; i < 6; i++) {
      await pumpIo(tester);
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();

    // A whole season: "when?" — yesterday.
    // The first season is open already (the next episode is there).
    await _go(tester, 'seasonAll_0');
    expect(find.text('Когда смотрел?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('watchYesterday')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(v.get(t.id)!.diary.single.day, '2026-12-12');

    // The diary line moves to another day: long ago = out of the diary.
    await _go(tester, 'diary_0');
    await tester.tap(find.byKey(const Key('diaryDelete')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(v.get(t.id)!.diary, isEmpty);
    expect(progressOf(v.get(t.id)!).done, 12);

    // Status "Просмотрено": the rest, long ago.
    await tester.drag(_list, const Offset(0, 3000));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('statusChip')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('status_Завершено')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('watchLongAgo')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(progressOf(v.get(t.id)!).done, 25);
    expect(v.get(t.id)!.diary, isEmpty);

    // Watched it once more before: into the history.
    await _go(tester, 'tradition');
    await tester.tap(find.byKey(const Key('tradMonth_12')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(v.get(t.id)!.data['tradition'], 12);
    expect(find.text('Традиция: каждый год в декабре'), findsOneWidget);
    await _go(tester, 'rewatch');
    await tester.tap(find.byKey(const Key('rewatchPast')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('watchLongAgo')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sheetRate_7')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sheetRateOk')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(v.get(t.id)!.pastViews.single.rating, 7);
    expect(find.text('Просмотрено ×2'), findsOneWidget);

    // And now again for real.
    await _go(tester, 'rewatch');
    await tester.tap(find.byKey(const Key('rewatchNow')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(progressOf(v.get(t.id)!).done, 0);
    expect(v.get(t.id)!.pastViews.length, 2);
    expect(find.text('ПЕРЕСМАТРИВАЮ · 3-Й РАЗ'), findsOneWidget);

    // The part screen: score by digits, a rewatch of this season.
    await _go(tester, 'part_0');
    expect(find.text('Часть'), findsOneWidget);
    await tester.tap(find.byKey(const Key('partRate_8')));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('partRewatch')));
    await tester.tap(find.byKey(const Key('partRewatch')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('watchToday')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('partSave')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    final p = v.get(t.id)!.titleParts.first;
    expect(p.rating, 8);
    expect(p.rewatches, ['2026-12-13']);

    // Another rewatch, then just back (no «ГОТОВО»): it is kept too.
    await _go(tester, 'part_0');
    await tester.ensureVisible(find.byKey(const Key('partTimesMore')));
    await tester.tap(find.byKey(const Key('partTimesMore')));
    await tester.pump();
    await tester.binding.handlePopRoute();
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(find.text('Часть'), findsNothing);
    expect(v.get(t.id)!.titleParts.first.rewatches, ['2026-12-13', '']);
    expect(v.get(t.id)!.titleParts.first.rating, 8);

    // Both rewatches of the season are in the title's diary too.
    final rows = find.byWidgetPredicate(
      (w) =>
          w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith('diaryRewatch_0_'),
    );
    expect(rows, findsNWidgets(2));
    expect(find.textContaining('· 2-й раз'), findsWidgets);
    expect(find.textContaining('· 3-й раз'), findsWidgets);
  });
}
