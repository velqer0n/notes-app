import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/app_state.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/story.dart';
import 'package:notty/ui/navigation.dart';
import 'package:notty/ui/story/reader_look.dart';
import 'package:notty/ui/story/reader_screen.dart';
import 'package:notty/ui/story/story_page.dart';

import 'fakes.dart';

String body(String w, [int n = 40]) =>
    [for (var i = 0; i < n; i++) 'Абзац $w$i. ${'Слова идут дальше. ' * 6}']
        .join('\n');

Future<Node> make(WidgetTester tester, AppState app, List<Section> parts) =>
    io(tester, () async {
      final n = await app.vault.createNode(
        NodeType.note,
        null,
        title: 'Клинок',
        template: 'story',
      );
      n.sections = parts;
      await app.vault.save(n);
      return n;
    });

Section part(String title, String text) =>
    Section(title: title)..write([Block(text: text)], DateTime.now());

Future<void> settle(WidgetTester tester) async {
  await pumpIo(tester);
  await tester.pumpAndSettle();
}

Future<void> open(WidgetTester tester, Node n) async {
  await tester.pumpAndSettle();
  unawaited(
    openNode(tester.element(find.byType(Scaffold).last), n, card: true),
  );
  await settle(tester);
}

Future<void> read(WidgetTester tester, Node n, {Place? at}) async {
  await tester.pumpAndSettle();
  unawaited(openReader(tester.element(find.byType(Scaffold).last), n, at: at));
  await settle(tester);
}

/// Lets timers and messages run out.
Future<void> finish(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  for (var i = 0; i < 6; i++) {
    await pumpIo(tester);
    await tester.pump(const Duration(seconds: 2));
  }
}

String status(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(const Key('readerStatus'))).data!;

Finder para(String start) => find.byWidgetPredicate(
  (w) => w is RichText && w.text.toPlainText().contains('Абзац $start.'),
);

Future<void> toggleBars(WidgetTester tester) async {
  await tester.tapAt(tester.getCenter(find.byKey(const Key('readerText'))));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a long book is read without being written anew', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final n = await make(t, app, [
      for (var i = 0; i < 60; i++) part('Глава $i', body('г$i', 40)),
    ]);
    final bin = app.vault.store.nodeFile(n.id);
    final before = bin.readAsBytesSync();
    await read(t, n);
    await toggleBars(t);
    for (var i = 0; i < 3; i++) {
      await t.drag(find.byKey(const Key('readerText')), const Offset(0, -500));
      await t.pumpAndSettle();
    }
    await t.pump(const Duration(seconds: 5));
    await settle(t);
    expect(placeOf(n)!.index, greaterThan(0));
    expect(bin.readAsBytesSync(), before);
    expect(File(bin.path.replaceFirst('.bin', '.top')).existsSync(), isTrue);
    await finish(t);
  });

  testWidgets('undo in the card of a long book keeps its parts', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final n = await make(t, app, [
      for (var i = 0; i < 60; i++) part('Глава $i', body('г$i', 40)),
    ]);
    final was = n.sections.map((s) => s.text).toList();
    await open(t, n);
    await t.enterText(find.byKey(const Key('titleField')), 'Другое');
    await t.pump(const Duration(seconds: 1));
    await settle(t);
    expect(n.title, 'Другое');
    await t.tap(find.byTooltip('Отменить'));
    await t.pump(const Duration(seconds: 1));
    await settle(t);
    expect(n.title, 'Клинок');
    expect(n.sections.map((s) => s.text).toList(), was);
    await finish(t);
  });

  testWidgets('written part by part, then read; the place is kept', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final n = await make(tester, app, []);
    await open(tester, n);
    expect(find.text('Текста пока нет'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('addPart')));
    await tester.tap(find.byKey(const Key('addPart')));
    await settle(tester);
    // One part needs no name of its own.
    expect(find.byKey(const Key('partTitle')), findsNothing);
    await tester.enterText(
      find.byKey(const Key('partText')),
      'Он вошёл.\nОна *тихо* ждала.\nДождь шёл.',
    );
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(storyParts(n).single.words, 7);
    expect(find.text('7 слов'), findsOneWidget);

    // Split at the cursor.
    final field = tester.widget<TextField>(find.byKey(const Key('partText')));
    field.controller!.selection = TextSelection.collapsed(
      offset: field.controller!.text.indexOf('Дождь'),
    );
    await tester.tap(find.byKey(const Key('writerMenu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('writerSplit')));
    await settle(tester);
    expect(storyParts(n).map((s) => s.text), [
      'Он вошёл.\nОна *тихо* ждала.\n',
      'Дождь шёл.',
    ]);
    // Two now: they stand in a row, and this one can be named.
    expect(find.byKey(const Key('strip_1')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('partTitle')), 'Встреча');
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(storyParts(n)[1].title, 'Встреча');

    // Reading opens at the same part, with the text as it is read.
    await tester.tap(find.byKey(const Key('writerRead')));
    await settle(tester);
    expect(status(tester), startsWith('Часть 2 из 2'));
    expect(readParts(n), contains(storyParts(n)[1].id));
    await finish(tester);
  });

  testWidgets('scroll mode: next part, swipe, the way it was left', (
    tester,
  ) async {
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    final n = await make(tester, app, [
      part('Один', body('а')),
      part('Два', body('б')),
      part('Три', body('в', 2)),
    ]);
    await read(tester, n);
    expect(services.screenKeptOn, isTrue);
    expect(para('а0'), findsOneWidget);
    // First time the buttons are shown; a tap hides them.
    expect(find.byKey(const Key('readerToc')), findsOneWidget);
    await toggleBars(tester);
    expect(find.byKey(const Key('readerToc')), findsNothing);

    await tester.fling(
      find.byKey(const Key('readerText')),
      const Offset(-400, 0),
      1500,
    );
    await tester.pumpAndSettle();
    expect(status(tester), startsWith('Часть 2 из 3'));
    expect(readParts(n), isEmpty, reason: 'passed over, not read');

    for (var i = 0; i < 3; i++) {
      await tester.drag(
        find.byKey(const Key('readerText')),
        const Offset(0, -500),
      );
      await tester.pumpAndSettle();
    }
    await tester.pump(const Duration(seconds: 5));
    await settle(tester);
    final at = placeOf(n)!;
    expect(at.part, storyParts(n)[1].id);
    expect(at.index, greaterThan(3));
    final top = at.quote;

    // Left and opened again: the same paragraph at the top.
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(services.screenKeptOn, isFalse);
    await read(tester, n);
    expect(status(tester), startsWith('Часть 2 из 3'));
    expect(placeOf(n)!.quote, top);
    final box = find.byWidgetPredicate(
      (w) => w is RichText && w.text.toPlainText().contains(top.trim()),
    );
    expect(tester.getTopLeft(box).dy, lessThan(30));

    // Bigger letters: still there.
    await toggleBars(tester);
    await tester.tap(find.byKey(const Key('readerLook')));
    await tester.pumpAndSettle();
    for (var i = 0; i < 6; i++) {
      await tester.tap(find.byKey(const Key('sizeMore')));
      await tester.pumpAndSettle();
    }
    expect(tester.getTopLeft(box).dy, lessThan(30));
    expect(tester.getBottomLeft(box).dy, greaterThan(0));
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(ReaderLook.fromJson(app.vault.settings.reader).size, 24);
    await finish(tester);
  });

  testWidgets('pages mode: taps turn, and go over to the next part', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final n = await make(tester, app, [
      part('Один', body('а', 6)),
      part('Два', body('б', 6)),
      part('Три', body('в', 3)),
    ]);
    await io(tester, () async {
      await app.updateSettings(
        app.vault.settings.copyWith(
          reader: const ReaderLook(mode: ReadMode.pages).toJson(),
        ),
      );
    });
    await read(tester, n);
    await toggleBars(tester);
    final r = tester.getRect(find.byKey(const Key('readerText')));
    final seen = <String>{};
    var turns = 0;
    while (!status(tester).startsWith('Часть 3 из 3 · 100%') && turns < 60) {
      seen.add(status(tester).split(' · ').first);
      await tester.tapAt(Offset(r.right - 20, r.center.dy));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      turns++;
    }
    expect(turns, lessThan(60));
    expect(seen, containsAll({'Часть 1 из 3', 'Часть 2 из 3'}));
    expect(readParts(n).length, 3);
    await tester.tapAt(Offset(r.left + 20, r.center.dy));
    await tester.pumpAndSettle();
    // The third part is one page: back is the end of the second.
    expect(status(tester), startsWith('Часть 2 из 3 · 100%'));
    await finish(tester);
  });

  testWidgets('all in a row: one part runs into the next', (tester) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final n = await make(tester, app, [
      part('Один', body('а', 3)),
      part('Два', body('б', 3)),
    ]);
    await io(tester, () async {
      await app.updateSettings(
        app.vault.settings.copyWith(
          reader: const ReaderLook(mode: ReadMode.feed).toJson(),
        ),
      );
    });
    // Opened in the middle, what is above can be scrolled to.
    await read(tester, n, at: Place(storyParts(n)[1].id, 1));
    expect(status(tester), startsWith('Часть'));
    for (var i = 0; i < 4; i++) {
      await tester.drag(
        find.byKey(const Key('readerText')),
        const Offset(0, 500),
      );
      await tester.pumpAndSettle();
    }
    expect(para('а0'), findsOneWidget);
    expect(status(tester), startsWith('Часть 1 из 2'));
    await finish(tester);
  });

  testWidgets('a held phrase is lit and listed; its place opens', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final n = await make(tester, app, [
      part('Один', body('а')),
      part('Два', body('б')),
    ]);
    await read(tester, n);
    await toggleBars(tester);
    await tester.longPressAt(
      tester.getTopLeft(para('а1')) + const Offset(60, 8),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('holdNote')), 'важно');
    await tester.tap(find.byKey(const Key('holdColor_1')));
    await settle(tester);
    final m = marksOf(n).single;
    expect((m.quote, m.note, m.index), ('Абзац а1.', 'важно', 1));

    await toggleBars(tester);
    await tester.tap(find.byKey(const Key('nextPartButton')));
    await tester.pumpAndSettle();
    expect(status(tester), startsWith('Часть 2'));
    await tester.tap(find.byKey(const Key('readerToc')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Закладки'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('mark_${m.id}')));
    await tester.pumpAndSettle();
    expect(status(tester), startsWith('Часть 1'));
    expect(tester.getTopLeft(para('а1')).dy, lessThan(30));
    await finish(tester);
  });

  testWidgets('scrolls by itself until stopped', (tester) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final n = await make(tester, app, [part('Один', body('а'))]);
    await read(tester, n);
    await tester.tap(find.byKey(const Key('readerAuto')));
    await tester.pump();
    for (var i = 0; i < 300; i++) {
      await tester.pump(const Duration(milliseconds: 33));
    }
    expect(find.text('Один'), findsNothing);
    await tester.tap(find.byKey(const Key('autoStop')));
    await tester.pumpAndSettle();
    await finish(tester);
  });

  testWidgets('a deleted part comes back; a search opens the words', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final n = await make(tester, app, [
      part('Один', body('а')),
      part('Два', '${body('б')}\nТут лежал сундук.'),
    ]);
    await open(tester, n);
    await tester.ensureVisible(find.byKey(const Key('partMenu_0')));
    await tester.tap(find.byKey(const Key('partMenu_0')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('part_delete')));
    await tester.tap(find.byKey(const Key('part_delete')));
    await settle(tester);
    expect(storyParts(n).length, 1);
    await tester.ensureVisible(find.byKey(const Key('removedParts')));
    await tester.tap(find.byKey(const Key('removedParts')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Один').last);
    await settle(tester);
    expect(storyParts(n).map((s) => s.title), ['Один', 'Два']);

    unawaited(openReader(tester.element(find.byType(Scaffold).last), n));
    await settle(tester);
    await tester.tap(find.byKey(const Key('readerFind')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('storyFind')), 'СУНДУК');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byKey(const Key('hit_0')));
    await tester.pumpAndSettle();
    expect(
      find.byWidgetPredicate(
        (w) => w is StoryRow && w.item.text == 'Тут лежал сундук.',
      ),
      findsOneWidget,
    );
    await finish(tester);
  });

  testWidgets('a .txt file becomes parts; a long note a story', (tester) async {
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    final n = await make(tester, app, []);
    final f = File('${services.root.path}/book.txt');
    await io(
      tester,
      () => f.writeAsString('Пролог\nТемно.\nГлава 1\nСвет.\nГлава 2\nДень.'),
    );
    services.pickedFiles = [f];
    await open(tester, n);
    await tester.ensureVisible(find.byKey(const Key('addPart')));
    await tester.tap(find.byKey(const Key('addPart')));
    await settle(tester);
    await tester.tap(find.byKey(const Key('putFile')));
    await settle(tester);
    expect(storyParts(n).map((s) => s.title), ['Пролог', 'Глава 1', 'Глава 2']);
    // Not wanted after all.
    await tester.tap(find.text('ВЕРНУТЬ'));
    await settle(tester);
    expect(hasText(n), isFalse);
    expect(storyParts(n).length, 1);
    await tester.binding.handlePopRoute();
    await settle(tester);

    final long = await io(tester, () async {
      final x = await app.vault.createNode(
        NodeType.note,
        null,
        title: 'Старая',
      );
      x.text = 'Глава 1\nРаз\nГлава 2\nДва';
      await app.vault.save(x);
      return x;
    });
    await open(tester, long);
    await tester.tap(find.byKey(const Key('editorMenu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('menuStory')));
    await settle(tester);
    await tester.tap(find.byKey(const Key('foundOk')));
    await settle(tester);
    final made = app.vault.all.where((x) => isStory(x) && x.title == 'Старая');
    expect(storyParts(made.single).map((s) => s.title), ['Глава 1', 'Глава 2']);
    expect(long.text, contains('Раз'));
    expect(isStory(long), isFalse);
    await finish(tester);
  });

  testWidgets('back from a part or a menu: no keyboard for the title', (
    tester,
  ) async {
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    final n = await make(tester, app, [
      part('Утро', 'Он встал.'),
      part('Ночь', 'Он лёг.'),
    ]);
    await open(tester, n);
    Future<void> tapKey(String k) async {
      await tester.ensureVisible(find.byKey(Key(k)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key(k)));
      await settle(tester);
    }

    Future<void> cursorInTitle() async {
      await tester.scrollUntilVisible(
        find.byKey(const Key('titleField')),
        -200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.showKeyboard(find.byKey(const Key('titleField')));
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isTrue);
    }

    await cursorInTitle();
    await tapKey('partMenu_0');
    await tapKey('part_write');
    expect(find.byKey(const Key('partText')), findsOneWidget);
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(find.byKey(const Key('storyWhole')), findsOneWidget);
    expect(tester.testTextInput.isVisible, isFalse);

    await cursorInTitle();
    await tapKey('storyWhole');
    await tapKey('whole_copy');
    expect(services.copied.last.$1, storyText(n));
    expect(services.copied.last.$1, contains('Он лёг.'));
    expect(tester.testTextInput.isVisible, isFalse);

    await tapKey('partMenu_1');
    await tapKey('part_copy');
    expect(services.copied.last.$1, 'Ночь\n\nОн лёг.');
    await finish(tester);
  });

  testWidgets('any screen above: the keyboard stays down on return', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final n = await io(
      tester,
      () => app.vault.createNode(NodeType.note, null, title: 'Простая'),
    );
    await open(tester, n);
    await tester.showKeyboard(find.byKey(const Key('contentField')));
    await tester.pumpAndSettle();
    unawaited(
      Navigator.push<void>(
        tester.element(find.byKey(const Key('contentField'))),
        MaterialPageRoute(builder: (_) => const Scaffold()),
      ),
    );
    await settle(tester);
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(find.byKey(const Key('contentField')), findsOneWidget);
    expect(tester.testTextInput.isVisible, isFalse);
    await finish(tester);
  });

  testWidgets('a volume is dragged with its parts', (tester) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final n = await make(tester, app, []);
    await io(tester, () async {
      addParts(n, [
        const FoundPart('А', 'а', volume: 'Том 1'),
        const FoundPart('Б', 'б'),
        const FoundPart('В', 'в', volume: 'Том 2'),
      ], DateTime.now());
      await app.vault.save(n);
    });
    await open(tester, n);
    void drag(int from, int to) => tester
        .widget<ReorderableListView>(find.byType(ReorderableListView))
        .onReorderItem!(from, to);
    // «Том 2» to the very top; then «А» to the end of it.
    drag(3, 0);
    await settle(tester);
    expect(storyParts(n).map((s) => s.title), ['В', 'А', 'Б']);
    drag(3, 2);
    await settle(tester);
    expect(storyParts(n).map((s) => s.title), ['В', 'А', 'Б']);
    final vols = volumesOf(n);
    expect(vols.map((v) => v.name), ['Том 2', 'Том 1']);
    expect(storyParts(n).map((s) => s.vol == vols[0].id), [true, true, false]);
    await finish(tester);
  });
}
