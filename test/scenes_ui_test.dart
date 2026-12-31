import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/manga.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/page_fix.dart';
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
  testWidgets('cut anew: whole pictures, the place, the words, and back', (
    t,
  ) async {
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

      final r = await recutChapter(
        v,
        services,
        v.get(n.id)!,
        '1',
        const SceneWay(SceneMode.scenes),
      );
      expectSync((r!.was, r.now, r.cured, r.torn), (3, 3, 2, 0));
      n = v.get(n.id)!;
      final now = chaptersOf(n).single;
      expectSync(now.pages, 3);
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
      // Row 750 of the strip: page 2, half of it.
      expectSync(mangaPlace(n), (chapter: '1', page: 1, into: 0.5));
      final words = (await readWords(v, now, 'ru'))!;
      final b = words.pages[wordsKey(z.pages()[1])]!.single;
      expectSync(b.out, 'Привет');
      expectSync(b.box.t, closeTo((700 + 100 - 500) / 200, 0.001));
      expectSync(words.pages[wordsKey(z.pages()[0])], isEmpty);

      // Whole already: nothing is written.
      final size = now.size;
      final again = await recutChapter(
        v,
        services,
        n,
        '1',
        const SceneWay(SceneMode.scenes),
      );
      expectSync(
        (again!.cured, chaptersOf(v.get(n.id)!).single.size),
        (0, size),
      );

      expectSync(await oldPagesBack(v, v.get(n.id)!, '1'), isTrue);
      final back = await PageZip.open(
        sealed(v, chaptersOf(v.get(n.id)!).single.att),
      );
      expectSync(back.pages().map(wordsKey), old.map(wordsKey));
      await dir.delete(recursive: true);
    });
  });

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
      expectSync(oldPagesOf(v.get(n.id)!).keys, ['2']);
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
    for (var i = 0; i < 100 && oldPagesOf(v.get(n.id)!).isEmpty; i++) {
      await pumpIo(t);
    }
    await pumpIo(t);
    await t.pumpAndSettle();
    expect(find.byType(ScenesScreen), findsNothing);
    expect(chaptersOf(v.get(n.id)!).single.pages, 3);
    expect(oldPagesOf(v.get(n.id)!), hasLength(1));
    await t.pumpAndSettle(const Duration(seconds: 8));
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
}
