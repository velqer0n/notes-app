import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/app_state.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/story.dart';
import 'package:notty/services/platform_services.dart';
import 'package:notty/ui/navigation.dart';
import 'package:notty/ui/share_in.dart';
import 'package:notty/ui/story/reader_screen.dart';
import 'package:notty/ui/story/story_add.dart';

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
  testWidgets('copied text becomes a story of one part, opened for reading', (
    tester,
  ) async {
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    services.clipboard = long;
    unawaited(
      createAndOpen(top(tester), NodeType.note, null, template: 'story'),
    );
    await settle(tester);
    await tapKey(tester, 'from_paste');
    await tester.enterText(find.byKey(const Key('keepTitle')), 'Старый дом');
    await tester.enterText(find.byKey(const Key('keepAuthor')), 'Ветров');
    await settle(tester);
    await tapKey(tester, 'keepOk');
    final n = stories(app).single;
    expect((n.title, n.str('author')), ('Старый дом', 'Ветров'));
    expect(n.str('status'), 'Хочу прочитать');
    final s = storyParts(n).single;
    expect(s.title, '');
    expect(s.text, long.replaceAll('\n\n\n\n', '\n\n'));
    // The reader, named after the story: no «Часть 1».
    expect(find.byType(ReaderScreen), findsOneWidget);
    expect(find.textContaining('Часть 1'), findsNothing);
    expect(find.text('Старый дом'), findsWidgets);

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
    expect(find.byKey(const Key('storySnippet')), findsNothing);
    expect(find.byType(ReaderScreen), findsOneWidget);
    await back(tester);
    expect(find.byType(ReaderScreen), findsNothing);

    // The same text again is noticed; the way to the one there is offered.
    unawaited(addStory(top(tester), null));
    await settle(tester);
    await tapKey(tester, 'from_paste');
    expect(find.byKey(const Key('sameStory')), findsOneWidget);
    await back(tester);
    expect(stories(app).length, 1);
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
    await tapKey(tester, 'from_paste');
    await tapKey(tester, 'keepOk');
    final n = stories(app).single;
    expect(
      (n.title, storyParts(n).single.text),
      ('Дом у дороги', words.trim()),
    );
    await back(tester);

    services.clipboard = 'Глава 1\n\n$words\n\nГлава 2\n\nИ вернулся.';
    unawaited(addStory(top(tester), null));
    await settle(tester);
    await tapKey(tester, 'from_paste');
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('keepTitle')))
          .controller!
          .text,
      '',
    );
    expect(find.byKey(const Key('found_1')), findsOneWidget);
    await back(tester);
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
    await tapKey(tester, 'from_paste');
    expect(find.textContaining('Сайт не отдаёт'), findsOneWidget);
    await tester.tap(find.text('ПОНЯТНО'));
    await settle(tester);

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
      await tapKey(tester, 'from_file');
      await tapKey(tester, how);
    }

    await add(files.take(2).toList(), 'booksEach');
    expect(stories(app).map((n) => n.title).toSet(), {'Первый', 'Второй'});
    await add(files, 'booksEach');
    expect(stories(app).length, 3);
    expect(find.textContaining('Уже были'), findsOneWidget);
    await tester.tap(find.text('ПОНЯТНО'));
    await settle(tester);

    await add(files, 'booksOne');
    expect(find.byKey(const Key('found_2')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('keepTitle')), 'Сборник');
    await tapKey(tester, 'keepOk');
    final all = stories(app).firstWhere((n) => n.title == 'Сборник');
    expect(storyParts(all).map((s) => s.title), ['Первый', 'Второй', 'Третий']);
    await finish(tester);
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
}
