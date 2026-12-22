import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/folder_pack.dart';
import 'package:notty/data/models.dart';
import 'package:notty/services/background_work.dart';
import 'package:notty/ui/folder_pack_ui.dart';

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
}
