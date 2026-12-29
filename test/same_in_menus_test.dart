import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/ui/navigation.dart';
import 'package:notty/ui/screens/folder_screen.dart';

import 'fakes.dart';

/// What is of use to a folder and to a note is offered for both, and from
/// inside too.
void main() {
  Future<void> all(WidgetTester t, String more) async {
    final m = find.byKey(Key(more));
    await t.ensureVisible(m);
    await t.tap(m);
    await t.pumpAndSettle();
  }

  testWidgets('one set of functions for a note and a folder', (t) async {
    final (app, services) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    late Node folder, note;
    await io(t, () async {
      folder = await v.createNode(NodeType.folder, null, title: 'Папка');
      note = await v.createNode(NodeType.note, folder.id, title: 'Записка');
      final dir = await services.tempDir();
      final f = File('${dir.path}/a.jpg');
      await writeImage(f.path, 0x4080c0);
      await v.addFileAttachment(note, f, kind: AttachmentKind.image);
    });
    await t.pumpAndSettle();
    final ctx = t.element(find.byType(Scaffold).first);
    unawaited(showItemActions(ctx, note));
    await t.pumpAndSettle();
    await all(t, 'actionMore');
    for (final x in [
      'Сжать фото и видео',
      'Найти одинаковые файлы',
      'Выгрузить в файл (с паролем)',
      'Сохранить в PDF',
    ]) {
      expect(find.text(x), findsOneWidget, reason: x);
    }
    Navigator.of(ctx).pop();
    await t.pumpAndSettle();

    // From inside the folder.
    unawaited(openNode(ctx, folder));
    await pumpIo(t);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('folderMenu')).last);
    await t.pumpAndSettle();
    await all(t, 'actionMore');
    expect(find.text('Открыть'), findsNothing);
    for (final x in [
      'Изменить папку',
      'Найти одинаковые файлы внутри',
      'Выгрузить в файл (с паролем)',
      'Сохранить всё в PDF',
    ]) {
      expect(find.text(x), findsOneWidget, reason: x);
    }
    // Deleted from its own menu: back home, once.
    await t.ensureVisible(find.text('Удалить'));
    await t.tap(find.text('Удалить'));
    await t.pumpAndSettle();
    if (find.text('УДАЛИТЬ').evaluate().isNotEmpty) {
      await t.tap(find.text('УДАЛИТЬ'));
    }
    await pumpIo(t);
    await t.pumpAndSettle();
    expect(find.byType(FolderScreen), findsOneWidget);
    expect(find.text('Главная'), findsOneWidget);
    await t.pump(const Duration(seconds: 12));
  });

  testWidgets('and in the menu of an open note', (t) async {
    final (app, services) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    late Node note;
    await io(t, () async {
      note = await v.createNode(NodeType.note, null, title: 'Записка');
      final dir = await services.tempDir();
      final f = File('${dir.path}/a.jpg');
      await writeImage(f.path, 0x4080c0);
      await v.addFileAttachment(note, f, kind: AttachmentKind.image);
    });
    await t.pumpAndSettle();
    unawaited(openNode(t.element(find.byType(Scaffold).first), note));
    await pumpIo(t);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('editorMenu')));
    await t.pumpAndSettle();
    await all(t, 'menuMore');
    for (final x in ['same', 'shrink', 'packOut', 'pdf']) {
      expect(find.byKey(Key('menu_$x')), findsOneWidget, reason: x);
    }
  });
}
