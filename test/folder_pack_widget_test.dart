import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/ages.dart';
import 'package:notty/data/folder_pack.dart';
import 'package:notty/data/models.dart';
import 'package:notty/services/background_work.dart';
import 'package:notty/ui/folder_pack_ui.dart';
import 'package:notty/ui/navigation.dart';

import 'fakes.dart';

/// Lets real IO (and the slow key derivation) run until [done].
Future<void> _until(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 400 && !done(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump();
  }
  expect(done(), isTrue);
}

void main() {
  testWidgets('folder out to a file and back in', (tester) async {
    packIterations = 1000;
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final world = (await tester.runAsync(
      () => v.createNode(NodeType.folder, null, title: 'Мир'),
    ))!;
    await tester.runAsync(
      () => v.createNode(
        NodeType.note,
        world.id,
        title: 'Герой',
        template: 'character',
      ),
    );
    await tester.pumpAndSettle();

    final ctx = tester.element(find.byType(Scaffold).first);
    unawaited(exportFolderFlow(ctx, world));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'пароль');
    await tester.pump();
    await tester.tap(find.text('ДАЛЕЕ'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'пароль');
    await tester.pump();
    await tester.tap(find.text('ВЫГРУЗИТЬ'));
    await _until(tester, () => services.shared.isNotEmpty);
    await tester.pumpAndSettle();
    expect(services.shared.single.path, endsWith('Мир.notty'));

    services.backupFile = services.shared.single;
    unawaited(importFolderFlow(ctx, null));
    await _until(tester, () => find.text('ЗАГРУЗИТЬ').evaluate().isNotEmpty);
    await tester.pumpAndSettle();
    expect(find.textContaining('«Мир»: записей 1'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, 'пароль');
    await tester.pump();
    await tester.tap(find.text('ЗАГРУЗИТЬ'));
    await _until(
      tester,
      () => v.all.where((n) => n.title == 'Герой').length == 2,
    );
    await _until(
      tester,
      () => find.byType(CircularProgressIndicator).evaluate().isEmpty,
    );
    expect(v.all.where((n) => n.title == 'Мир'), hasLength(2));
    // In the background: the bar says how it ended, with «ОТКРЫТЬ».
    final task = BackgroundWork.instance.tasks.lastWhere(
      (t) => t.title == '«Мир» · из файла',
    );
    await _until(tester, () => !task.running);
    expect(task.result, 'Загружено: «Мир»');
    expect(task.failed, isFalse);
    expect(task.actionLabel, 'ОТКРЫТЬ');

    // Not enough room: said before asking the password, nothing loaded.
    services.free = 1024;
    unawaited(importFolderFlow(ctx, null));
    await _until(
      tester,
      () => find.byKey(const Key('packNoSpace')).evaluate().isNotEmpty,
    );
    expect(find.textContaining('Свободно 1 МБ'), findsOneWidget);
    await tester.tap(find.text('ПОНЯТНО'));
    await tester.pumpAndSettle();
    expect(find.text('ЗАГРУЗИТЬ'), findsNothing);
    expect(v.all.where((n) => n.title == 'Мир'), hasLength(2));
  });

  testWidgets('a folder shut inside and the marks are asked about', (t) async {
    packIterations = 1000;
    final (app, services) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    final f = (await t.runAsync(() async {
      final f = await v.createNode(NodeType.folder, null, title: 'Мир');
      final shut = await v.createNode(NodeType.folder, f.id, title: 'Тайное');
      await v.createNode(NodeType.note, shut.id, title: 'Внутри');
      await v.setFolderPassword(shut.id, 'ключ');
      v.unlockedFolders.remove(shut.id);
      await v.setAgeOfNotes([f.id], Age.ordinary);
      return f;
    }))!;
    await t.pumpAndSettle();
    unawaited(exportFolderFlow(t.element(find.byType(Scaffold).first), f));
    await t.pumpAndSettle();
    expect(find.text('Внутри папки под паролем: 1'), findsOneWidget);
    await t.tap(find.text('ОТКРЫТЬ'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).last, 'ключ');
    await t.pump();
    await t.tap(find.text('ОТКРЫТЬ').last);
    await pumpUntil(t, find.byKey(const Key('packMarks')));
    await t.pumpAndSettle();
    await t.tap(find.text('ВЗЯТЬ'));
    await t.pumpAndSettle();
    for (final ok in ['ДАЛЕЕ', 'ВЫГРУЗИТЬ']) {
      await t.enterText(find.byType(TextField).last, 'п');
      await t.pump();
      await t.tap(find.text(ok));
      await pumpIo(t, rounds: 20);
    }
    await _until(t, () => services.shared.isNotEmpty);
    await t.pumpAndSettle();
    final info = (await t.runAsync(
      () async => readPackInfo(services.shared.single, Directory.systemTemp),
    ))!;
    expect(info.notes, 2);
    packIterations = 150000;
  });

  testWidgets('a note alone goes out to a file and comes back', (tester) async {
    packIterations = 1000;
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    late Node note, smart;
    await tester.runAsync(() async {
      note = await v.createNode(NodeType.note, null, title: 'Снимки');
      smart = await v.createNode(
        NodeType.note,
        null,
        title: 'Умная',
        template: 'smart',
      );
    });
    await tester.pumpAndSettle();
    final ctx = tester.element(find.byType(Scaffold).first);

    Future<void> menu(Node n) async {
      unawaited(showItemActions(ctx, n));
      await tester.pumpAndSettle();
      final more = find.byKey(const Key('actionMore'));
      if (more.evaluate().isNotEmpty) {
        await tester.ensureVisible(more);
        await tester.tap(more);
        await tester.pumpAndSettle();
      }
    }

    await menu(smart);
    expect(find.text('Выгрузить в файл (с паролем)'), findsNothing);
    Navigator.of(ctx).pop();
    await tester.pumpAndSettle();

    await menu(note);
    final out = find.text('Выгрузить в файл (с паролем)');
    await tester.ensureVisible(out);
    await tester.tap(out);
    await tester.pumpAndSettle();
    for (final ok in ['ДАЛЕЕ', 'ВЫГРУЗИТЬ']) {
      await tester.enterText(find.byType(TextField).last, 'пароль');
      await tester.pump();
      await tester.tap(find.text(ok));
      // A spinner turns while it is packed.
      if (ok == 'ДАЛЕЕ') await tester.pumpAndSettle();
    }
    await _until(tester, () => services.shared.isNotEmpty);
    await tester.pumpAndSettle();
    final file = services.shared.single;
    expect(file.path, endsWith('Снимки.notty'));

    await tester.runAsync(() async {
      final dir = await services.tempDir();
      expectSync((await readPackInfo(file, dir)).notes, 1);
      final back = await importFolder(v, file, 'пароль', null, dir);
      expectSync(back.isFolder, isFalse);
      expectSync(back.title, 'Снимки');
      expectSync(back.id, isNot(note.id));

      // A title packs add to lies in a folder: alone it updates itself and
      // does not touch that folder.
      final home = await v.createNode(NodeType.folder, null, title: 'Дом');
      final title = await v.createNode(
        NodeType.note,
        home.id,
        title: 'Тайтл',
        template: 'title',
      );
      title.data['anchor'] = true;
      await v.save(title);
      final f = await exportFolder(
        v,
        title,
        'п',
        File('${dir.path}/t.notty'),
        dir,
      );
      final count = v.all.length;
      final got = await importFolder(v, f, 'п', null, dir);
      expectSync(got.id, title.id);
      expectSync(v.get(title.id)!.parentId, home.id);
      expectSync(v.get(home.id)!.title, 'Дом');
      expectSync(v.all.length, count);
    });
  });
}
