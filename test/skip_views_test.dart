import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/episodes.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/title_parts.dart';
import 'package:notty/ui/navigation.dart';

import 'fakes.dart';

Finder _vertical() => find
    .byWidgetPredicate(
      (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
    )
    .first;

Future<void> _show(WidgetTester tester, Finder f) async {
  await tester.scrollUntilVisible(f, 200, scrollable: _vertical());
  await tester.pumpAndSettle();
  unawaited(Scrollable.ensureVisible(tester.element(f), alignment: 0.4));
  await tester.pumpAndSettle();
}

Future<void> _settle(WidgetTester tester) async {
  await pumpIo(tester);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('fillers pasted as a list and not watched', (tester) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final t = (await tester.runAsync(
      () =>
          v.createNode(NodeType.note, null, title: 'Наруто', template: 'title'),
    ))!;
    t.data.addAll({'kind': 'Аниме', 'count': 30});
    await tester.runAsync(() => v.save(t));
    await tester.pumpAndSettle();
    unawaited(openNode(tester.element(find.byType(Scaffold).first), t));
    await _settle(tester);

    await _show(tester, find.byKey(const Key('markFillers')));
    await tester.tap(find.byKey(const Key('markFillers')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('fillerList')), '5-8, 12-13');
    await tester.tap(find.byKey(const Key('fillerSkip')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('fillerOn')));
    await _settle(tester);
    expect(episodeStats(t).fillers, 6);
    expect(skippedLeft(t), 6);
    expect(find.byKey(const Key('skippedCount')), findsOneWidget);

    // A skipped one opens its card; «не буду смотреть» off there.
    await _show(tester, find.byKey(const Key('ep_5')));
    await tester.tap(find.byKey(const Key('ep_5')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('epSkip')), findsOneWidget);
    await tester.tap(find.byKey(const Key('epSkip')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('epSave')));
    await _settle(tester);
    expect(skippedLeft(t), 5);
  });

  testWidgets('parts by release and by kind, story apart from extras', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final t = (await tester.runAsync(
      () => v.createNode(NodeType.note, null, title: 'Блич', template: 'title'),
    ))!;
    t.data['kind'] = 'Аниме';
    applyParts(t, [
      TitlePart(count: 4, year: '2004'),
      TitlePart(count: 4, year: '2022'),
      TitlePart(kind: 'Фильм', count: 1, year: '2006'),
      TitlePart(kind: 'OVA / спешл', count: 1, year: '2010'),
    ]);
    markWatched(t, 1, 4, day: '2026-12-10');
    await tester.runAsync(() => v.save(t));
    await tester.pumpAndSettle();
    unawaited(openNode(tester.element(find.byType(Scaffold).first), t));
    await _settle(tester);

    await _show(tester, find.byKey(const Key('storyLine')));
    expect(
      tester.widget<Text>(find.byKey(const Key('storyLine'))).data,
      // A film is the story; an OVA is a доп.
      'основная история 44% · допы 0 из 1',
    );
    await tester.tap(find.byKey(const Key('partsByYear')));
    await tester.pumpAndSettle();
    // The film (2006) before the second season (2022).
    final film = tester.getTopLeft(find.text('Фильм').first).dy;
    final second = tester.getTopLeft(find.text('2 сезон').first).dy;
    expect(film, lessThan(second));

    await tester.tap(find.byKey(const Key('partsByKind')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('kindGroup_main')), findsOneWidget);
    expect(find.text('ФИЛЬМЫ · 0 из 1'), findsOneWidget);
  });

  testWidgets('no «По выходу» when the parts are in release order already', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final t = (await tester.runAsync(
      () =>
          v.createNode(NodeType.note, null, title: 'Тайтл', template: 'title'),
    ))!;
    t.data['kind'] = 'Аниме';
    applyParts(t, [
      TitlePart(count: 4, year: '2004'),
      TitlePart(kind: 'Фильм', count: 1, year: '2006'),
    ]);
    await tester.runAsync(() => v.save(t));
    await tester.pumpAndSettle();
    unawaited(openNode(tester.element(find.byType(Scaffold).first), t));
    await _settle(tester);
    await _show(tester, find.byKey(const Key('partsByOrder')));
    expect(find.byKey(const Key('partsByYear')), findsNothing);
    expect(find.byKey(const Key('partsByKind')), findsOneWidget);
  });

  testWidgets('hold and slide marks several episodes, again unmarks', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final t = (await tester.runAsync(
      () =>
          v.createNode(NodeType.note, null, title: 'Сериал', template: 'title'),
    ))!;
    t.data.addAll({'kind': 'Аниме', 'count': 12});
    await tester.runAsync(() => v.save(t));
    await tester.pumpAndSettle();
    unawaited(openNode(tester.element(find.byType(Scaffold).first), t));
    await _settle(tester);

    Future<void> slide(int a, int b) async {
      await _show(tester, find.byKey(Key('ep_$a')));
      final g = await tester.startGesture(
        tester.getCenter(find.byKey(Key('ep_$a'))),
      );
      await tester.pump(const Duration(milliseconds: 700));
      final from = tester.getCenter(find.byKey(Key('ep_$a')));
      final to = tester.getCenter(find.byKey(Key('ep_$b')));
      for (var k = 1; k <= 8; k++) {
        await g.moveTo(Offset.lerp(from, to, k / 8)!);
        await tester.pump(const Duration(milliseconds: 16));
      }
      await g.up();
      await _settle(tester);
    }

    await slide(1, 5);
    expect(watchedTotal(t), 5);
    expect(t.diary.single.from, 1);
    expect(t.diary.single.to, 5);
    await slide(2, 3);
    expect(isWatched(t, 2), isFalse);
    expect(isWatched(t, 4), isTrue);

    // Hold without sliding: the episode's card.
    final g = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('ep_7'))),
    );
    await tester.pump(const Duration(milliseconds: 700));
    await g.up();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('epSave')), findsOneWidget);
  });

  testWidgets('«Сегодня посмотрел»: across titles, another day, unmark', (
    tester,
  ) async {
    episodeClock = () => DateTime(2026, 12, 14, 20);
    addTearDown(() => episodeClock = DateTime.now);
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    Future<Node> title(String name) async {
      final t = (await tester.runAsync(
        () => v.createNode(NodeType.note, null, title: name, template: 'title'),
      ))!;
      t.data.addAll({'kind': 'Аниме', 'count': 12});
      return t;
    }

    final a = await title('Блич');
    final b = await title('Кагуя');
    markWatched(a, 1, 3);
    markWatched(b, 1, 2);
    markWatched(b, 3, 3, day: '2026-12-13');
    await tester.runAsync(() async {
      await v.save(a);
      await v.save(b);
    });
    await tester.pumpAndSettle();
    // From the home screen: «сегодня 5 ✓» over «Продолжить».
    expect(find.text('сегодня 5 ✓'), findsOneWidget);
    await tester.tap(find.byKey(const Key('stripToday')));
    await _settle(tester);
    expect(find.text('Сегодня посмотрел'), findsOneWidget);
    expect(find.text('5 серий · 2 тайтла'), findsOneWidget);

    // Блич was yesterday, not today.
    await tester.tap(find.byKey(Key('dayMenu_${a.id}_1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('dayMove')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('watchYesterday')));
    await _settle(tester);
    expect(watchSpanOf(a, 1, 3), ('2026-12-13', '2026-12-13'));
    expect(find.text('2 серии · 1 тайтл'), findsOneWidget);

    // Кагуя 1–2 marked by mistake.
    await tester.tap(find.byKey(Key('dayMenu_${b.id}_1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('dayUnwatch')));
    await _settle(tester);
    expect(isWatched(b, 1), isFalse);
    expect(isWatched(b, 3), isTrue);
    expect(find.byKey(const Key('dayEmpty')), findsOneWidget);

    await tester.tap(find.byKey(const Key('dayPrev')));
    await tester.pumpAndSettle();
    expect(find.text('Вчера посмотрел'), findsOneWidget);
    expect(find.text('4 серии · 2 тайтла'), findsOneWidget);
  });
}
