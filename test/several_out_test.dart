import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/folder_pack.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/vault.dart';
import 'package:notty/ui/folder_pack_ui.dart';
import 'package:notty/ui/pdf_export.dart';

import 'fakes.dart';
import 'helpers.dart';

/// Several notes and folders chosen: out in one file, or each in its own.
void main() {
  Future<(Vault, FakeServices, Node, Node, Node)> begin(WidgetTester t) async {
    packIterations = 1000;
    final (app, services) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    late Node a, b, folder;
    await io(t, () async {
      a = await v.createNode(NodeType.note, null, title: 'Тёзка');
      b = await v.createNode(NodeType.note, null, title: 'Тёзка');
      folder = await v.createNode(NodeType.folder, null, title: 'Коробка');
      await v.createNode(NodeType.note, folder.id, title: 'Внутри');
    });
    await t.pumpAndSettle();
    await t.longPress(find.text('Коробка'));
    await t.pumpAndSettle();
    if (find.text('Выбрать несколько').evaluate().isNotEmpty) {
      await t.ensureVisible(find.text('Выбрать несколько'));
      await t.tap(find.text('Выбрать несколько'));
      await t.pumpAndSettle();
    }
    await t.tap(find.byKey(const Key('selectAll')));
    await t.pumpAndSettle();
    return (v, services, a, b, folder);
  }

  Future<void> choose(WidgetTester t, String line) async {
    await t.tap(find.byKey(const Key('selMore')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(Key(line)));
    await t.pumpAndSettle();
  }

  Future<void> password(WidgetTester t) async {
    for (final ok in ['ДАЛЕЕ', 'ВЫГРУЗИТЬ']) {
      await t.enterText(find.byType(TextField).last, 'пароль');
      await t.pump();
      await t.tap(find.text(ok));
      if (ok == 'ДАЛЕЕ') await t.pumpAndSettle();
    }
  }

  Future<void> until(WidgetTester t, bool Function() done) async {
    for (var i = 0; i < 400 && !done(); i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await t.pump();
    }
    expect(done(), isTrue);
    await t.pumpAndSettle();
  }

  testWidgets('in one file, and back as a folder with all of them', (t) async {
    final (v, s, a, b, folder) = await begin(t);
    await choose(t, 'selPackOut');
    expect(find.text('Выбрано: 3'), findsOneWidget);
    await t.tap(find.byKey(const Key('outTogether')));
    await t.pumpAndSettle();
    await password(t);
    await until(t, () => s.shared.isNotEmpty);
    // Done: nothing is chosen any more.
    expect(find.byKey(const Key('selMore')), findsNothing);
    await io(t, () async {
      final dir = await s.tempDir();
      final info = await readPackInfo(s.shared.single, dir);
      expectSync(info.notes, 4);
      final before = {for (final n in v.all) n.id};
      final root = await importFolder(v, s.shared.single, 'пароль', null, dir);
      expectSync(root.isFolder, isTrue);
      expectSync(root.title, 'Выбранное — 3 шт');
      expectSync(v.children(root.id).map((n) => n.title).toSet(), {
        'Тёзка',
        'Коробка',
      });
      expectSync(v.children(root.id), hasLength(3));
      final box = v.children(root.id).firstWhere((n) => n.isFolder);
      expectSync(v.children(box.id).single.title, 'Внутри');
      // The ones here are as they were.
      expectSync(before.contains(root.id), isFalse);
      for (final n in [a, b, folder]) {
        expectSync(v.get(n.id)!.parentId, isNull);
      }
    });
  });

  testWidgets('each in its own file, namesakes too', (t) async {
    final (_, s, _, _, _) = await begin(t);
    await choose(t, 'selPackOut');
    await t.tap(find.byKey(const Key('outApart')));
    await t.pumpAndSettle();
    await password(t);
    await until(t, () => s.sharedFiles.isNotEmpty);
    expect(s.sharedFiles.map((f) => f.uri.pathSegments.last).toSet(), {
      'Тёзка.notty',
      'Тёзка_2.notty',
      'Коробка.notty',
    });
    expect(s.sharedFiles.every((f) => f.existsSync()), isTrue);
  });

  testWidgets('PDF: together and apart; pinned all at once', (t) async {
    final (v, s, a, b, folder) = await begin(t);
    await choose(t, 'selPin');
    await pumpIo(t);
    expect([a, b, folder].every((n) => v.get(n.id)!.pinned), isTrue);
    await choose(t, 'selPdf');
    await t.tap(find.byKey(const Key('outApart')));
    await until(t, () => s.sharedFiles.isNotEmpty);
    expect(s.sharedFiles, hasLength(3));
    await t.pump(const Duration(seconds: 12));

    await t.longPress(find.text('Коробка'));
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('Выбрать несколько'));
    await t.tap(find.text('Выбрать несколько'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('selectAll')));
    await t.pumpAndSettle();
    await choose(t, 'selPdf');
    await t.tap(find.byKey(const Key('outTogether')));
    await until(t, () => s.shared.isNotEmpty);
    expect(s.shared.single.path, endsWith('.pdf'));
    await t.pump(const Duration(seconds: 12));
  });

  testWidgets('a folder with a password asks for it first', (t) async {
    final (v, s, _, _, folder) = await begin(t);
    // Not in runAsync: the write before it was begun by the screen.
    var locked = false;
    unawaited(
      v.setFolderPassword(folder.id, 'секрет').then((_) => locked = true),
    );
    for (var i = 0; i < 40 && !locked; i++) {
      await pumpIo(t);
    }
    expect(locked, isTrue);
    v.relockFolder(folder.id);
    await t.pumpAndSettle();
    final ctx = t.element(find.byType(Scaffold).first);
    for (final go in [
      () => exportFolderFlow(ctx, folder),
      () => sharePdf(ctx, folder),
      () async => exportSeveralFlow(ctx, [folder.id]),
      () async => sharePdfOfSeveral(ctx, [folder.id]),
    ]) {
      unawaited(go());
      await t.pumpAndSettle();
      expect(find.text('Папка «Коробка» под паролем'), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);
    }
    expect(s.shared, isEmpty);
    expect(s.sharedFiles, isEmpty);
  });

  test('what lies in a chosen folder goes with it, once', () async {
    final (_, v) = await newVault();
    final f = await v.createNode(NodeType.folder, null, title: 'П');
    final n = await v.createNode(NodeType.note, f.id, title: 'З');
    expect(packTops(v, [n.id, f.id]).map((x) => x.id), [f.id]);
  });
}
