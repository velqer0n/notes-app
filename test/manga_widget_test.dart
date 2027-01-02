import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/app_state.dart';
import 'package:notty/data/folder_pack.dart' show packIterations;
import 'package:notty/data/manga.dart';
import 'package:notty/editor/gif.dart';
import 'package:notty/ui/manga/manga_page.dart';
import 'package:notty/data/page_zip.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/phone_folder.dart';
import 'package:notty/services/background_work.dart';
import 'package:notty/services/platform_services.dart';
import 'package:notty/ui/manga/phone_folder_screen.dart';
import 'package:notty/ui/manga/chapters_screen.dart';
import 'package:notty/ui/manga/manga_look.dart';
import 'package:notty/ui/manga/manga_reader.dart';
import 'package:notty/ui/share_in.dart';
import 'package:notty/ui/navigation.dart';

import 'package:notty/ui/screens/editor_screen.dart';

import 'fakes.dart';
import 'helpers.dart';

Future<List<int>> _zip(int pages, int w, int h, int seed) async {
  final dir = await tempDir();
  final a = Archive();
  for (var i = 1; i <= pages; i++) {
    final f = await writeImage(
      '${dir.path}/p.bmp',
      0x102030 * (seed + i) & 0xffffff,
      width: w,
      height: h,
    );
    final b = await f.readAsBytes();
    a.addFile(ArchiveFile('$i.bmp', b.length, b));
  }
  return ZipEncoder().encode(a);
}

/// A title with [count] chapters taken from a folder of the phone.
Future<Node> _title(
  WidgetTester tester,
  AppState app, {
  int count = 3,
  int pages = 4,
  int w = 30,
  int h = 45,
}) => io(tester, () async {
  final root = await tempDir();
  for (var i = 1; i <= count; i++) {
    File('${root.path}/Кит $i.zip')
        .writeAsBytesSync(await _zip(pages, w, h, i * 10));
  }
  await takeIn(app.vault, (await scanFolder(root))!, null, await tempDir());
  return app.vault.allNotes().single;
});

Future<void> _settle(WidgetTester tester) async {
  await pumpIo(tester, rounds: 25);
  await tester.pump(const Duration(milliseconds: 500));
  await tester.pump(const Duration(milliseconds: 500));
}

/// Until [ok]; files are written by the real clock.
Future<void> _until(WidgetTester tester, bool Function() ok) async {
  for (var i = 0; i < 60 && !ok(); i++) {
    await _settle(tester);
  }
  expect(ok(), isTrue);
}

Future<void> _close(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await pumpIo(tester, rounds: 10);
    await tester.pump(const Duration(seconds: 3));
  }
}

void main() {
  testWidgets('a folder is moved: what is safe here leaves the phone', (
    tester,
  ) async {
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    services.phoneOpen = true;
    final top = '${services.phoneRoot.path}/Download/Кит';
    await io(tester, () async {
      await Directory('$top/Музыка').create(recursive: true);
      for (final i in [1, 2]) {
        File('$top/Кит $i.zip').writeAsBytesSync(await _zip(3, 30, 45, i));
      }
      File('$top/Музыка/песня.mp3').writeAsBytesSync([1, 2, 3, 4]);
    });
    unawaited(
      addPhoneFolder(
        tester.element(find.byType(Scaffold).last),
        null,
        path: top,
      ),
    );
    await _until(
      tester,
      () => find.byKey(const Key('phoneMove')).evaluate().isNotEmpty,
    );
    await tester.tap(find.byKey(const Key('phoneMove')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Переместить · '), findsOneWidget);
    await tester.tap(find.byKey(const Key('phoneGo')));
    await _until(
      tester,
      () => BackgroundWork.instance.tasks.any((t) => !t.running),
    );
    final task = BackgroundWork.instance.tasks.single;
    expect(task.result, contains('с телефона убрано 3'));
    // The folder went with its files, the main one stays.
    expect(Directory(top).existsSync(), isFalse);
    expect(Directory('${services.phoneRoot.path}/Download').existsSync(), true);
    expect(
      app.vault.allNotes().expand((n) => n.attachments).map((a) => a.name),
      contains('песня.mp3'),
    );
    await _close(tester);
  });

  testWidgets('a folder of the phone is allowed, chosen, taken, read', (
    tester,
  ) async {
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    await io(tester, () async {
      final d = Directory('${services.phoneRoot.path}/Download');
      await d.create(recursive: true);
      for (final i in [7, 8]) {
        File('${d.path}/Синий кит $i.zip')
            .writeAsBytesSync(await _zip(3, 30, 45, i));
      }
      File('${d.path}/a.rar').writeAsBytesSync([1, 2, 3]);
    });
    unawaited(
      showCreateSheet(tester.element(find.byType(Scaffold).last), null),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('createPhone')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('phoneAllow')));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await _settle(tester);
    await tester.tap(find.byKey(const Key('dir_Download')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('phoneTake')));
    await _until(
      tester,
      () => find.byKey(const Key('phoneGo')).evaluate().isNotEmpty,
    );
    expect(find.text('Синий кит'), findsOneWidget);
    expect(find.textContaining('2 главы · 7–8'), findsOneWidget);
    expect(find.textContaining('rar/7z'), findsOneWidget);
    await tester.tap(find.byKey(const Key('phoneGo')));
    await _until(
      tester,
      () => BackgroundWork.instance.tasks.any((t) => !t.running),
    );
    final task = BackgroundWork.instance.tasks.single;
    expect(task.result, 'добавлено: 2 главы');
    final folder = app.vault.all.firstWhere((n) => n.isFolder);
    expect(folder.title, 'Загрузки');
    final n = app.vault.allNotes().single;
    expect(n.parentId, folder.id);

    // «Удалить с телефона» takes only what was copied.
    task.action!(tester.element(find.byType(Scaffold).last));
    await tester.pumpAndSettle();
    await tester.tap(find.text('УДАЛИТЬ'));
    await _settle(tester);
    expect(
      Directory('${services.phoneRoot.path}/Download')
          .listSync()
          .map((e) => e.path.split('/').last),
      ['a.rar'],
    );

    unawaited(openNode(tester.element(find.byType(Scaffold).last), n));
    await _settle(tester);
    expect(find.text('2 главы · 7–8'), findsOneWidget);
    // What came before the first chapter here: asked once.
    expect(find.text('Главы 1–6 уже прочитаны?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('beforeYes')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('watchLongAgo')));
    await _settle(tester);
    expect(find.byKey(const Key('beforeYes')), findsNothing);
    expect(app.vault.get(n.id)!.data['progress'], 6);
    await tester.ensureVisible(find.byKey(const Key('chaptersRead')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chaptersRead')));
    await _settle(tester);
    expect(find.byType(MangaReader), findsOneWidget);
    expect(find.text('1 из 3'), findsOneWidget);
    expect(services.screenKeptOn, isTrue);
    // By its name into the note it lies in, and back to the same page.
    await tester.tap(find.byKey(const Key('mangaNote')));
    await _settle(tester);
    expect(find.byType(EditorScreen), findsWidgets);
    expect(find.byType(MangaReader), findsNothing);
    Navigator.of(tester.element(find.byType(EditorScreen).last)).pop();
    await _settle(tester);
    expect(find.text('1 из 3'), findsOneWidget);
    expect(find.byKey(const Key('workBar')), findsNothing);
    await tester.tap(find.byType(BackButton).last);
    await _settle(tester);
    expect(services.screenKeptOn, isFalse);
    await _close(tester);
  });

  testWidgets('pages turn by the edges, right to left, into the next chapter', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final n = await _title(tester, app);
    unawaited(readManga(tester.element(find.byType(Scaffold).last), n));
    await _settle(tester);
    final size = tester.getSize(find.byType(MangaReader));
    final left = Offset(size.width * 0.1, size.height / 2);
    final right = Offset(size.width * 0.9, size.height / 2);
    String count() =>
        (tester.widget(find.byKey(const Key('mangaCount'))) as Text).data!;
    Future<void> tap(Offset at) async {
      await tester.tapAt(at);
      await _settle(tester);
    }

    expect(count(), '1 из 4');
    await tap(left);
    expect(count(), '2 из 4');
    await tap(right);
    expect(count(), '1 из 4');
    for (var i = 0; i < 3; i++) {
      await tap(left);
    }
    expect(count(), '4 из 4');
    // On into the second chapter without a stop.
    await tap(left);
    expect(count(), '1 из 4');
    expect(find.text('Глава 2'), findsOneWidget);
    // And back over the edge of what is open.
    await tester.pump(const Duration(seconds: 4));
    await _settle(tester);
    var now = chaptersOf(app.vault.get(n.id)!);
    expect(now.map((c) => c.read), [true, false, false]);
    expect(app.vault.get(n.id)!.data['progress'], 1);
    expect(mangaPlace(app.vault.get(n.id)!)!.chapter, now[1].id);

    // The bars go by a tap in the middle and come back.
    await tester.tapAt(size.center(Offset.zero));
    await _settle(tester);
    expect(find.byKey(const Key('mangaCount')), findsNothing);
    await tester.tapAt(size.center(Offset.zero));
    await _settle(tester);
    // Left to right, when the title is such.
    await tester.tap(find.byKey(const Key('mangaLook')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Слева направо'));
    await _settle(tester);
    await tester.tapAt(const Offset(20, 20));
    await _settle(tester);
    expect(count(), '1 из 4');
    await tap(right);
    expect(count(), '2 из 4');
    await _close(tester);
  });

  testWidgets('a lying phone shows two pages, the first one alone', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    // startApp sets a size of its own.
    tester.view.physicalSize = const Size(2400, 1080);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final n = await _title(tester, app, pages: 5);
    unawaited(readManga(tester.element(find.byType(Scaffold).last), n));
    await _settle(tester);
    final size = tester.getSize(find.byType(MangaReader));
    await tester.tapAt(Offset(size.width * 0.1, size.height / 2));
    await _settle(tester);
    expect(find.text('2 из 5'), findsOneWidget);
    await tester.tapAt(Offset(size.width * 0.1, size.height / 2));
    await _settle(tester);
    expect(find.text('4 из 5'), findsOneWidget);
    // Turned upright: the same page.
    tester.view.physicalSize = const Size(1080, 2400);
    await _settle(tester);
    expect(find.text('4 из 5'), findsOneWidget);
    await _close(tester);
  });

  testWidgets('a strip scrolls on and on, and is left where it was', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    // One page is taller than one piece of it.
    final n = await _title(tester, app, pages: 2, w: 10, h: 5000);
    expect(chaptersOf(n).first.strip, isTrue);
    unawaited(readManga(tester.element(find.byType(Scaffold).last), n));
    await _settle(tester);
    final list = find.byType(CustomScrollView).last;
    ScrollPosition pos() => tester
        .state<ScrollableState>(
          find.descendant(of: list, matching: find.byType(Scrollable)).first,
        )
        .position;
    final page = tester.getSize(list).width * 500;
    // The second chapter is there already.
    expect(pos().maxScrollExtent, greaterThan(page * 3));
    pos().jumpTo(page + 30);
    await _settle(tester);
    expect(find.text('2 из 2'), findsOneWidget);
    pos().jumpTo(page * 2 + 400);
    await _settle(tester);
    expect(find.text('Глава 2'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    await _settle(tester);
    expect(chaptersOf(app.vault.get(n.id)!).first.read, isTrue);
    // Closer by a double tap, the same spot under the finger.
    final before = pos().pixels;
    final mid = tester.getCenter(find.byType(MangaReader));
    await tester.tapAt(mid);
    await tester.pump(kDoubleTapMinTime);
    await tester.tapAt(mid);
    await _settle(tester);
    expect(
      pos().pixels + mid.dy,
      moreOrLessEquals((before + mid.dy) * 2, epsilon: 300),
    );
    final into = mangaPlace(app.vault.get(n.id)!)!;
    await tester.tap(find.byType(BackButton).last);
    await _settle(tester);
    unawaited(readManga(tester.element(find.byType(Scaffold).last), n));
    await _settle(tester);
    expect(find.text('Глава 2'), findsOneWidget);
    expect(pos().pixels, moreOrLessEquals(into.into * page, epsilon: 500));
    await _close(tester);
  });

  testWidgets('a strip goes by itself until it is touched', (tester) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final n = await _title(tester, app, count: 1, pages: 2, w: 10, h: 5000);
    unawaited(readManga(tester.element(find.byType(Scaffold).last), n));
    await _settle(tester);
    ScrollPosition pos() => tester
        .state<ScrollableState>(
          find
              .descendant(
                of: find.byType(CustomScrollView).last,
                matching: find.byType(Scrollable),
              )
              .first,
        )
        .position;
    Future<double> second() async {
      final was = pos().pixels;
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      return pos().pixels - was;
    }

    await tester.tap(find.byKey(const Key('mangaFaster')));
    await _settle(tester);
    expect(MangaLook.fromJson(app.vault.settings.manga).speed, 5);
    await tester.tap(find.byKey(const Key('mangaAuto')));
    await tester.pump();
    expect(find.byKey(const Key('mangaAuto')), findsNothing);
    await tester.pump(const Duration(milliseconds: 50));
    final by = const MangaLook(speed: 5).perSecond;
    expect(await second(), moreOrLessEquals(by, epsilon: 6));
    // A finger lying on it holds it.
    final mid = tester.getCenter(find.byType(MangaReader));
    final g = await tester.startGesture(mid);
    expect(await second(), moreOrLessEquals(0, epsilon: 6));
    await g.cancel();
    await tester.pump();
    expect(await second(), greaterThan(by / 2));
    await tester.tapAt(mid);
    await _settle(tester);
    expect(find.byKey(const Key('mangaAuto')), findsOneWidget);
    expect(await second(), 0);
    // The end of all: it stops and says so with the bars.
    await tester.tap(find.byKey(const Key('mangaAuto')));
    await tester.pump();
    pos().jumpTo(pos().maxScrollExtent - 5);
    await second();
    await _settle(tester);
    expect(find.byKey(const Key('mangaAuto')), findsOneWidget);
    await tester.tap(find.byType(BackButton).last);
    await _close(tester);
  });

  testWidgets('a page is jumped to by its small picture', (tester) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final n = await _title(tester, app, count: 1, pages: 9);
    unawaited(readManga(tester.element(find.byType(Scaffold).last), n));
    await _settle(tester);
    expect(find.byKey(const Key('mangaAuto')), findsNothing);
    await tester.tap(find.byKey(const Key('mangaPages')));
    await _settle(tester);
    await _settle(tester);
    expect(
      tester
          .widget<RawImage>(
            find.descendant(
              of: find.byKey(const Key('mangaThumb_6')),
              matching: find.byType(RawImage),
            ),
          )
          .image,
      isNotNull,
    );
    await tester.tap(find.byKey(const Key('mangaThumb_6')));
    await _settle(tester);
    expect(find.text('7 из 9'), findsOneWidget);
    await tester.tap(find.byType(BackButton).last);
    await _close(tester);
  });

  testWidgets('small pages under the line: jumped to, put away', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final n = await _title(tester, app, count: 1, pages: 30);
    unawaited(readManga(tester.element(find.byType(Scaffold).last), n));
    await _settle(tester);
    await _settle(tester);
    await tester.tap(find.byKey(const Key('mangaStrip_3')));
    await _settle(tester);
    expect(find.text('4 из 30'), findsOneWidget);
    // The line leads the row along.
    final line = tester.widget<Slider>(find.byKey(const Key('mangaSlider')));
    line.onChanged!(25);
    await _settle(tester);
    expect(find.byKey(const Key('mangaStrip_25')), findsOneWidget);
    expect(find.byKey(const Key('mangaStrip_3')), findsNothing);
    line.onChangeEnd!(25);
    await _settle(tester);
    expect(find.text('26 из 30'), findsOneWidget);
    await tester.tap(find.byKey(const Key('mangaStripOn')));
    await _settle(tester);
    expect(find.byKey(const Key('mangaStrip')), findsNothing);
    expect(app.settings.views['mangaStrip'], isFalse);
    await tester.tap(find.byType(BackButton).last);
    await _close(tester);
  });

  testWidgets('a page is changed in the editor, the old one can be back', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final n = await _title(tester, app, count: 1, pages: 3);
    final v = app.vault;
    Future<List<(int, int)?>> sizes() async {
      late List<(int, int)?> out;
      await io(tester, () async {
        final z = await PageZip.open(sealed(v, chaptersOf(n).single.att));
        out = [for (final e in z.pages()) await z.sizeOf(e)];
      });
      return out;
    }

    final was = await sizes();
    final files = n.attachments.length;
    unawaited(readManga(tester.element(find.byType(Scaffold).last), n));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('mangaStrip_1')));
    await _settle(tester);
    await tester.longPressAt(tester.getCenter(find.byType(MangaReader)));
    await _settle(tester);
    await tester.ensureVisible(find.byKey(const Key('mangaPage_edit')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('mangaPage_edit')));
    await _until(
      tester,
      () => find.byKey(const Key('ratio_square')).evaluate().isNotEmpty,
    );
    await tester.tap(find.byKey(const Key('ratio_square')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('editorSave')));
    await _until(
      tester,
      () => find.byKey(const Key('editorSave')).evaluate().isEmpty,
    );
    await _settle(tester);
    final now = await sizes();
    expect(now[0], was[0]);
    expect(now[2], was[2]);
    expect(now[1]!.$1, now[1]!.$2, reason: 'square now');
    expect(n.attachments, hasLength(files));
    expect(find.text('2 из 3'), findsOneWidget);
    await tester.tap(find.text('ВЕРНУТЬ'));
    await _settle(tester);
    await _settle(tester);
    expect(await sizes(), was);
    await tester.tap(find.byType(BackButton).last);
    await _close(tester);
  });

  testWidgets('a strip is pinched smaller than the screen, and back', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final n = await _title(tester, app, count: 1, pages: 2, w: 10, h: 5000);
    final c = chaptersOf(n).first;
    unawaited(readManga(tester.element(find.byType(Scaffold).last), n));
    final page = find.byKey(Key('strip_${c.id}_0_0'));
    await _until(tester, () => page.evaluate().isNotEmpty);
    final whole = tester.getSize(page).width;
    Future<void> pinch(double from, double to) async {
      final mid = tester.getCenter(find.byType(MangaReader));
      final one = await tester.startGesture(mid - Offset(0, from));
      final two = await tester.startGesture(mid + Offset(0, from));
      await one.moveTo(mid - Offset(0, to));
      await two.moveTo(mid + Offset(0, to));
      await one.up();
      await two.up();
      await _settle(tester);
    }

    await pinch(200, 100);
    expect(tester.getSize(page).width, closeTo(whole / 2, whole * 0.06));
    await pinch(100, 200);
    expect(tester.getSize(page).width, closeTo(whole, 1));
    await _close(tester);
  });

  testWidgets('the brightness slider stays where it was moved', (tester) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final n = await _title(tester, app, count: 1);
    unawaited(readManga(tester.element(find.byType(Scaffold).last), n));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('mangaLook')));
    await _settle(tester);
    final slider = find.byKey(const Key('mangaLight'));
    final box = tester.getRect(slider);
    await tester.tapAt(Offset(box.left + box.width * 0.9, box.center.dy));
    await _settle(tester);
    expect(tester.widget<Slider>(slider).value, greaterThan(0.8));
    await _close(tester);
  });

  testWidgets('a chapter gets another name, several get numbers', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final n = await _title(tester, app);
    unawaited(openChapters(tester.element(find.byType(Scaffold).last), n));
    await _settle(tester);
    final ids = [for (final c in chaptersOf(n)) c.id];
    Future<void> tap(String key) async {
      await tester.tap(find.byKey(Key(key)));
      await tester.pumpAndSettle();
    }

    await tester.longPress(find.byKey(Key('chapter_${ids[0]}')));
    await tester.pumpAndSettle();
    await tap('chName');
    await tester.enterText(find.byKey(const Key('renameNumber')), '2');
    await tap('renameSave');
    expect(find.textContaining('таким номером уже есть'), findsOneWidget);
    // The same number under another name is another version of it.
    await tester.enterText(find.byKey(const Key('renameName')), 'цветная');
    await tap('renameSave');
    await _settle(tester);
    expect(find.text('Глава 2 · цветная'), findsOneWidget);
    expect(find.text('Глава 2'), findsOneWidget);
    await tester.longPress(find.byKey(Key('chapter_${ids[0]}')));
    await tester.pumpAndSettle();
    await tap('chName');
    await tester.enterText(find.byKey(const Key('renameNumber')), '1');
    await tester.enterText(find.byKey(const Key('renameName')), 'Встреча');
    await tap('renameSave');
    await _settle(tester);
    expect(find.text('Глава 1 · Встреча'), findsOneWidget);

    // The name off and the number left, for one chapter too.
    await tester.longPress(find.byKey(Key('chapter_${ids[0]}')));
    await tester.pumpAndSettle();
    await tap('chName');
    await tap('renameNoNames');
    await tap('renameSave');
    await _settle(tester);
    expect(find.text('Глава 1 · Встреча'), findsNothing);
    expect(find.text('Глава 1'), findsOneWidget);

    await tester.longPress(find.byKey(Key('chapter_${ids[0]}')));
    await tester.pumpAndSettle();
    await tap('chapter_${ids[1]}');
    await tap('chapter_${ids[2]}');
    await tap('chName');
    await tester.enterText(find.byKey(const Key('renameVolume')), '4');
    await tester.enterText(find.byKey(const Key('renameNumber')), '11');
    await tap('renameNoNames');
    await tap('renameSave');
    await _settle(tester);
    expect(
      [for (final c in chaptersOf(app.vault.get(n.id)!)) c.label],
      ['Том 4, глава 11', 'Том 4, глава 12', 'Том 4, глава 13'],
    );
    await _close(tester);
  });

  test('which way pages go is chosen once, for every title', () {
    expect(MangaLook.fromJson(const {}).ltr, isFalse);
    final l = const MangaLook().copyWith(ltr: true);
    expect(MangaLook.fromJson(l.toJson()).ltr, isTrue);
    // A comic with its own way does not ask what is chosen for all.
    final n = Node(
      id: 'n',
      type: NodeType.note,
      createdAt: DateTime(2020),
      updatedAt: DateTime(2020),
    );
    expect(ltrOf(n, l), isTrue);
    n.data['mangaWay'] = 'rtl';
    expect(ltrOf(n, l), isFalse);
    n.data['mangaWay'] = 'ltr';
    expect(ltrOf(n, const MangaLook()), isTrue);
  });

  testWidgets(
    'chapters are picked by their pages and get a note of their own',
    (tester) async {
      final (app, s) = await startApp(tester);
      await setupVault(tester);
      final n = await _title(tester, app, count: 6);
      final all = chaptersOf(n);
      unawaited(openChapters(tester.element(find.byType(Scaffold).last), n));
      await _settle(tester);
      await tester.tap(find.byKey(const Key('chaptersMenu')));
      await _settle(tester);
      await tester.tap(find.byKey(const Key('chaptersSplit')));
      await _until(
        tester,
        () => find
            .descendant(
              of: find.byKey(Key('split_${all.first.id}')),
              matching: find.byType(Image),
            )
            .evaluate()
            .isNotEmpty,
      );
      await tester.longPress(find.byKey(Key('split_${all.first.id}')));
      await _settle(tester);
      expect(find.byKey(const Key('splitPeek')), findsOneWidget);
      await tester.tap(find.byTooltip('Закрыть'));
      await _settle(tester);
      Future<void> send(List<Chapter> l, String how, [String? name]) async {
        for (final c in l) {
          await tester.ensureVisible(find.byKey(Key('split_${c.id}')));
          await tester.tap(find.byKey(Key('split_${c.id}')));
        }
        await _settle(tester);
        await tester.tap(find.byKey(const Key('splitMove')));
        await _settle(tester);
        await tester.tap(find.byKey(Key(how)));
        await _settle(tester);
        if (name == null) return;
        await tester.enterText(find.byType(TextField).last, name);
        await _settle(tester);
        await tester.tap(find.text('ДАЛЬШЕ'));
        await _settle(tester);
      }

      // One to «Лис», two apart, one more to «Лис»; nothing moves before.
      await send([all[1]], 'splitNew', 'Лис');
      await send([all[2], all[3]], 'splitEach');
      await send([all[4]], 'splitPile_0');
      expect(chaptersOf(n), hasLength(6));
      expect(find.byKey(Key('splitTo_${all[4].id}')), findsOneWidget);
      await tester.tap(find.byKey(const Key('splitCarry')));
      await _settle(tester);
      await tester.enterText(find.byKey(const Key('splitName_1')), 'Ёж');
      await _settle(tester);
      await tester.tap(find.byKey(const Key('splitGo')));
      Node? named(String t) =>
          app.vault.all.where((x) => x.title == t).firstOrNull;
      await _until(tester, () => find.text('ВЕРНУТЬ').evaluate().isNotEmpty);
      expect(chaptersOf(n).map((c) => c.id), [all[0].id, all[5].id]);
      expect(chaptersOf(named('Лис')!).map((c) => c.id), [
        all[1].id,
        all[4].id,
      ]);
      expect(chaptersOf(named('Ёж')!).single.id, all[2].id);
      // No name in the file: the comic's own with a number, not «Глава 4».
      expect(chaptersOf(named('Кит 3')!).single.id, all[3].id);
      for (final t in ['Лис', 'Ёж', 'Кит 3']) {
        expect(chaptersOf(named(t)!).first.number, '1');
        expect(chaptersBefore(named(t)!), 0);
      }
      // All of it back at once.
      await tester.tap(find.text('ВЕРНУТЬ'));
      await _until(tester, () => chaptersOf(n).length == 6);
      await _until(tester, () => named('Лис')!.isTrashed);
      await _close(tester);
    },
  );

  testWidgets('a page looked at closely turns when pulled past its side', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final n = await _title(tester, app);
    unawaited(readManga(tester.element(find.byType(Scaffold).last), n));
    await _settle(tester);
    int at() => tester
        .widget<PageView>(find.byType(PageView))
        .controller!
        .page!
        .round();
    final mid = tester.getCenter(find.byType(MangaReader));
    Future<void> zoom() async {
      await tester.tapAt(mid);
      await tester.pump(const Duration(milliseconds: 80));
      await tester.tapAt(mid);
      await _settle(tester);
    }

    await zoom();
    // To the left side of it, not further: the same page.
    final wide = tester.getSize(find.byType(MangaReader)).width;
    final toSide = Offset(wide * 0.75 + 30, 0);
    await tester.dragFrom(mid - const Offset(150, 0), toSide);
    await _settle(tester);
    expect(at(), 0);
    // Right to left: the next one is on the left.
    await tester.dragFrom(mid - const Offset(150, 0), const Offset(300, 0));
    await _settle(tester);
    expect(at(), 1);
    // The new page is whole: it turns by an ordinary swipe.
    await tester.dragFrom(mid - const Offset(150, 0), const Offset(500, 0));
    await _settle(tester);
    expect(at(), 2);
    // Close up a tap at the edge turns as well, and shows no bars.
    await zoom();
    final side = Offset(wide, 0);
    await tester.tapAt(mid - side * 0.45);
    await _settle(tester);
    expect(at(), 3);
    await tester.tapAt(mid + side * 0.45);
    await _settle(tester);
    expect(at(), 2);
    // The one left close up is whole again: an ordinary swipe turns it.
    await tester.dragFrom(mid - const Offset(150, 0), const Offset(500, 0));
    await _settle(tester);
    expect(at(), 3);
    await tester.tapAt(mid + side * 0.45);
    await _settle(tester);
    // At its side a short flick is enough.
    await zoom();
    await tester.dragFrom(mid - const Offset(150, 0), toSide);
    await _settle(tester);
    expect(at(), 2);
    await tester.flingFrom(
      mid - const Offset(100, 0),
      const Offset(60, 0),
      900,
    );
    await _settle(tester);
    expect(at(), 3);
    await tester.tapAt(mid + side * 0.45);
    await _settle(tester);
    expect(at(), 2);
    // In one sweep from the middle of it, far past its side.
    await zoom();
    await tester.dragFrom(
      mid - const Offset(150, 0),
      toSide + Offset(wide * 0.3, 0),
    );
    await _settle(tester);
    expect(at(), 3);
    await tester.tapAt(mid + side * 0.45);
    await _settle(tester);
    expect(at(), 2);
    // And back, close up.
    await zoom();
    await tester.dragFrom(mid + const Offset(150, 0), -toSide);
    await _settle(tester);
    expect(at(), 2);
    await tester.dragFrom(mid + const Offset(150, 0), const Offset(-300, 0));
    await _settle(tester);
    expect(at(), 1);
    await _close(tester);
  });

  testWidgets('the window lies still while a chapter is read', (tester) async {
    final (app, s) = await startApp(tester);
    await setupVault(tester);
    final n = await _title(tester, app, count: 1);
    unawaited(readManga(tester.element(find.byType(Scaffold).last), n));
    await _settle(tester);
    expect(s.liesUnderCutout, isTrue);
    Navigator.of(tester.element(find.byType(MangaReader))).pop();
    await _settle(tester);
    await _close(tester);
    expect(s.liesUnderCutout, isFalse);
  });

  testWidgets('to the archive, off the phone, and back by sharing', (
    tester,
  ) async {
    packIterations = 1000;
    addTearDown(() => packIterations = 150000);
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    final n = await _title(tester, app);
    final ctx = tester.element(find.byType(Scaffold).last);
    unawaited(openChapters(ctx, n));
    await _settle(tester);
    final ids = [for (final c in chaptersOf(n)) c.id];
    await tester.longPress(find.byKey(Key('chapter_${ids[0]}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('chapter_${ids[1]}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chSend')));
    await _settle(tester);
    await tester.enterText(find.byKey(const Key('archivePassword')), 'тайна');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('archiveGo')));
    await _until(tester, () => services.sharedFiles.isNotEmpty);
    await _settle(tester);
    expect(services.sharedFiles.single.path, endsWith('Кит 1–2.notty'));
    expect(app.vault.settings.manga['pw'], 'тайна');
    // Nothing went by itself.
    expect(chaptersOf(app.vault.get(n.id)!).any((c) => c.away), isFalse);

    await tester.tap(find.byKey(const Key('chaptersMenu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chaptersFree')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('freeGo')));
    await _settle(tester);
    expect(chaptersOf(app.vault.get(n.id)!).map((c) => c.away), [
      true,
      true,
      false,
    ]);
    await tester.tap(find.byKey(Key('chapter_${ids[0]}')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('chapterAway')), findsOneWidget);
    await tester.tap(find.text('ПОНЯТНО'));
    await tester.pumpAndSettle();

    final f = services.sharedFiles.single;
    unawaited(
      receiveShared(
        ctx,
        SharedData(
          files: [
            SharedFile(f.path, 'Кит 1–2.notty', 'application/octet-stream'),
          ],
        ),
      ),
    );
    await _until(
      tester,
      () => !chaptersOf(app.vault.get(n.id)!).any((c) => c.away),
    );
    expect(chaptersOf(app.vault.get(n.id)!).map((c) => c.id), ids);
    expect(chaptersOf(app.vault.get(n.id)!).any((c) => c.away), isFalse);
    expect(app.vault.allNotes(), hasLength(1));
    await _close(tester);
  });

  testWidgets('a GIF among the pages moves', (tester) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final n = await io(tester, () async {
      Uint8List plain(int grey) => Uint8List.fromList([
        for (var i = 0; i < 30 * 45; i++) ...[grey, grey, grey, 255],
      ]);
      final gif =
          (GifWriter(30, 45)
                ..add(plain(0), 10)
                ..add(plain(255), 10))
              .finish();
      final a = Archive()..addFile(ArchiveFile('1.gif', gif.length, gif));
      final root = await tempDir();
      File('${root.path}/Кит 1.zip').writeAsBytesSync(ZipEncoder().encode(a));
      await takeIn(app.vault, (await scanFolder(root))!, null, await tempDir());
      return app.vault.allNotes().single;
    });
    unawaited(readManga(tester.element(find.byType(Scaffold).last), n));
    await _settle(tester);
    // Both frames are seen, again and again.
    final page = tester.widget<PagePicture>(find.byType(PagePicture).first);
    expect(page.image.chapter.moves(0), isTrue);
    final seen = <int>[];
    final stream = page.image.resolve(ImageConfiguration.empty);
    final l = ImageStreamListener((i, _) {
      unawaited(
        i.image.toByteData().then((d) {
          seen.add(d!.getUint8(0));
          i.dispose();
        }),
      );
    });
    stream.addListener(l);
    for (var i = 0; i < 40 && seen.length < 5; i++) {
      await pumpIo(tester, rounds: 2);
      await tester.pump(const Duration(milliseconds: 110));
    }
    stream.removeListener(l);
    expect(seen.length, greaterThan(3));
    expect(seen.toSet().length, 2);
    await _close(tester);
  });
}
