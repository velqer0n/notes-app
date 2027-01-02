import 'dart:async';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/chapters_out.dart';
import 'package:notty/data/episodes.dart';
import 'package:notty/data/extra_chapters.dart';
import 'package:notty/data/manga.dart';
import 'package:notty/data/models.dart';
import 'package:notty/ui/navigation.dart';

import 'fakes.dart';
import 'helpers.dart';

void main() {
  test('how many chapters are out is read from the words', () {
    ChaptersOut? of(String s, {bool done = false, int? last}) =>
        parseChaptersOut({
          'status': s,
          'completed': done,
          'latest_chapter': ?last,
        });
    expect(of('22 Volumes | 135 Chapters (Ongoing)'), (count: 135, all: false));
    expect(of('200 Chapters + Prologue (Complete)', done: true), (
      count: 200,
      all: true,
    ));
    expect(
      of(
        '652 Chapters (Ongoing)\n\nS1: 78 Chapters + Prologue\n'
        'S3: 235 Chapters',
        last: 235,
      ),
      (count: 652, all: false),
    );
    expect(of('1,203 Chapters (Ongoing)')?.count, 1203);
    // No words of chapters: the last one is the least, never the whole.
    expect(of('72 Volumes (Complete)', done: true, last: 700), (
      count: 700,
      all: false,
    ));
    expect(of('', last: null), isNull);
    expect(parseChaptersOut('нет'), isNull);
  });

  test('another of the same name does not lend its count', () {
    const hits = [
      SeriesHit(1, 'Blue Pond', '', '1999', 'Manga'),
      SeriesHit(2, 'Blue Pond', '', '2015', 'Manga'),
      SeriesHit(3, 'Blue Pond Side Story', '', '2015', 'Manga'),
      SeriesHit(4, 'Aoi Ike', 'Синий пруд', '', 'Manhwa'),
    ];
    expect(sameSeries(hits, ['Blue pond!'], year: 2016)?.id, 2);
    expect(sameSeries(hits, ['Blue pond'], year: 2007), isNull);
    expect(sameSeries(hits, ['Синий пруд'], year: 2007)?.id, 4);
    expect(sameSeries(hits, ['Blue'], year: 2015), isNull);
  });

  test('whatever is ticked, the status and the count agree', () async {
    final (_, v) = await newVault();
    for (var seed = 0; seed < 60; seed++) {
      final r = Random(seed);
      final n = await v.createNode(
        NodeType.note,
        null,
        title: 'Кит $seed',
        template: 'title',
      );
      n.data['kind'] = 'Манга';
      final numbers = {
        for (var i = 0; i < 1 + r.nextInt(6); i++)
          ['0', '1', '2', '3', '2.5', '12.5', '7', ''][r.nextInt(8)],
      }.toList();
      setChapters(n, [
        for (final (i, no) in numbers.indexed)
          Chapter(id: 'c$i', att: 'a$i', number: no, name: no == '' ? 'Х' : ''),
      ]);
      for (var step = 0; step < 25; step++) {
        final why = 'seed $seed, step $step, $numbers';
        final list = chaptersOf(n);
        final ids = {
          for (final c in list)
            if (r.nextBool()) c.id,
        };
        final read = r.nextInt(3) > 0;
        markChapters(n, ids, read);
        final after = chaptersOf(n);
        // «0» and nameless ones hold it only when there is nothing else.
        final main = [
          for (final c in after)
            if (!optionalChapter(c)) c,
        ];
        final all = (main.isEmpty ? after : main).every((c) => c.read);
        if (ids.isNotEmpty) {
          expect(
            n.str('status') == 'Завершено',
            all,
            reason: '$why: ${n.str('status')}',
          );
        }
        // Each numbered one is ticked below exactly when it is read.
        for (final c in after) {
          final no = int.tryParse(c.number) ?? 0;
          if (no > 0) expect(isWatched(n, no), c.read, reason: '$why: $no');
        }
        // None is lost between the two rows.
        final extras = extraChapters(n).map((e) => e.chapter!.id).toSet();
        expect(
          {
            ...extras,
            for (final c in after)
              if ((int.tryParse(c.number) ?? 0) > 0) c.id,
          },
          {for (final c in after) c.id},
          reason: why,
        );
      }
    }
  });

  testWidgets('one chapter, read: no next one is offered', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    t.view.physicalSize = const Size(412, 900);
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
      setChapters(n, [Chapter(id: 'c1', att: 'a1', number: '1')]);
      markChapters(n, {'c1'}, true);
      // As it was left by the app before: read, and the status not changed.
      n.data['status'] = 'В процессе';
      await v.save(n);
      return n;
    });
    expect(readWhole(n), isTrue);
    await t.pumpAndSettle();
    expect(find.byKey(Key('continuePlus_${n.id}')), findsNothing);
    unawaited(openNode(t.element(find.byType(Scaffold).first), n));
    await pumpIo(t);
    await t.pumpAndSettle();
    expect(find.byKey(const Key('continueLabel')), findsNothing);
    expect(find.text('Прочитано'), findsOneWidget);
    await t.tap(find.byKey(const Key('sayRead')));
    await pumpIo(t);
    await t.pumpAndSettle();
    expect(n.str('status'), 'Завершено');
    expect(find.byKey(const Key('sayRead')), findsNothing);

    // Another came: it is offered again.
    await io(t, () async {
      setChapters(n, [
        ...chaptersOf(n),
        Chapter(id: 'c2', att: 'a2', number: '2'),
      ]);
      await v.save(n);
    });
    expect(readWhole(n), isFalse);
  });

  testWidgets('a comic of extras only: rated, and read by that', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    t.view.physicalSize = const Size(800, 5000);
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
        Chapter(id: 'c0', att: 'a0', number: '0', name: 'Пролог'),
        Chapter(id: 'c1', att: 'a1', number: '', name: 'Экстра 2'),
      ]);
      await v.save(n);
      return n;
    });
    unawaited(openNode(t.element(find.byType(Scaffold).first), n));
    await pumpIo(t);
    await t.pumpAndSettle();
    // No made-up circles 1…12.
    expect(find.byKey(const Key('ep_1')), findsNothing);
    expect(find.byKey(const Key('extra_c0')), findsOneWidget);
    for (final id in ['c0', 'c1']) {
      await t.longPress(find.byKey(Key('extra_$id')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('epRate_8')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('epSave')));
      await pumpIo(t);
      await t.pumpAndSettle();
    }
    final now = v.get(n.id)!;
    expect(chaptersOf(now).every((c) => c.read), isTrue);
    expect(now.str('status'), 'Завершено');
    expect(episodeStats(now).avg, 8);

    // One written down by hand stands beside them.
    await t.tap(find.byKey(const Key('extraAdd')));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).last, 'Эпилог');
    await t.tap(find.text('СОХРАНИТЬ'));
    await pumpIo(t);
    await t.pumpAndSettle();
    expect(find.text('Эпилог'), findsOneWidget);
  });

  testWidgets('«4.5» is seen and ticked like the whole ones', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    t.view.physicalSize = const Size(800, 3000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final v = app.vault;
    Future<Node> make(String title, List<String> no) => io(t, () async {
      final n = await v.createNode(
        NodeType.note,
        null,
        title: title,
        template: 'title',
      );
      n.data['kind'] = 'Манга';
      setChapters(n, [
        for (final s in no) Chapter(id: 'c$s', att: 'a$s', number: s),
      ]);
      await v.save(n);
      return n;
    });
    Future<void> open(Node n, {bool view = false}) async {
      if (view) n.data['viewMode'] = true;
      unawaited(openNode(t.element(find.byType(Scaffold).last), n));
      await pumpIo(t);
      await t.pumpAndSettle();
    }

    final n = await make('Кит', ['1', '1.1', '2', '3', '4', '4.5']);
    await open(n);
    await t.tap(find.byKey(const Key('extra_c4.5')));
    await pumpIo(t);
    await t.pumpAndSettle();
    Set<String> read() => {
      for (final c in chaptersOf(v.get(n.id)!))
        if (c.read) c.number,
    };
    expect(read(), {'4.5'});
    await t.tap(find.byKey(const Key('seasonAll_0')));
    await t.pumpAndSettle();
    if (find.text('Сегодня').evaluate().isNotEmpty) {
      await t.tap(find.text('Сегодня'));
    }
    await pumpIo(t);
    await t.pumpAndSettle();
    expect(read(), {'1', '1.1', '2', '3', '4', '4.5'});

    // «8.5» stands right after the 8, and is taken by a slide with the others.
    final late = await make('Аист', ['7', '8', '8.5']);
    await open(late);
    final eight = t.getCenter(find.byKey(const Key('ep_8')));
    final half = t.getCenter(find.byKey(const Key('extra_c8.5')));
    expect(half.dy, eight.dy);
    expect(half.dx, greaterThan(eight.dx));
    expect(find.byKey(const Key('extra_c8.5')), findsOneWidget);
    Set<String> had() => {
      for (final c in chaptersOf(v.get(late.id)!))
        if (c.read) c.number,
    };
    final g = await t.startGesture(t.getCenter(find.byKey(const Key('ep_7'))));
    await t.pump(const Duration(seconds: 1));
    await g.moveTo(half);
    await g.up();
    await t.pumpAndSettle();
    await t.tap(find.text('Сегодня'));
    await pumpIo(t);
    await t.pumpAndSettle();
    expect(had(), {'7', '8', '8.5'});
    await t.tap(find.byKey(const Key('extra_c8.5')));
    await pumpIo(t);
    await t.pumpAndSettle();
    expect(had(), {'7', '8'});
    await t.longPress(find.byKey(const Key('extra_c8.5')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('extraRate')), findsOneWidget);
    await t.tapAt(const Offset(5, 5));
    await t.pumpAndSettle();

    // Only such ones, none read, looked at without changing: still there.
    await open(await make('Море', ['1.1', '1.2']), view: true);
    expect(find.byKey(const Key('extra_c1.1')), findsOneWidget);
    expect(find.byKey(const Key('extra_c1.2')), findsOneWidget);
  });

  testWidgets('chapters out are learned or typed', (t) async {
    final (app, services) = await startApp(t);
    await setupVault(t);
    t.view.physicalSize = const Size(800, 5000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final v = app.vault;
    final n = await io(t, () async {
      final n = await v.createNode(
        NodeType.note,
        null,
        title: 'Blue Pond',
        template: 'title',
      );
      n.data['kind'] = 'Манга';
      await v.save(n);
      return n;
    });
    services.graphql = (_) => {
      'results': [
        {
          'record': {'series_id': 5, 'title': 'Blue Pond', 'type': 'Manga'},
        },
      ],
    };
    services.web['$mangaUpdates/series/5'] = {
      'status': '11 Volumes | 104 Chapters (Ongoing)',
      'completed': false,
    };
    unawaited(openNode(t.element(find.byType(Scaffold).first), n));
    await pumpIo(t);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('chaptersOutLearn')));
    await pumpIo(t);
    await t.pumpAndSettle();
    expect(find.textContaining('Вышло глав: 104'), findsWidgets);
    expect(find.text('1–50'), findsOneWidget);
    // Out by now is not the whole: the title does not end with it.
    expect(chaptersOut(v.get(n.id)!), 104);
  });
}
