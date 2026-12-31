import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/app_state.dart';
import 'package:notty/data/manga.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/page_fix.dart';
import 'package:notty/data/page_zip.dart';
import 'package:notty/data/phone_folder.dart';
import 'package:notty/ui/manga/comic_check_screen.dart';
import 'package:notty/ui/manga/manga_reader.dart';
import 'package:notty/ui/manga/pages_screen.dart';

import 'fakes.dart';
import 'helpers.dart';

/// A page with a drawing of its own ([seed]), the same at any size.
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

Future<File> _zip(String path, List<Uint8List> pages) async {
  final f = File(path);
  final z = await ZipOut.create(f);
  for (final (i, b) in pages.indexed) {
    await z.addBytes('стр ${i + 1}.png', b);
  }
  await z.addBytes('ComicInfo.xml', Uint8List.fromList('<a/>'.codeUnits));
  await z.close();
  return f;
}

/// Eight pages: the third is cut short, the fifth is no picture, the last
/// two are small.
Future<List<Uint8List>> _spoiled() async => [
  await _draw(1),
  await _draw(2),
  Uint8List.sublistView(await _draw(3), 0, 1500),
  await _draw(4),
  Uint8List.fromList('<html>403</html>'.codeUnits),
  await _draw(6),
  await _draw(7, w: 100, h: 150),
  await _draw(8, w: 100, h: 150),
];

Future<Node> _title(AppState app, {int count = 1}) async {
  final root = await tempDir();
  for (var i = 1; i <= count; i++) {
    await _zip('${root.path}/Кит $i.zip', await _spoiled());
  }
  await takeIn(app.vault, (await scanFolder(root))!, null, await tempDir());
  return app.vault.allNotes().single;
}

Future<List<PageFacts>> _facts(AppState app, Node n) async {
  final z = await PageZip.open(sealed(app.vault, chaptersOf(n).first.att));
  return [for (final e in z.pages()) await lookAtPage(PageSource.of(z, e))];
}

Future<void> _until(WidgetTester t, bool Function() ok) async {
  for (var i = 0; i < 80 && !ok(); i++) {
    await pumpIo(t, rounds: 10);
    await t.pump(const Duration(milliseconds: 300));
  }
  expect(ok(), isTrue);
}

bool _here(Finder f) => f.evaluate().isNotEmpty;

Future<void> _close(WidgetTester t) async {
  for (var i = 0; i < 6; i++) {
    await pumpIo(t, rounds: 5);
    await t.pump(const Duration(seconds: 3));
  }
}

/// All green as a site makes of what it did not understand, or a wood.
Future<Uint8List> _green({bool wood = false}) async {
  final rec = ui.PictureRecorder();
  final c = Canvas(rec)
    ..drawColor(const Color(0xFF00A000), BlendMode.src)
    ..drawRect(
      const Rect.fromLTWH(20, 20, 60, 90),
      Paint()..color = const Color(0xFF104010),
    );
  if (wood) {
    c.drawRect(
      const Rect.fromLTWH(0, 0, 200, 60),
      Paint()..color = const Color(0xFFB0D0FF),
    );
  }
  final im = await rec.endRecording().toImage(200, 300);
  final d = await im.toByteData(format: ui.ImageByteFormat.png);
  return d!.buffer.asUint8List();
}

void main() {
  testWidgets('a page gone green all over is said to be spoiled', (t) async {
    await t.runAsync(() async {
      final bad = await _green(), wood = await _green(wood: true);
      final f = await lookAtPage(PageSource('a.png', () async => bad));
      expectSync(f.fault, contains('зелёная'));
      final w = await lookAtPage(PageSource('b.png', () async => wood));
      expectSync(w.fault, isEmpty);
    });
  });

  testWidgets('pages that do not open and poor ones are told apart', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    await io(t, () async {
      final f = await _facts(app, await _title(app));
      expectSync(
        [for (final x in f) x.broken],
        [false, false, true, false, true, false, false, false],
      );
      expectSync(f[4].fault, 'внутри не картинка');
      final norm = PageNorm.of(f);
      expectSync(norm.width, 200);
      expectSync(
        [for (final x in f) norm.poor(x).isNotEmpty],
        [false, false, false, false, false, false, true, true],
      );
      PageFacts jpeg(int kb, double detail) => PageFacts(
        bytes: kb << 10,
        width: 800,
        height: 1200,
        format: 'JPEG',
        detail: detail,
        hash: 1,
      );
      final heavy = PageNorm.of([
        for (var i = 0; i < 6; i++) jpeg(400, 10),
        jpeg(60, 10),
      ]);
      expectSync(heavy.poor(jpeg(60, 10)), contains('сжата'));
      expectSync(heavy.poor(jpeg(60, 1)), '');
      expectSync(heavy.poor(jpeg(200, 10)), '');
      // An empty page weighs little, and is not poor for that.
      final white = await lookAtPage(
        PageSource('a.png', () async => _blank(200, 300)),
      );
      expectSync(norm.poor(white), '');
    });
    await _close(t);
  });

  testWidgets('the same pages are found in a file with others among them', (
    t,
  ) async {
    await io(t, () async {
      Future<int?> of(int s, [int w = 200]) async => (await lookAtPage(
        PageSource('a.png', () => _draw(s, w: w, h: w * 3 ~/ 2)),
      )).hash;
      final mine = [
        await of(1),
        await of(2),
        null,
        await of(4),
        null,
        await of(6, 100),
      ];
      // A page of the translators first, one more in the middle.
      final theirs = [
        for (final s in [90, 1, 2, 3, 4, 5, 6, 91]) await of(s, 300),
      ];
      final (to, sure) = matchPages(mine, theirs);
      expectSync(sure, isTrue);
      expectSync(to, [1, 2, 3, 4, 5, 6]);
      final (other, no) = matchPages(mine, [
        for (var s = 40; s < 44; s++) await of(s),
      ]);
      expectSync(no, isFalse);
      expectSync(other, everyElement(isNull));
    });
  });

  testWidgets('written anew: order, place, archive mark, way back', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    await io(t, () async {
      final v = app.vault;
      final n = await _title(app);
      final list = chaptersOf(n)..single.sent = 5;
      final id = list.single.id, was = list.single.size;
      setChapters(n, list);
      setMangaPlace(n, (chapter: id, page: 5, into: 0.5));
      final z = await PageZip.open(sealed(v, list.single.att));
      final p = z.pages();
      final f = File('${(await tempDir()).path}/a.zip');
      final better = await _draw(3);
      await writePages(f, [
        PageSource.of(z, p[5]),
        PageSource('b.png', () async => better),
        PageSource('c.png', () => throw const FileSystemException()),
      ], rest: z);
      await putPages(v, n, id, f, placeOf: (i) => i == 5 ? 0 : 1);
      var c = chaptersOf(n).single;
      expectSync((c.pages, c.sent), (3, 0));
      expectSync(mangaPlace(n)!.page, 0);
      final now = await PageZip.open(sealed(v, c.att));
      expectSync(await now.read(now.pages()[1]), better);
      expectSync(now.entries.map((e) => e.name), contains('ComicInfo.xml'));
      expectSync(oldPagesOf(n), {id: was});
      expectSync(await oldPagesBack(v, n, id), isTrue);
      c = chaptersOf(n).single;
      expectSync((c.pages, c.size), (8, was));
      expectSync(oldPagesOf(n), isEmpty);
      await putPages(v, n, id, f);
      final orig = chapterFile(n, chaptersOf(n).single)!.orig!;
      await dropOldPages(v, n, {id});
      expectSync(v.store.attachmentFile(orig).existsSync(), isFalse);
      expectSync(chaptersOf(n).single.pages, 3);
    });
    await _close(t);
  });

  testWidgets('from the reader: a page that does not open is replaced', (
    t,
  ) async {
    final (app, services) = await startApp(t);
    await setupVault(t);
    final n = await io(t, () => _title(app));
    final id = chaptersOf(n).single.id;
    setMangaPlace(n, (chapter: id, page: 4, into: 0));
    unawaited(
      readManga(t.element(find.byType(Scaffold).last), n, chaptersOf(n).single),
    );
    await _until(t, () => _here(find.byKey(const Key('pageSwap_4'))));
    final good = await io(t, () async {
      final f = File('${(await tempDir()).path}/new.png');
      await f.writeAsBytes(await _draw(5));
      return f;
    });
    services.images.add(good);
    await t.tap(find.byKey(const Key('pageSwap_4')));
    await _until(t, () => _here(find.byKey(const Key('pagesFrom_photos'))));
    await t.tap(find.byKey(const Key('pagesFrom_photos')));
    await _until(t, () => _here(find.byKey(const Key('pagesSave'))));
    await t.tap(find.byKey(const Key('pagesSave')));
    await _until(t, () => !_here(find.byType(PagesScreen)));
    final f = await io(t, () => _facts(app, n));
    expect(f[4].broken, isFalse);
    expect(f[2].broken, isTrue);
    expect(chaptersOf(n).single.pages, 8);
    await _until(t, () => !_here(find.byKey(const Key('pageSwap_4'))));
    expect(find.byKey(Key('mangaPage_${id}_4')), findsOneWidget);
    Navigator.pop(t.element(find.byType(MangaReader)));
    await _close(t);
  });

  testWidgets('the whole comic is checked, better pages come from a file', (
    t,
  ) async {
    final (app, services) = await startApp(t);
    await setupVault(t);
    final n = await io(t, () => _title(app, count: 2));
    unawaited(checkComic(t.element(find.byType(Scaffold).last), n));
    await _until(t, () => _here(find.byKey(const Key('checkSum'))));
    expect(
      find.text('не открываются или обрезаны: 4, хуже остальных: 4'),
      findsOneWidget,
    );
    final c = chaptersOf(n).first;
    services.pickedFiles = [
      await io(t, () async {
        return _zip('${(await tempDir()).path}/better.zip', [
          await _draw(90, w: 400, h: 600),
          for (var s = 1; s <= 8; s++) await _draw(s, w: 400, h: 600),
        ]);
      }),
    ];
    await t.tap(find.byKey(Key('check_${c.id}')));
    await _until(t, () => _here(find.byKey(const Key('pagesBetter'))));
    await t.tap(find.byKey(const Key('pagesBetter')));
    await _until(t, () => _here(find.byKey(const Key('pagesFrom_file'))));
    await t.tap(find.byKey(const Key('pagesFrom_file')));
    await _until(t, () => _here(find.byKey(const Key('betterGo'))));
    // The bad ones are ticked, the good ones are not touched.
    expect(find.text('Заменить: 4 страницы'), findsOneWidget);
    await t.tap(find.byKey(const Key('betterGo')));
    await _until(t, () => _here(find.byKey(const Key('pagesSave'))));
    await t.tap(find.byKey(const Key('pagesSave')));
    await _until(t, () => !_here(find.byType(PagesScreen)));
    final f = await io(t, () => _facts(app, n));
    expect(
      [for (final x in f) x.width],
      [200, 200, 400, 200, 400, 200, 400, 400],
    );
    await _close(t);
  });
}

Future<Uint8List> _blank(int w, int h) async {
  final rec = ui.PictureRecorder();
  Canvas(rec).drawColor(const Color(0xFFFFFFFF), BlendMode.src);
  final i = await rec.endRecording().toImage(w, h);
  final d = await i.toByteData(format: ui.ImageByteFormat.png);
  return d!.buffer.asUint8List();
}
