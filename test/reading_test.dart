import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/manga.dart';
import 'package:notty/data/manga_split.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/episodes.dart';
import 'package:notty/data/page_fix.dart';
import 'package:notty/data/page_zip.dart';
import 'package:notty/data/phone_folder.dart';
import 'package:notty/data/reading_log.dart';
import 'package:notty/data/shelf.dart';
import 'package:notty/data/story.dart';
import 'package:notty/data/story_names.dart';
import 'package:notty/ui/navigation.dart';
import 'package:notty/ui/manga/chapters_screen.dart';
import 'package:notty/ui/manga/manga_look.dart';
import 'package:notty/ui/manga/manga_reader.dart';
import 'package:notty/ui/screens/shelf_screen.dart';
import 'package:notty/ui/story/book_pictures.dart';
import 'package:notty/ui/story/reader_look.dart';
import 'package:notty/ui/story/reader_screen.dart';
import 'package:notty/ui/story/story_page.dart';
import 'package:notty/ui/story/story_recall.dart';

import 'fakes.dart';
import 'helpers.dart';

Section part(String title, String text) =>
    Section(title: title)..write([Block(text: text)], DateTime.now());

Future<Uint8List> _draw(int seed, {int w = 200, int h = 300}) async {
  final r = math.Random(seed);
  final rec = ui.PictureRecorder();
  final c = Canvas(rec)
    ..scale(w / 200, h / 300)
    ..drawColor(const Color(0xFFFFFFFF), BlendMode.src);
  for (var i = 0; i < 25; i++) {
    c.drawRect(
      Rect.fromLTWH(
        r.nextDouble() * 180,
        r.nextDouble() * 280,
        20 + r.nextDouble() * 60,
        20 + r.nextDouble() * 60,
      ),
      Paint()..color = Color(0xFF000000 | r.nextInt(0xFFFFFF)),
    );
  }
  final i = await rec.endRecording().toImage(w, h);
  final d = await i.toByteData(format: ui.ImageByteFormat.png);
  i.dispose();
  return d!.buffer.asUint8List();
}

Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 4; i++) {
    await pumpIo(t);
    await t.pump(const Duration(milliseconds: 400));
  }
}

BuildContext top(WidgetTester t) => t.element(find.byType(Scaffold).last);

Future<void> finish(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  for (var i = 0; i < 6; i++) {
    await pumpIo(t);
    await t.pump(const Duration(seconds: 3));
  }
}

const _long = 'Утром Рудеус вышел во двор и долго смотрел на дорогу. ';

void main() {
  test('a name is known in any case, and only up to the place read', () {
    expect(nameStem('Рудеусом'), nameStem('Рудеуса'));
    expect(nameStem('Рудеус'), nameStem('Рудеусу'));
    expect(nameStem('Эрис'), isNot(nameStem('Рудеус')));
    final parts = [
      part('1', 'Вошёл Рудеус.\nНикого.\nРудеуса не ждали.'),
      part('2', 'Рудеусом гордились.\nКонец Рудеуса.'),
    ];
    List<String> met(int p, int i) => [
      for (final m in mentionsOf(parts, 'Рудеусу', part: p, index: i))
        m.item.text,
    ];
    expect(met(0, 1), ['Вошёл Рудеус.']);
    expect(met(0, 0), ['Вошёл Рудеус.']);
    expect(met(1, 0), [
      'Вошёл Рудеус.',
      'Рудеуса не ждали.',
      'Рудеусом гордились.',
    ]);
  });

  testWidgets('a word that opens a sentence is no name', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    await io(t, () async {
      final n = await v.createNode(
        NodeType.note,
        null,
        title: 'Книга',
        template: 'story',
      );
      final parts = [part('1', 'Когда пришёл Рудеус, стемнело.\nЭрис спала.')];
      expectSync(isNameIn(v, n, parts, 'Рудеуса'), true);
      expectSync(isNameIn(v, n, parts, 'Когда'), false);
      expectSync(isNameIn(v, n, parts, 'стемнело'), false);
      expectSync(isNameIn(v, n, parts, 'Эрис'), false);
      await v.createNode(
        NodeType.note,
        null,
        title: 'Эрис Бореас',
        template: 'character',
      );
      expectSync(isNameIn(v, n, parts, 'Эрис'), true);
    });
    await finish(t);
  });

  test('what was before does not tell of what is after', () {
    final parts = [
      part('1', 'Первый.\nВторой.'),
      part('2', 'Третий.\nЧетвёртый.'),
    ];
    expect(
      [for (final i in before(parts, 1, 1)) i.text],
      ['Первый.', 'Второй.', 'Третий.'],
    );
    expect(before(parts, 0, 0), isEmpty);
  });

  test('illustrations are matched in any order, strangers left out', () {
    const a = 0x0F0F0F0F0F0F0F0F,
        b = 0x00FF00FF00FF00FF,
        c = 0x3333CCCC3333CCCC;
    final (to, sure) = likePictures([a, b], [c, b ^ 1, a ^ 6]);
    expect(to, [2, 1]);
    expect(sure, isTrue);
    final (none, any) = likePictures([a], [c]);
    expect(none, [null]);
    expect(any, isFalse);
    expect(likePictures([null], [a]).$1, [null]);
  });

  test('looks: own paper, the night, bold beginnings', () {
    addTearDown(() => ReaderLook.clockNow = DateTime.now);
    var l = const ReaderLook(paper: ownPaper, back: 0xFF102030, night: 3);
    l = ReaderLook.fromJson(l.toJson());
    ReaderLook.clockNow = () => DateTime(2026, 1, 1, 12);
    expect(l.page.back, const Color(0xFF102030));
    ReaderLook.clockNow = () => DateTime(2026, 1, 1, 23);
    expect(l.page.back, const Color(0xFF000000));
    final item = storyItems(part('', 'Долгий **путь** домой.'), 0).single;
    final bold = itemSpan(item, l.copyWith(bold: true));
    // The letters are the same, so places and marks are too.
    expect(
      bold.toPlainText(includePlaceholders: false),
      itemSpan(item, l).toPlainText(includePlaceholders: false),
    );
    expect(l.sameLayout(l.copyWith(bold: true)), isFalse);
  });

  test('a comic: the original is a tap away and nothing is lost', () {
    const l = MangaLook(split: true, pad: 15, crop: true, plain: true);
    final back = MangaLook.fromJson(l.toJson());
    expect(
      (back.shown.split, back.shown.pad, back.shown.crop),
      (false, 0, false),
    );
    final on = back.copyWith(plain: false).shown;
    expect((on.split, on.pad, on.crop), (true, 15, true));
  });

  testWidgets('the shelf: sections, what is left, time read', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    late Node novel, story, secret, f;
    await io(t, () async {
      Future<Node> make(String title, {String form = '', String? into}) async {
        final n = await v.createNode(
          NodeType.note,
          into,
          title: title,
          template: 'story',
        );
        n.sections = [part('1', _long), part('2', _long)];
        if (form.isNotEmpty) n.data['form'] = form;
        await v.save(n);
        return n;
      }

      novel = await make('Перерождение', form: 'Ранобэ');
      story = await make('Клинок');
      f = await v.createNode(NodeType.folder, null, title: 'Тайник');
      secret = await make('Тайна', into: f.id);
      setRead(novel, novel.sections.first.id, true);
      await v.save(novel);
      expectSync(
        {for (final b in shelfOf(v)) b.node.title: b.kind},
        {
          'Перерождение': ShelfKind.novels,
          'Клинок': ShelfKind.stories,
          'Тайна': ShelfKind.stories,
        },
      );
      addReading(v, novel, 600);
    });
    var locked = false;
    unawaited(v.setFolderPassword(f.id, 'пароль').then((_) => locked = true));
    for (var i = 0; i < 100 && !locked; i++) {
      await pumpIo(t);
    }
    expect(locked, isTrue);
    addReading(v, secret, 600);
    final s = readingSum(v);
    expect((s.today, s.streak, s.books.length), (600, 1, 1));
    unawaited(
      Navigator.push(
        top(t),
        MaterialPageRoute<void>(builder: (_) => const ShelfScreen()),
      ),
    );
    await settle(t);
    expect(find.byKey(Key('shelfBook_${novel.id}')), findsOneWidget);
    await t.tap(find.byKey(const Key('shelfKind_stories')));
    await settle(t);
    expect(find.byKey(Key('shelfBook_${novel.id}')), findsNothing);
    expect(find.byKey(Key('shelfBook_${story.id}')), findsOneWidget);
    await t.tap(find.byKey(const Key('shelfKind_all')));
    await settle(t);
    await t.tap(find.byKey(const Key('shelf_reading')));
    await settle(t);
    expect(find.byKey(Key('shelfBook_${novel.id}')), findsOneWidget);
    expect(find.byKey(Key('shelfBook_${story.id}')), findsNothing);
    await t.tap(find.byKey(const Key('shelfStats')));
    await settle(t);
    expect(find.text('Перерождение'), findsOneWidget);
    expect(find.text('10 мин'), findsWidgets);
    await finish(t);
  });

  testWidgets('a book has a look of its own; the volume buttons turn it', (
    t,
  ) async {
    final (app, services) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    late Node a, b;
    await io(t, () async {
      Future<Node> make(String title) async {
        final n = await v.createNode(
          NodeType.note,
          null,
          title: title,
          template: 'story',
        );
        n.sections = [
          part('1', List.filled(60, _long * 3).join('\n')),
          part('2', _long),
        ];
        await v.save(n);
        return n;
      }

      a = await make('Первая');
      b = await make('Вторая');
      setPlace(a, Place(a.sections.first.id, 3));
      setSeen(a, v.clock().subtract(const Duration(days: 9)));
      await v.save(a);
    });
    unawaited(openReader(top(t), a));
    await settle(t);
    expect(find.byKey(const Key('goneBar')), findsOneWidget);
    await t.tap(find.byKey(const Key('goneShow')));
    await settle(t);
    expect(find.text('Что было перед этим'), findsOneWidget);
    await t.binding.handlePopRoute();
    await settle(t);
    expect(find.text('Что было перед этим'), findsNothing);
    // Between the lines or on them: both show the bars.
    await t.tapAt(t.getCenter(find.byKey(const Key('readerText'))));
    await settle(t);
    expect(find.byKey(const Key('readerLook')), findsOneWidget);
    await t.tap(find.byKey(const Key('readerLook')));
    await settle(t);
    await t.tap(find.byKey(const Key('look_own')));
    await settle(t);
    await t.ensureVisible(find.byKey(const Key('sizeMore')));
    await t.tap(find.byKey(const Key('sizeMore')));
    await settle(t);
    await t.ensureVisible(find.byKey(const Key('look_keys')));
    await settle(t);
    await t.tap(find.byKey(const Key('look_keys')));
    await settle(t);
    await t.pump(const Duration(seconds: 1));
    await settle(t);
    ReaderLook look(Object? j) =>
        ReaderLook.fromJson((j! as Map).cast<String, dynamic>());
    expect(look(a.data['look']).size, 19);
    expect(ReaderLook.fromJson(v.settings.reader).size, 18);
    expect(b.data['look'], isNull);
    await t.binding.handlePopRoute();
    await settle(t);
    await t.pump(const Duration(seconds: 5));
    await settle(t);
    final was = placeOf(a)!.index;
    services.onVolume!(false);
    await settle(t);
    await t.pump(const Duration(seconds: 5));
    await settle(t);
    expect(placeOf(a)!.index, greaterThan(was));
    await t.pump(const Duration(seconds: 60));
    await t.binding.handlePopRoute();
    await settle(t);
    expect(services.onVolume, isNull);
    expect(readingSum(v).today, greaterThanOrEqualTo(60));
    await finish(t);
  });

  testWidgets('pictures of a story: better ones, and the former back', (
    t,
  ) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    await io(t, () async {
      final dir = await tempDir();
      final n = await v.createNode(
        NodeType.note,
        null,
        title: 'Книга',
        template: 'story',
      );
      final f = File('${dir.path}/a.png')..writeAsBytesSync(await _draw(5));
      final a = await v.addFileAttachment(
        n,
        f,
        kind: AttachmentKind.image,
        name: 'Обложка',
      );
      n.gallery = [a.id];
      await v.save(n);
      final small = await v.readAttachment(a.id);
      final big = await _draw(5, w: 800, h: 1200);
      final mine = picturesOfStory(n);
      final facts = [
        await lookAtPage(PageSource('м', () async => small)),
        await lookAtPage(PageSource('н', () async => big)),
      ];
      expectSync(likePictures([facts[0].hash], [facts[1].hash]).$1, [0]);
      final failed = await putPictures(v, n, {
        mine.single: PageSource('н', () async => big),
      }, dir);
      expectSync(failed, 0);
      expectSync(n.gallery, [a.id]);
      expectSync(await v.readAttachment(a.id), big);
      await v.revertEdited(picturesOfStory(n).single);
      expectSync(await v.readAttachment(n.gallery.single), small);
    });
    await finish(t);
  });

  test('chapters are counted from one, what is read stays read', () {
    Node make(List<(String, String, bool)> l) {
      final n = Node(
        id: 'n',
        type: NodeType.note,
        title: 'Кит · Глава 21',
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      )..data = {'template': 'title', 'kind': 'Манга'};
      setChapters(n, [
        for (final (i, (vol, no, _)) in l.indexed)
          Chapter(id: 'c$i', volume: vol, number: no),
      ]);
      markChapters(n, {
        for (final (i, x) in l.indexed)
          if (x.$3) 'c$i',
      }, true);
      return n;
    }

    final one = make([('', '21', true)]);
    expect(nameBeforeTail(one), 'Кит');
    setChaptersBefore(one, 20, true);
    expect(countFromOne(one), isTrue);
    expect(chaptersOf(one).single.label, 'Глава 1');
    expect(chaptersOf(one).single.read, isTrue);
    expect(
      [for (var i = 1; i <= 21; i++) isWatched(one, i)],
      [true, ...List.filled(20, false)],
    );
    expect(countFromOne(one), isFalse);
    final more = make([
      ('', '21', false),
      ('', '21.5', false),
      ('', '30', true),
    ]);
    expect(countFromOne(more), isTrue);
    expect(chaptersOf(more).map((c) => c.number), ['1', '1.5', '2']);
    expect(chaptersOf(more).last.read, isTrue);
    final vols = make([('1', '1', false), ('2', '1', true)]);
    expect(countFromOne(vols), isTrue);
    expect(chaptersOf(vols).map((c) => c.label), ['Глава 1', 'Глава 2']);
  });

  testWidgets('chapters marked by hand: the day is asked for', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    late Node n;
    await io(t, () async {
      n = await v.createNode(
        NodeType.note,
        null,
        title: 'Кит',
        template: 'title',
      );
      n.data['kind'] = 'Манга';
      setChapters(n, [
        for (final no in ['4', '5']) Chapter(id: 'c$no', number: no),
      ]);
      await v.save(n);
    });
    unawaited(openNode(top(t), n, card: true));
    await settle(t);
    await t.ensureVisible(find.byKey(const Key('beforeYes')));
    await t.tap(find.byKey(const Key('beforeYes')));
    await settle(t);
    expect(find.text('Когда прочитано?'), findsOneWidget);
    expect(isWatched(n, 1), isFalse);
    await t.tap(find.byKey(const Key('watchLongAgo')));
    await settle(t);
    expect(isWatched(n, 3), isTrue);
    expect(n.diary, isEmpty);
    unawaited(openChapters(top(t), n));
    await settle(t);
    await t.longPress(find.byKey(const Key('chapter_c4')));
    await settle(t);
    await t.tap(find.byKey(const Key('chMark')));
    await settle(t);
    await t.tap(find.byKey(const Key('watchYesterday')));
    await settle(t);
    final yesterday = dayKey(episodeClock().subtract(const Duration(days: 1)));
    expect(n.diary.single.day, yesterday);
    // Counted anew: the day goes with the chapter.
    unmarkWatched(n, 1, 3);
    expect(countFromOne(n), isTrue);
    expect((n.diary.single.day, n.diary.single.from), (yesterday, 1));
    await finish(t);
  });

  testWidgets('notes split earlier are put right together', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    final made = <Node>[];
    await io(t, () async {
      for (final no in ['21', '22']) {
        final n = await v.createNode(
          NodeType.note,
          null,
          title: 'Кит · Глава $no',
          template: 'title',
        );
        n.data['kind'] = 'Манга';
        setChapters(n, [Chapter(id: 'c$no', number: no)]);
        await v.save(n);
        made.add(n);
      }
    });
    unawaited(openNode(top(t), made.first, card: true));
    await settle(t);
    await t.ensureVisible(find.byKey(const Key('ownComic')));
    await t.tap(find.byKey(const Key('ownComic')));
    await settle(t);
    expect(find.byKey(const Key('splitFromOne')), findsOneWidget);
    await t.enterText(find.byKey(const Key('splitName_1')), 'Лис');
    await settle(t);
    await t.tap(find.byKey(const Key('splitGo')));
    await settle(t);
    expect(made.map((n) => n.title), ['Кит', 'Лис']);
    expect(made.map((n) => chaptersOf(n).single.number), ['1', '1']);
    expect(find.byKey(const Key('beforeYes')), findsNothing);
    await t.tap(find.text('ВЕРНУТЬ'));
    await settle(t);
    expect(made.last.title, 'Кит · Глава 22');
    expect(chaptersOf(made.last).single.number, '22');
    await finish(t);
  });

  testWidgets('colours of highlighting: own, named, picked out', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    late Node n;
    await io(t, () async {
      n = await v.createNode(
        NodeType.note,
        null,
        title: 'Книга',
        template: 'story',
      );
      n.sections = [part('1', '$_long\n$_long')];
      setMarks(n, [
        StoryMark(
          part: n.sections.first.id,
          index: 1,
          quote: '',
          at: DateTime(2026),
        ),
      ]);
      await v.save(n);
      setPlace(n, Place(n.sections.first.id, 0));
      await v.save(n);
    });
    unawaited(openReader(top(t), n));
    await settle(t);
    await t.longPress(find.textContaining('Утром', findRichText: true).first);
    await settle(t);
    await t.tap(find.byKey(const Key('holdColorAdd')));
    await settle(t);
    await t.enterText(find.byKey(const Key('kindName')), 'смешное');
    await t.tap(find.byKey(const Key('kindKeep')));
    await settle(t);
    expect(find.text('смешное'), findsOneWidget);
    await t.tap(find.byKey(const Key('holdColor_4')));
    await settle(t);
    final m = marksOf(n).last;
    expect(markColors.contains(m.color), isFalse);
    final kinds = markKindsOf(app.settings.views[markKindsKey]);
    expect((kinds.length, kinds.last.name), (5, 'смешное'));
    await t.tapAt(t.getCenter(find.byKey(const Key('readerText'))));
    await settle(t);
    t.state<ScaffoldState>(find.byType(Scaffold).last).openDrawer();
    await settle(t);
    await t.tap(find.text('Закладки'));
    await settle(t);
    expect(find.byKey(Key('markMenu_${m.id}')), findsOneWidget);
    await t.tap(find.byKey(const Key('marksOnly_0')));
    await settle(t);
    expect(find.byKey(Key('markMenu_${m.id}')), findsNothing);
    await t.tap(find.byKey(Key('marksOnly_${m.color}')));
    await settle(t);
    await t.tap(find.byKey(Key('markMenu_${m.id}')));
    await settle(t);
    await t.tap(find.byKey(Key('markTo_${markColors.first}')));
    await settle(t);
    expect(marksOf(n).last.color, markColors.first);
    await finish(t);
  });

  testWidgets('a comic: wide pages by halves, chapters not read yet', (
    t,
  ) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    late Node n;
    await io(t, () async {
      final root = await tempDir();
      for (var i = 1; i <= 3; i++) {
        final z = await ZipOut.create(File('${root.path}/Кит $i.zip'));
        await z.addBytes('1.png', await _draw(i));
        await z.addBytes('2.png', await _draw(i + 10, w: 400, h: 300));
        await z.close();
      }
      await takeIn(v, (await scanFolder(root))!, null, await tempDir());
      n = v.allNotes().single;
      n.data['mangaMode'] = 'pages';
      await v.save(n);
      await app.updateSettings(
        v.settings.copyWith(manga: const MangaLook(split: true).toJson()),
      );
    });
    t.view.physicalSize = const Size(400, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final first = chaptersOf(n).first;
    unawaited(readManga(top(t), n, first));
    await settle(t);
    final state = t.state<MangaReaderState>(find.byType(MangaReader));
    final at = find.byKey(Key('mangaPage_${first.id}_1_1'));
    await t.tapAt(const Offset(20, 400));
    await settle(t);
    // From right to left: the right half comes first.
    expect(at.hitTestable(), findsOneWidget);
    await t.tapAt(const Offset(20, 400));
    await settle(t);
    expect(
      find.byKey(Key('mangaPage_${first.id}_1_-1')).hitTestable(),
      findsOneWidget,
    );
    expect(state.mounted, isTrue);
    await t.binding.handlePopRoute();
    await settle(t);

    unawaited(openChapters(top(t), n));
    await settle(t);
    final all = chaptersOf(n);
    expect(all.first.read, isTrue);
    await t.tap(find.byKey(const Key('chaptersLook')));
    await settle(t);
    await t.tap(find.byKey(const Key('chaptersUnread')));
    await settle(t);
    expect(find.byKey(Key('chapter_${all[0].id}')), findsNothing);
    await t.longPress(find.byKey(Key('chapter_${all[2].id}')));
    await settle(t);
    await t.tap(find.byKey(const Key('chaptersBefore')));
    await settle(t);
    await t.tap(find.byKey(const Key('watchToday')));
    await settle(t);
    expect([for (final c in chaptersOf(n)) c.read], [true, true, false]);
    await finish(t);
  });
}
