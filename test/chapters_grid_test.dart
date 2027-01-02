import 'dart:async';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/episodes.dart';
import 'package:notty/data/manga.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/title_parts.dart';
import 'package:notty/ui/app_scope.dart';
import 'package:notty/ui/navigation.dart';

import 'fakes.dart';

void main() {
  testWidgets('a manga says the same everywhere on its screen', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    t.view.physicalSize = const Size(800, 6000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final v = app.vault;
    final n = await io(t, () async {
      final n = await v.createNode(
        NodeType.note,
        null,
        title: 'Кит',
        template: 'title',
      );
      n.data['kind'] = 'Манга';
      setChapters(n, [
        for (var i = 1; i <= 30; i++)
          Chapter(id: 'c$i', att: 'a$i', number: '$i'),
      ]);
      setMangaPlace(n, (chapter: 'c1', page: 24, into: 0));
      await v.save(n);
      return n;
    });
    unawaited(openNode(t.element(find.byType(Scaffold).first), n));
    await pumpIo(t);
    await t.pumpAndSettle();
    expect(find.text('не начато'), findsNothing);
    expect(find.text('начато'), findsOneWidget);
    expect(find.textContaining('30 гл. · начато'), findsOneWidget);
    expect(find.textContaining('Касание — прочитано'), findsOneWidget);
    expect(find.byKey(const Key('ep_30')), findsOneWidget);

    // A circle ticked: the chapter itself is read.
    await t.tap(find.byKey(const Key('ep_1')));
    await pumpIo(t);
    await t.pumpAndSettle();
    expect(chaptersOf(v.get(n.id)!).first.read, isTrue);
  });

  Finder no(int i, String shown) =>
      find.descendant(of: find.byKey(Key('ep_$i')), matching: find.text(shown));

  testWidgets('the second fifty goes on from 51', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    t.view.physicalSize = const Size(800, 6000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final v = app.vault;
    final n = await io(t, () async {
      final n = await v.createNode(
        NodeType.note,
        null,
        title: 'Кит',
        template: 'title',
      );
      n.data['kind'] = 'Манга';
      setChapters(n, [
        for (var i = 1; i <= 86; i++)
          Chapter(id: 'c$i', att: 'a$i', number: '$i', read: i <= 50),
      ]);
      await v.save(n);
      return n;
    });
    unawaited(openNode(t.element(find.byType(Scaffold).first), n));
    await pumpIo(t);
    await t.pumpAndSettle();
    if (find.byKey(const Key('ep_51')).evaluate().isEmpty) {
      await t.tap(find.byKey(const Key('seasonOpen_1')));
      await t.pumpAndSettle();
    }
    expect(no(51, '51'), findsOneWidget);
    expect(no(86, '86'), findsOneWidget);
    expect(no(51, '1'), findsNothing);
  });

  Future<Node> opened(WidgetTester t, {int count = 30}) async {
    episodeClock = () => DateTime(2026, 12, 20);
    addTearDown(() => episodeClock = DateTime.now);
    final (app, _) = await startApp(t);
    await setupVault(t);
    t.view.physicalSize = const Size(800, 6000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final v = app.vault;
    final n = await io(t, () async {
      final n = await v.createNode(
        NodeType.note,
        null,
        title: 'Кит',
        template: 'title',
      );
      n.data['kind'] = 'Манга';
      setChapters(n, [
        for (var i = 1; i <= count; i++)
          Chapter(id: 'c$i', att: 'a$i', number: '$i'),
      ]);
      // Three leafed through today, apart from each other.
      markChapters(n, {'c20', 'c22', 'c24'}, true);
      await v.save(n);
      return n;
    });
    unawaited(openNode(t.element(find.byType(Scaffold).first), n));
    await pumpIo(t);
    await t.pumpAndSettle();
    return v.get(n.id)!;
  }

  Future<void> tap(WidgetTester t, String key) async {
    await t.tap(find.byKey(Key(key)));
    await pumpIo(t);
    await t.pumpAndSettle();
  }

  List<String> lines(Node n) => [
    for (final e in n.diary) '${e.day} ${e.from}-${e.to}',
  ];

  testWidgets('the ones before: asked when, the read ones keep their day', (
    t,
  ) async {
    final n = await opened(t);
    await tap(t, 'ep_25');
    await t.tap(find.text('ДА'));
    await t.pumpAndSettle();
    await tap(t, 'watchYesterday');
    expect(watchedIn(n, 1, 25), 25);
    expect(lines(n), [
      '2026-12-19 1-19',
      '2026-12-19 21-21',
      '2026-12-19 23-23',
      '2026-12-20 20-20',
      '2026-12-20 22-22',
      '2026-12-20 24-25',
    ]);
  });

  testWidgets('lines of the diary are changed together', (t) async {
    final n = await opened(t);
    await tap(t, 'diaryPick');
    await tap(t, 'diaryPickAll');
    await tap(t, 'diaryPickDo');
    await tap(t, 'diaryDate');
    await tap(t, 'watchYesterday');
    expect(lines(n), [
      '2026-12-19 20-20',
      '2026-12-19 22-22',
      '2026-12-19 24-24',
    ]);
    await tap(t, 'diaryPick');
    await tap(t, 'diary_0');
    await tap(t, 'diary_2');
    await tap(t, 'diaryPickDo');
    await tap(t, 'diaryUnwatch');
    expect(lines(n), ['2026-12-19 22-22']);
    expect(
      [
        for (final c in chaptersOf(n))
          if (c.read) c.number,
      ],
      ['22'],
    );
  });

  testWidgets('a slide over the read ones asks what to change', (t) async {
    final n = await opened(t);
    await tap(t, 'ep_21');
    final g = await t.startGesture(t.getCenter(find.byKey(const Key('ep_20'))));
    await t.pump(const Duration(milliseconds: 700));
    await g.moveTo(t.getCenter(find.byKey(const Key('ep_22'))));
    await t.pump();
    await g.up();
    await pumpIo(t);
    await t.pumpAndSettle();
    await tap(t, 'diaryDate');
    await tap(t, 'watchYesterday');
    expect(watchedIn(n, 20, 22), 3);
    expect(lines(n), ['2026-12-19 20-22', '2026-12-20 24-24']);
  });

  test('extras do not hold the title', () {
    final n = Node(id: 'n', type: NodeType.note)
      ..data['template'] = 'title'
      ..data['kind'] = 'Манга';
    setChapters(n, [
      for (var i = 1; i <= 3; i++) Chapter(id: 'c$i', att: 'a$i', number: '$i'),
      Chapter(id: 'x1', att: 'b1', name: 'Экстра'),
    ]);
    markChapters(n, {'c1', 'c2'}, true);
    expect(n.str('status'), 'В процессе');
    markChapters(n, {'c3'}, true);
    expect(n.str('status'), 'Завершено');
    markChapters(n, {'x1'}, true);
    markChapters(n, {'x1'}, false);
    expect(n.str('status'), 'Завершено');
    markChapters(n, {'c2'}, false);
    expect(n.str('status'), 'В процессе');
  });

  testWidgets('«Прочитано» with only extras left asks for no day', (t) async {
    final n = await opened(t, count: 24);
    await io(t, () async {
      setChapters(n, [
        ...chaptersOf(n),
        Chapter(id: 'x1', att: 'b1', name: 'Экстра'),
      ]);
      markChapters(n, {for (var i = 1; i <= 24; i++) 'c$i'}, true);
      n.data['status'] = 'В процессе';
      await t.element(find.byType(Scaffold).first).vault.save(n);
    });
    await t.pumpAndSettle();
    await tap(t, 'statusChip');
    await tap(t, 'status_Завершено');
    expect(find.byKey(const Key('watchToday')), findsNothing);
    expect(n.str('status'), 'Завершено');
    expect(chaptersOf(n).last.read, isFalse);
    await t.tap(find.text('ОТМЕТИТЬ'));
    await pumpIo(t);
    expect(chaptersOf(n).last.read, isTrue);
  });

  test('no tick left: no line left, earlier times through stay', () {
    Node made() => Node(id: 'n', type: NodeType.note)
      ..data['template'] = 'title'
      ..data['kind'] = 'Манга'
      ..data['count'] = 86;
    final n = made();
    setWatchDay(n, 77, 86, '2026-12-20');
    markRest(n, 1, 86, day: '2025-03');
    // A line about a number the title has no more.
    n.diary = [...n.diary, const DiaryEntry('2026-12-20', 90, 91)];
    unmarkWatched(n, 1, 50);
    unmarkWatched(n, 51, 86);
    expect(n.diary, isEmpty);

    final again = made();
    markWatched(again, 1, 86, day: '2025-03-01');
    startRewatch(again);
    markWatched(again, 1, 5, day: '2026-12-20');
    unmarkWatched(again, 1, 86);
    expect(lines(again), ['2025-03-01 1-86']);
    markWatched(again, 1, 5, day: '2026-12-20');
    unwatchDiary(again, {0});
    expect(watchedTotal(again), 5);
    expect(lines(again), ['2026-12-20 1-5']);
  });

  test('whatever was done before, unticking clears the diary', () {
    final r = Random(7);
    for (var k = 0; k < 300; k++) {
      final n = Node(id: 'n', type: NodeType.note)
        ..data['template'] = 'title'
        ..data['kind'] = 'Манга';
      setChapters(n, [
        for (var i = 1; i <= 86; i++)
          Chapter(id: 'c$i', att: 'a$i', number: '$i'),
      ]);
      for (var s = 0; s < 25; s++) {
        final a = 1 + r.nextInt(86), b = a + r.nextInt(87 - a);
        final day = '2026-12-${10 + r.nextInt(10)}';
        final was = tickedChapters(n);
        switch (r.nextInt(6)) {
          case 0:
            toggleWatched(n, a);
          case 1:
            markWatched(n, a, b, day: day);
          case 2:
            setWatchDay(n, a, b, day);
          case 3:
            markChapters(n, {'c$a', 'c$b'}, r.nextBool());
          case 4:
            markRest(n, a, b, day: day);
          default:
            unmarkWatched(n, a, b);
        }
        followTicks(n, was);
      }
      for (final (a, b) in [(1, 50), (51, 86)]) {
        final was = tickedChapters(n);
        unmarkWatched(n, a, b);
        followTicks(n, was);
        expect(
          n.diary.where((e) => e.from <= b && e.to >= a),
          isEmpty,
          reason: 'run $k',
        );
      }
    }
  });

  test('volumes of a manga go on, seasons begin anew', () {
    Node made(String kind, List<TitlePart> parts) {
      final n = Node(id: 'n', type: NodeType.note)
        ..data['template'] = 'title'
        ..data['kind'] = kind;
      n.titleParts = parts;
      return n;
    }

    List<TitlePart> parts() => [
      TitlePart(kind: 'Том', count: 10),
      TitlePart(kind: 'OVA / спешл', name: 'Допы', count: 2),
      TitlePart(kind: 'Том', count: 5),
    ];
    final manga = made('Манга', parts());
    expect(partOf(manga, 13)!.$2, 11);
    expect(partOf(manga, 12)!.$2, 2, reason: 'extras count their own');
    expect(partSpan(manga, 13, 14), '2 том, 11–12');
    expect(episodesText(manga, [13]), '2 том, 11-я глава');
    expect(partOf(made('Ранобэ', parts()), 13)!.$2, 1);
    final anime = made('Аниме', [TitlePart(count: 12), TitlePart(count: 12)]);
    expect(partOf(anime, 13)!.$2, 1);
    // A part named by its numbers says them itself.
    final named = made('Аниме', [
      TitlePart(count: 12),
      TitlePart(name: '13–24', count: 12),
    ]);
    expect(partOf(named, 13)!.$2, 13);
  });
}
