import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/manga.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/page_words.dart';
import 'package:notty/data/page_zip.dart';
import 'package:notty/data/phone_folder.dart' show sealed;
import 'package:notty/data/photo_look.dart' show Box;
import 'package:notty/data/strip_scenes.dart';
import 'package:notty/data/vault.dart';
import 'package:notty/services/comic_words.dart';
import 'package:notty/services/strip_maker.dart';
import 'package:notty/ui/manga/manga_reader.dart';
import 'package:notty/ui/manga/scenes_screen.dart';

import 'fakes.dart';

/// Rows of a strip: three coloured pictures on white, 200 wide.
img.Image _strip() {
  final s = img.Image(width: 200, height: 1500);
  img.fill(s, color: img.ColorRgb8(255, 255, 255));
  for (final (i, c) in [
    img.ColorRgb8(200, 40, 40),
    img.ColorRgb8(40, 160, 60),
    img.ColorRgb8(40, 60, 200),
  ].indexed) {
    img.fillRect(
      s,
      x1: 10,
      y1: 50 + i * 500,
      x2: 189,
      y2: 449 + i * 500,
      color: c,
    );
  }
  return s;
}

Future<Chapter> _add(Vault v, Node n, Directory dir, String id) async {
  final s = _strip();
  final f = File('${dir.path}/$id.cbz');
  final z = await ZipOut.create(f);
  for (final (i, (top, h)) in const [
    (0, 700),
    (700, 500),
    (1200, 300),
  ].indexed) {
    await z.addBytes(
      '00${i + 1}.jpg',
      img.encodeJpg(img.copyCrop(s, x: 0, y: top, width: 200, height: h)),
    );
  }
  await z.close();
  final a = await v.importFile(f);
  n.attachments.add(
    Attachment(
      id: a.id,
      kind: AttachmentKind.file,
      name: '$id.cbz',
      size: a.size,
    ),
  );
  final c = Chapter(
    id: id,
    number: id,
    att: a.id,
    pages: 3,
    size: a.size,
    strip: true,
  );
  setChapters(n, [...chaptersOf(n), c]);
  await v.save(n);
  return c;
}

void main() {
  testWidgets(
    'cut anew beside the old one: whole pictures, then put in its place',
    (t) async {
      final (app, services) = await startApp(t);
      await setupVault(t);
      final v = app.vault;
      late Node n;
      final dir = await io(t, () => Directory.systemTemp.createTemp('scenes'));
      await io(t, () async {
        n = await v.createNode(
          NodeType.note,
          null,
          title: 'Кит',
          template: 'title',
        );
        final c = await _add(v, n, dir, '1');
        setMangaPlace(n, (chapter: '1', page: 1, into: 0.1));
        final old = (await PageZip.open(sealed(v, c.att))).pages();
        final w = ChapterWords('ru', from: 'en');
        const box = Box(0.2, 0.5, 0.6, 0.7);
        for (final e in old) {
          w.pages[wordsKey(e)] = [];
        }
        w.pages[wordsKey(old[1])] = [
          PageBubble(
            lines: const [box],
            room: box,
            size: 0.05,
            text: 'Hi',
            out: 'Привет',
          ),
        ];
        await saveWords(v, services, n, '1', 'ru', w);

        final r = await makeTry(
          v,
          services,
          v.get(n.id)!,
          '1',
          const SceneWay(SceneMode.scenes),
        );
        expectSync((r!.was, r.now, r.cured, r.torn), (3, 3, 2, 0));
        n = v.get(n.id)!;
        // The old one stands as it was, the new one is after it.
        expectSync(
          [for (final x in chaptersOf(n)) (x.att == c.att, x.of)],
          [(true, ''), (false, '1')],
        );
        final now = chaptersOf(n).last;
        expectSync(now.pages, 3);
        expectSync(nextChapter(n)!.id, '1');
        final z = await PageZip.open(sealed(v, now.att));
        final pages = [
          for (final e in z.pages()) img.decodeJpg(await z.read(e))!,
        ];
        expectSync([for (final p in pages) p.height], [500, 500, 500]);
        // One colour each, from its top to its bottom.
        for (final (i, p) in pages.indexed) {
          for (final y in [60, 199, 201, 440]) {
            final q = p.getPixel(100, y);
            final l = [q.r, q.g, q.b];
            expectSync(
              l.indexOf(l.reduce((a, b) => a > b ? a : b)),
              i,
              reason: 'page $i row $y',
            );
          }
        }
        expectSync(mangaPlace(n)!.chapter, '1');
        final words = (await readWords(v, now, 'ru'))!;
        final b = words.pages[wordsKey(z.pages()[1])]!.single;
        expectSync(b.out, 'Привет');
        expectSync(b.box.t, closeTo((700 + 100 - 500) / 200, 0.001));
        expectSync(words.pages[wordsKey(z.pages()[0])], isEmpty);

        // Put right by hand: the first cut is gone, the other is moved.
        final t1 = tryOf(n, now.id)!;
        expectSync(t1.cuts, hasLength(2));
        final by = await makeTry(
          v,
          services,
          n,
          '1',
          t1.way,
          at: [t1.cuts[1] + 10],
          fine: {t1.cuts[1] + 10},
        );
        n = v.get(n.id)!;
        expectSync((by!.now, chaptersOf(n).last.id), (2, now.id));
        expectSync(chaptersOf(n).last.words.keys, ['ru']);
        expectSync(tryOf(n, now.id)!.fine, {t1.cuts[1] + 10});
        expectSync(v.store.attachmentFile(now.att).existsSync(), isFalse);
        await makeTry(v, services, n, '1', t1.way, at: t1.cuts);
        n = v.get(n.id)!;

        // Row 750 of the strip: page 2, half of it, and back again.
        final to = (await otherPlace(v, n, '1', 1, 0.1))!;
        expectSync((to.page, to.into), (1, 0.5));
        final from = (await otherPlace(v, n, to.chapter, to.page, to.into))!;
        expectSync((from.chapter, from.page), ('1', 1));
        expectSync(from.into, closeTo(0.1, 0.001));

        expectSync(v.store.attachmentFile(c.att).existsSync(), isTrue);
        expectSync(await acceptTry(v, services, n, now.id), isTrue);
        n = v.get(n.id)!;
        final one = chaptersOf(n).single;
        expectSync((one.id, one.pages, one.of), ('1', 3, ''));
        expectSync(mangaPlace(n), (chapter: '1', page: 1, into: 0.5));
        expectSync(v.store.attachmentFile(c.att).existsSync(), isFalse);
        expectSync((await readWords(v, one, 'ru'))!.pages, hasLength(3));
        expectSync(n.data['scenesTry'], isNull);

        // Whole already: nothing is made.
        final again = await makeTry(
          v,
          services,
          n,
          '1',
          const SceneWay(SceneMode.scenes),
        );
        expectSync((again!.id, chaptersOf(v.get(n.id)!).length), (null, 1));
        await dir.delete(recursive: true);
      });
    },
  );

  testWidgets('chapters that come later are cut by themselves, once', (
    t,
  ) async {
    final (app, services) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    await io(t, () async {
      final dir = await Directory.systemTemp.createTemp('scenes');
      var n = await v.createNode(
        NodeType.note,
        null,
        title: 'Кит',
        template: 'title',
      );
      await _add(v, n, dir, '1');
      final job = SceneMaker.of(v);
      expectSync(job.anyNew, isFalse);
      n = v.get(n.id)!;
      await setAutoScenes(
        v,
        n,
        const AutoScenes(SceneWay(SceneMode.scenes), {'1'}),
      );
      expectSync(job.anyNew, isFalse);
      await _add(v, v.get(n.id)!, dir, '2');
      expectSync(job.anyNew, isTrue);
      await job.cutNew(services);
      expectSync(job.anyNew, isFalse);
      expectSync([for (final c in triesOf(v.get(n.id)!)) c.of], ['2']);
      // Not wanted: only the old one is left.
      await job.settle(services, v.get(n.id)!, [
        triesOf(v.get(n.id)!).single.id,
      ], take: false);
      expectSync([for (final c in chaptersOf(v.get(n.id)!)) c.id], ['1', '2']);
      expectSync(autoScenesOf(v.get(n.id)!)!.known, {'1', '2'});
      await dir.delete(recursive: true);
    });
    await t.pumpAndSettle(const Duration(seconds: 5));
  });

  testWidgets('the screen: what is cut, how it will be, and it is done', (
    t,
  ) async {
    t.view
      ..physicalSize = const Size(1080, 2400)
      ..devicePixelRatio = 2.6;
    addTearDown(t.view.reset);
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    final n = await io(t, () async {
      final dir = await Directory.systemTemp.createTemp('scenes');
      final n = await v.createNode(
        NodeType.note,
        null,
        title: 'Кит',
        template: 'title',
      );
      await _add(v, n, dir, '1');
      await dir.delete(recursive: true);
      return v.get(n.id)!;
    });
    unawaited(
      openScenes(t.element(find.byType(Scaffold).first), n, stripChapters(n)),
    );
    await pumpUntil(t, find.byKey(const Key('scenesFound')));
    await t.pumpAndSettle();
    expect(find.textContaining('Разрезано кадров: 2'), findsOneWidget);
    expect(find.byKey(const Key('scenesSeam_0')), findsOneWidget);
    await t.tap(find.byKey(const Key('scenesEachMode')));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(
      find.byKey(const Key('scenesTight')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('scenesTight')));
    await t.pumpAndSettle();
    expect(find.textContaining('короче на'), findsOneWidget);
    await t.tap(find.byKey(const Key('scenesGo')));
    for (var i = 0; i < 100 && triesOf(v.get(n.id)!).isEmpty; i++) {
      await pumpIo(t);
    }
    await pumpIo(t);
    await t.pumpAndSettle();
    expect(find.byType(ScenesScreen), findsNothing);
    expect(triesOf(v.get(n.id)!), hasLength(1));
    await t.pumpAndSettle(const Duration(seconds: 8));

    // Read, put right, and put in place, all from the reader.
    final made = triesOf(v.get(n.id)!).single;
    unawaited(
      Navigator.push(
        t.element(find.byType(Scaffold).first),
        MaterialPageRoute<void>(
          builder: (_) => MangaReader(nodeId: n.id, chapterId: made.id),
        ),
      ),
    );
    await pumpUntil(t, find.byKey(const Key('mangaTry')));
    await pumpIo(t);
    await t.pump(const Duration(seconds: 1));
    await t.tap(find.byKey(const Key('tryOther')));
    await pumpUntil(t, find.text('ПОСМОТРЕТЬ НОВУЮ ОБРЕЗКУ'));
    await t.tap(find.byKey(const Key('tryOther')));
    await pumpUntil(t, find.byKey(const Key('tryYes')));
    await pumpIo(t);
    await t.pump(const Duration(seconds: 1));
    await t.longPressAt(const Offset(200, 460));
    await t.pump(const Duration(seconds: 1));
    await t.tap(find.byKey(const Key('mangaPage_seam')));
    await pumpUntil(t, find.byKey(const Key('seamLine')));
    for (var i = 0; i < 30 && find.byType(Image).evaluate().isEmpty; i++) {
      await pumpIo(t);
    }
    final was = tryOf(v.get(n.id)!, made.id)!.cuts;
    // Into the picture: said so. Better: back into the empty place.
    await t.drag(find.byKey(const Key('seamPicture')), const Offset(0, 150));
    await t.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('по рисунку'), findsOneWidget);
    await t.tap(find.byKey(const Key('seamBetter')));
    await pumpIo(t);
    expect(find.textContaining('рисунок цел'), findsOneWidget);
    await t.tap(find.byKey(const Key('seamJoin')));
    await pumpIo(t);
    await t.tap(find.byKey(const Key('seamDone')));
    for (
      var i = 0;
      i < 100 &&
          (tryOf(v.get(n.id)!, made.id)?.cuts ?? was).length == was.length;
      i++
    ) {
      await pumpIo(t);
    }
    expect(tryOf(v.get(n.id)!, made.id)!.cuts, hasLength(was.length - 1));
    for (var i = 0; i < 10; i++) {
      await pumpIo(t);
    }
    await t.pump(const Duration(seconds: 1));
    await t.tap(find.byKey(const Key('tryYes')));
    await t.pump(const Duration(seconds: 1));
    await t.tap(find.text('ЗАМЕНИТЬ').last);
    for (var i = 0; i < 100 && triesOf(v.get(n.id)!).isNotEmpty; i++) {
      await pumpIo(t);
    }
    expect(chaptersOf(v.get(n.id)!).single.id, '1');
    await pumpUntil(t, find.byKey(const Key('mangaCount')));
    expect(find.byKey(const Key('mangaTry')), findsNothing);
    await t.pump(const Duration(seconds: 8));
  });

  testWidgets('reader: the whole picture, though it is cut', (t) async {
    t.view
      ..physicalSize = const Size(1080, 2400)
      ..devicePixelRatio = 2.6;
    addTearDown(t.view.reset);
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    final n = await io(t, () async {
      final dir = await Directory.systemTemp.createTemp('scenes');
      final n = await v.createNode(
        NodeType.note,
        null,
        title: 'Кит',
        template: 'title',
      );
      await _add(v, n, dir, '1');
      await dir.delete(recursive: true);
      return v.get(n.id)!;
    });
    unawaited(
      Navigator.push(
        t.element(find.byType(Scaffold).first),
        MaterialPageRoute<void>(
          builder: (_) => MangaReader(nodeId: n.id, chapterId: '1'),
        ),
      ),
    );
    await pumpUntil(t, find.byKey(const Key('mangaCount')));
    await pumpIo(t);
    await t.pump(const Duration(seconds: 1));
    await t.longPressAt(const Offset(200, 460));
    await t.pump(const Duration(seconds: 1));
    await t.tap(find.byKey(const Key('mangaPage_scene')));
    await pumpUntil(t, find.byKey(const Key('mangaScene_fav')));
    await t.tap(find.byKey(const Key('mangaScene_fav')));
    for (var i = 0; i < 60 && v.media.favorites.isEmpty; i++) {
      await pumpIo(t);
    }
    final a = v
        .get(n.id)!
        .attachments
        .firstWhere((a) => a.id == v.media.favorites.single);
    final p = img.decodeJpg(await io(t, () => v.readAttachment(a.id)))!;
    // 400 rows of the picture and a little air.
    expect(p.height, 410);
    await t.pump(const Duration(seconds: 8));
  });

  testWidgets('from picture to picture by a touch; the best ones are kept', (
    t,
  ) async {
    t.view
      ..physicalSize = const Size(1080, 2400)
      ..devicePixelRatio = 2.6;
    addTearDown(t.view.reset);
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    final n = await io(t, () async {
      final dir = await Directory.systemTemp.createTemp('scenes');
      final n = await v.createNode(
        NodeType.note,
        null,
        title: 'Кит',
        template: 'title',
      );
      await _add(v, n, dir, '1');
      await dir.delete(recursive: true);
      await app.updateSettings(
        v.settings.copyWith(manga: {...v.settings.manga, 'frames': true}),
      );
      return v.get(n.id)!;
    });
    unawaited(
      Navigator.push(
        t.element(find.byType(Scaffold).first),
        MaterialPageRoute<void>(
          builder: (_) => MangaReader(nodeId: n.id, chapterId: '1'),
        ),
      ),
    );
    await pumpUntil(t, find.byKey(const Key('mangaCount')));
    await pumpIo(t);
    await t.pump(const Duration(seconds: 1));
    // The buttons go, then the lower edge.
    await t.tapAt(const Offset(200, 460));
    await t.pump(const Duration(seconds: 1));
    double at() => t
        .state<ScrollableState>(
          find
              .descendant(
                of: find.byType(MangaReader),
                matching: find.byType(Scrollable),
              )
              .first,
        )
        .position
        .pixels;
    await t.tapAt(const Offset(200, 850));
    await t.pump(const Duration(milliseconds: 400));
    for (var i = 0; i < 30 && at() == 0; i++) {
      await pumpIo(t);
    }
    await t.pump(const Duration(seconds: 1));
    // The first one had its end cut by the screen; then the second.
    final first = at();
    await t.tapAt(const Offset(200, 850));
    await t.pump(const Duration(milliseconds: 400));
    for (var i = 0; i < 30 && at() == first; i++) {
      await pumpIo(t);
    }
    await t.pump(const Duration(seconds: 1));
    // The second picture lies in the middle of the screen.
    final dpr = t.view.devicePixelRatio;
    final wide = 1080 / dpr / 200, view = 2400 / dpr;
    expect(at(), closeTo((550 + 200) * wide - view / 2, 12));

    await t.longPressAt(const Offset(200, 460));
    await t.pump(const Duration(seconds: 1));
    await t.ensureVisible(find.byKey(const Key('mangaPage_best')));
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.byKey(const Key('mangaPage_best')));
    await pumpUntil(t, find.byKey(const Key('best_2')));
    await t.tap(find.byKey(const Key('bestPick_0')));
    await t.tap(find.byKey(const Key('bestPick_2')));
    await t.pump();
    final was = v.get(n.id)!.attachments.length;
    await t.tap(find.byKey(const Key('bestNote')));
    for (var i = 0; i < 60 && v.get(n.id)!.attachments.length < was + 2; i++) {
      await pumpIo(t);
    }
    expect(
      [for (final a in v.get(n.id)!.attachments.skip(was)) a.name],
      ['Глава 1, кадр 1.jpg', 'Глава 1, кадр 3.jpg'],
    );
    await t.pump(const Duration(seconds: 8));
  });
}
