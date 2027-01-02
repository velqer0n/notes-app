import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/app_state.dart';
import 'package:notty/data/book_reader.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/story.dart';
import 'package:notty/services/platform_services.dart';
import 'package:notty/ui/navigation.dart';
import 'package:notty/ui/share_in.dart';
import 'package:notty/ui/story/reader_screen.dart';
import 'package:notty/ui/story/story_add.dart';
import 'package:notty/ui/story/writer_screen.dart';

import 'fakes.dart';

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await pumpIo(tester);
    await tester.pump(const Duration(milliseconds: 400));
  }
  await tester.pumpAndSettle();
}

Future<void> tapKey(WidgetTester tester, String k) async {
  await tester.ensureVisible(find.byKey(Key(k)));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(Key(k)));
  await settle(tester);
}

BuildContext top(WidgetTester tester) =>
    tester.element(find.byType(Scaffold).last);

Future<void> back(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await settle(tester);
}

Future<void> finish(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  for (var i = 0; i < 8; i++) {
    await pumpIo(tester);
    await tester.pump(const Duration(seconds: 5));
  }
}

List<Node> stories(AppState app) =>
    app.vault.allNotes().where(isStory).toList();

final long = [
  for (var i = 0; i < 60; i++) 'Строка номер $i рассказа о старом доме.',
].join('\n\n\n\n');

void main() {
  testWidgets('«+»: a clean page at once; pasted, it is kept and read', (
    tester,
  ) async {
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    unawaited(
      createAndOpen(top(tester), NodeType.note, null, template: 'story'),
    );
    await settle(tester);
    expect(find.byKey(const Key('partText')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('storyName')), 'Старый дом');
    // As the keyboard pastes: any of what was copied before.
    await tester.enterText(find.byKey(const Key('partText')), long);
    await settle(tester);
    await tapKey(tester, 'writerRead');
    final n = stories(app).single;
    expect((n.title, n.str('status')), ('Старый дом', 'Хочу прочитать'));
    final s = storyParts(n).single;
    expect(s.title, '');
    expect(s.text, long.replaceAll('\n\n\n\n', '\n\n'));
    // The reader, named after the story: no «Часть 1».
    expect(find.byType(ReaderScreen), findsOneWidget);
    expect(find.textContaining('Часть 1'), findsNothing);

    // Read on a little: it is being read.
    for (var i = 0; i < 2; i++) {
      await tester.drag(
        find.byKey(const Key('readerText')),
        const Offset(0, -500),
      );
      await tester.pumpAndSettle();
    }
    await tester.pump(const Duration(seconds: 5));
    await settle(tester);
    expect(n.str('status'), 'Читаю');

    // Its note: no list of one; «Читать» goes back to the same reader.
    await tapKey(tester, 'readerCard');
    expect(find.byKey(const Key('storySnippet')), findsOneWidget);
    expect(find.byKey(const Key('partMenu_0')), findsNothing);
    await tapKey(tester, 'storyRead');
    expect(find.byType(ReaderScreen), findsOneWidget);
    await back(tester);
    expect(find.byType(ReaderScreen), findsNothing);

    // The same text again is noticed.
    unawaited(addStory(top(tester), null));
    await settle(tester);
    services.clipboard = long;
    await tapKey(tester, 'putPaste');
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(find.byKey(const Key('sameStory')), findsOneWidget);
    await finish(tester);
  });

  testWidgets('left empty: nothing is kept; typed by hand it is one\'s own', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    unawaited(addStory(top(tester), null));
    await settle(tester);
    await tapKey(tester, 'stripAdd');
    await back(tester);
    expect(stories(app), isEmpty);

    unawaited(addStory(top(tester), null));
    await settle(tester);
    await tester.enterText(
      find.byKey(const Key('partText')),
      'Он вышел из дома.',
    );
    await tapKey(tester, 'stripAdd');
    await back(tester);
    final n = stories(app).single;
    // The part begun and left empty is not there; named by its first words.
    expect(storyParts(n).length, 1);
    expect(n.title, 'Он вышел из дома.');
    expect(isOwnStory(n), isTrue);
    await finish(tester);
  });

  testWidgets('chapter by chapter: what was copied in a browser is offered', (
    tester,
  ) async {
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    final words = 'Он вышел из дома и пошёл по дороге. ' * 8;
    services
      ..clipboard =
          'Старое, скопированное ещё до того, как открыли рассказ. $words'
      ..clipboardAt = DateTime.now().subtract(const Duration(hours: 1));
    unawaited(addStory(top(tester), null));
    await settle(tester);
    Future<void> away([String? copied]) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await settle(tester);
      if (copied != null) {
        services
          ..clipboard = copied
          ..clipboardAt = DateTime.now();
      }
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(seconds: 1));
      await settle(tester);
    }

    await away();
    expect(find.byKey(const Key('offerClip')), findsNothing);
    await away('Глава 1\n\n$words');
    await tapKey(tester, 'clipPart');
    await away('Глава 2\n\nИ вернулся. $words');
    await tapKey(tester, 'clipPart');
    await away('Ещё немного о дороге, чтобы было что добавить. $words');
    await tapKey(tester, 'clipHere');
    await back(tester);
    final parts = storyParts(stories(app).single);
    expect(parts.map((s) => s.title), ['Глава 1', 'Глава 2']);
    expect(parts[0].text, words.trim());
    expect(parts[1].text, contains('И вернулся.'));
    expect(parts[1].text, contains('Ещё немного о дороге'));
    await finish(tester);
  });

  testWidgets('locked meanwhile: after the password the same part is open', (
    tester,
  ) async {
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    unawaited(addStory(top(tester), null));
    await settle(tester);
    await tester.enterText(find.byKey(const Key('storyName')), 'Дорога');
    await settle(tester);
    await io(tester, app.lock);
    await settle(tester);
    expect(find.byKey(const Key('partText')), findsNothing);
    services
      ..clipboard = 'Скопировано, пока приложение было закрыто. ' * 6
      ..clipboardAt = DateTime.now().add(const Duration(seconds: 1));
    await io(tester, () => app.unlock('master'));
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(find.byKey(const Key('partText')), findsOneWidget);
    expect(find.text('Дорога'), findsWidgets);
    await tapKey(tester, 'clipPart');
    await back(tester);
    expect(hasText(stories(app).single), isTrue);
    await finish(tester);
  });

  testWidgets('parts are moved, named and deleted right in the row', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    unawaited(addStory(top(tester), null));
    await settle(tester);
    for (final (i, w) in ['раз', 'два', 'три'].indexed) {
      if (i > 0) await tapKey(tester, 'stripAdd');
      await tester.enterText(find.byKey(const Key('partText')), w);
      await settle(tester);
    }
    await tester.longPress(find.byKey(const Key('strip_0')));
    await settle(tester);
    await tapKey(tester, 'strip_order');
    tester
        .widget<ReorderableListView>(find.byKey(const Key('stripOrder')))
        .onReorderItem!(0, 2);
    await settle(tester);
    await back(tester); // the sheet
    final n = stories(app).single;
    expect(storyParts(n).map((s) => s.text), ['два', 'три', 'раз']);
    await tester.longPress(find.byKey(const Key('strip_1')));
    await settle(tester);
    await tapKey(tester, 'strip_delete');
    expect(storyParts(n).map((s) => s.text), ['два', 'раз']);
    await tester.tap(find.text('ВЕРНУТЬ'));
    await settle(tester);
    expect(storyParts(n).length, 3);
    await finish(tester);
  });

  testWidgets('a short story read through is «Прочитано», a peek is not', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final n = await io(tester, () async {
      final n = await app.vault.createNode(
        NodeType.note,
        null,
        title: 'Миг',
        template: 'story',
      );
      n.data['status'] = 'Хочу прочитать';
      addParts(n, findParts('Слово за словом. ' * 20), DateTime.now());
      await app.vault.save(n);
      return n;
    });
    await tester.pumpAndSettle();
    unawaited(openNode(top(tester), n));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(n.str('status'), 'Хочу прочитать');
    unawaited(openNode(top(tester), n));
    await settle(tester);
    await tester.pump(const Duration(seconds: 20));
    await tester.pump(const Duration(seconds: 5));
    await settle(tester);
    expect(n.str('status'), 'Прочитано');
    await finish(tester);
  });

  testWidgets('the name on the first line is the name, a chapter is not', (
    tester,
  ) async {
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    final words = 'Он вышел из дома и пошёл по дороге. ' * 8;
    services.clipboard = 'Дом у дороги\n\n\n$words';
    unawaited(addStory(top(tester), null));
    await settle(tester);
    await tapKey(tester, 'putPaste');
    await tapKey(tester, 'writerRead');
    final n = stories(app).single;
    expect(
      (n.title, storyParts(n).single.text),
      ('Дом у дороги', words.trim()),
    );
    await back(tester);

    services.clipboard = 'Глава 1\n\n$words\n\nГлава 2\n\nИ вернулся.';
    unawaited(addStory(top(tester), null));
    await settle(tester);
    await tapKey(tester, 'putPaste');
    // One text until the user says so.
    expect(find.byKey(const Key('offerFound')), findsOneWidget);
    await tapKey(tester, 'foundCut');
    await back(tester);
    final m = stories(app).firstWhere((x) => x.id != n.id);
    expect(m.title, '');
    expect(storyParts(m).map((s) => s.title), ['Глава 1', 'Глава 2']);
    expect(storyParts(m)[1].text, 'И вернулся.');
    await finish(tester);
  });

  testWidgets('pasted into a text: put right there, the rest untouched', (
    tester,
  ) async {
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    unawaited(addStory(top(tester), null));
    await settle(tester);
    const old = 'Начало.\n\n\n\nКонец.';
    await tester.enterText(find.byKey(const Key('partText')), old);
    await settle(tester);
    final c = tester
        .widget<TextField>(find.byKey(const Key('partText')))
        .controller!;
    c.selection = const TextSelection.collapsed(offset: 7);
    final more = 'Середина рассказа, и она длинная. ' * 5;
    services.clipboard = '$more\n\n\n\n\n$more';
    await tapKey(tester, 'putPaste');
    await back(tester);
    expect(
      storyParts(stories(app).single).single.text,
      'Начало.\n\n${more.trim()}\n\n${more.trim()}\n\n\n\nКонец.',
    );
    await finish(tester);
  });

  testWidgets('a link: the page is taken; a refusal says what to do', (
    tester,
  ) async {
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    const url = 'https://site.example/story/1';
    services.pages[url] =
        '<html><head><title>Дом</title></head><body><div>'
        '<p>Стоял на краю деревни дом, и никто в нём не жил.</p>'
        '<p>Однажды туда пришёл человек с большим чемоданом.</p>'
        '</div></body></html>';
    services.pages['https://site.example/closed'] = 403;
    services.clipboard = 'https://site.example/closed';
    unawaited(addStory(top(tester), null));
    await settle(tester);
    await tapKey(tester, 'putPaste');
    await tapKey(tester, 'linkTake');
    expect(find.textContaining('Сайт не отдаёт'), findsOneWidget);
    // The browser here is offered, and not opened unasked.
    expect(find.text('Открыть в браузере Notty?'), findsOneWidget);
    await tester.tap(find.text('ОТМЕНА'));
    await settle(tester);
    await tester.enterText(find.byKey(const Key('partText')), '');
    await back(tester);
    expect(stories(app), isEmpty);

    unawaited(receiveShared(top(tester), const SharedData(text: url)));
    await settle(tester);
    await tapKey(tester, 'shareStory');
    await tapKey(tester, 'keepOk');
    final n = stories(app).single;
    expect(n.title, 'Дом');
    expect(sourceOf(n)!.url, url);
    expect(storyParts(n).single.text, contains('\n\nОднажды'));
    await back(tester);

    // The next chapter, shared as words with the page they are from.
    unawaited(
      receiveShared(
        top(tester),
        const SharedData(
          text: '"Чемодан открылся сам."\n https://site.example/2#:~:text=Че',
          subject: 'Глава 2',
        ),
      ),
    );
    await settle(tester);
    await tapKey(tester, 'sharePart');
    await tapKey(tester, 'toStory_${n.id}');
    await tapKey(tester, 'keepOk');
    final parts = storyParts(n);
    expect(parts.length, 2);
    expect(
      (parts[1].title, parts[1].text),
      ('Глава 2', 'Чемодан открылся сам.'),
    );
    expect(n.attachments.length, 1);
    await finish(tester);
  });

  testWidgets('several files: a story each, those there already left out', (
    tester,
  ) async {
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    final files = await io(tester, () async {
      final out = <File>[];
      for (final (i, name) in ['Первый', 'Второй', 'Третий'].indexed) {
        final f = File('${services.root.path}/$name.txt');
        await f.writeAsString(
          'Это рассказ номер $i, и начинается он совсем по-своему: $name.',
        );
        out.add(f);
      }
      return out;
    });
    Future<void> add(List<File> f, String how) async {
      services.pickedFiles = f;
      unawaited(addStory(top(tester), null));
      await settle(tester);
      await tapKey(tester, 'putFile');
      await tapKey(tester, how);
    }

    await add(files.take(2).toList(), 'booksEach');
    expect(stories(app).map((n) => n.title).toSet(), {'Первый', 'Второй'});
    await add(files, 'booksEach');
    expect(find.textContaining('Уже были'), findsOneWidget);
    await tester.tap(find.text('ПОНЯТНО'));
    await settle(tester);
    expect(stories(app).length, 3);

    await add(files, 'booksOne');
    await tester.enterText(find.byKey(const Key('storyName')), 'Сборник');
    await tapKey(tester, 'writerRead');
    final all = stories(app).firstWhere((n) => n.title == 'Сборник');
    expect(storyParts(all).map((s) => s.title), ['Первый', 'Второй', 'Третий']);
    await finish(tester);
  });

  testWidgets('the name over the chapters names the story, not a part', (
    tester,
  ) async {
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    final files = await io(tester, () async {
      final out = <File>[];
      for (final (i, day) in ['Пятница', 'Суббота'].indexed) {
        final f = File('${services.root.path}/Ливень День $i.md');
        await f.writeAsString(
          '# Ливень. $day\n\n## Глава 1. Утро\n\nШёл дождь, $day.\n\n'
          '## Глава 2. Вечер\n\nДождь кончился, $day.\n',
        );
        out.add(f);
      }
      return out;
    });
    services.pickedFiles = files.take(1).toList();
    unawaited(addStory(top(tester), null));
    await settle(tester);
    await tapKey(tester, 'putFile');
    final n = stories(app).single;
    expect(n.title, 'Ливень. Пятница');
    expect(storyParts(n).map((s) => s.title), [
      'Глава 1. Утро',
      'Глава 2. Вечер',
    ]);
    expect(volumesOf(n), isEmpty);
    await tapKey(tester, 'writerRead');
    await finish(tester);

    // Together the days are volumes.
    final books = [
      for (final f in files) readBook(f.readAsBytesSync(), name: f.path),
    ];
    final found = findParts(joinBooks(books).text);
    expect(found.map((p) => p.volume), [
      'Ливень. Пятница',
      '',
      'Ливень. Суббота',
      '',
    ]);
    expect(found.every((p) => p.text.isNotEmpty), isTrue);
    // Put after another story too.
    final after = partsAfter(n, books.last, findParts(books.last.text));
    expect(after.first.volume, 'Ливень. Суббота');
  });

  testWidgets('extra blank lines of an old story go, and come back', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final n = await io(tester, () async {
      final n = await app.vault.createNode(
        NodeType.note,
        null,
        title: 'Старый',
        template: 'story',
      );
      addParts(n, findParts('Раз\n\n\n\nдва\n\nтри'), DateTime.now());
      await app.vault.save(n);
      return n;
    });
    await tester.pumpAndSettle();
    unawaited(openNode(top(tester), n, card: true));
    await settle(tester);
    await tapKey(tester, 'storyWhole');
    await tapKey(tester, 'whole_tidy');
    expect(storyParts(n).single.text, 'Раз\n\nдва\n\nтри');
    await tester.tap(find.text('ВЕРНУТЬ'));
    await settle(tester);
    expect(storyParts(n).single.text, 'Раз\n\n\n\nдва\n\nтри');
    await finish(tester);
  });

  testWidgets('«+» and at once back; a part brought back from outside', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final n = await io(tester, () async {
      final n = await app.vault.createNode(
        NodeType.note,
        null,
        title: 'Дом',
        template: 'story',
      );
      addParts(n, const [
        FoundPart('Глава 1', 'раз'),
        FoundPart('Глава 2', 'два'),
      ], DateTime.now());
      await app.vault.save(n);
      return n;
    });
    await tester.pumpAndSettle();
    Future<void> write() async {
      unawaited(openWriter(top(tester), n, const Place('', -1)));
      await settle(tester);
    }

    await write();
    // Left before the new part was written to the disk.
    await tester.tap(find.byKey(const Key('stripAdd')));
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(storyParts(n).map((s) => s.text), ['раз', 'два']);

    await write();
    await tester.longPress(find.byKey(const Key('strip_0')));
    await settle(tester);
    // Quick: the message is there for a few seconds.
    Future<void> soon() async {
      await pumpIo(tester, rounds: 3);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 100));
    }

    await tester.tap(find.byKey(const Key('strip_delete')));
    await soon();
    // A busy disk takes longer; the clock of the message does not run here.
    for (var i = 0; i < 100 && find.text('ВЕРНУТЬ').evaluate().isEmpty; i++) {
      await pumpIo(tester, rounds: 1);
    }
    expect(find.text('ВЕРНУТЬ'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await soon();
    unawaited(openWriter(top(tester), n, const Place('', -1)));
    await soon();
    await tester.tap(find.text('ВЕРНУТЬ'));
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('strip_1')), findsOneWidget);
    // Written on: the part brought back stays.
    await tester.enterText(find.byKey(const Key('partText')), 'раз и ещё');
    await settle(tester);
    await back(tester);
    expect(storyParts(n).map((s) => s.text), ['раз и ещё', 'два']);
    await finish(tester);
  });
}
