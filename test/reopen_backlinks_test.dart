import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';

import 'fakes.dart';

void main() {
  testWidgets('a long «Связано» starts folded, opens by kind', (tester) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    await tester.runAsync(() async {
      await v.createNode(NodeType.note, null, title: 'Цель');
      for (var i = 0; i < 6; i++) {
        final n = await v.createNode(
          NodeType.note,
          null,
          title: 'Герой $i',
          template: 'character',
        );
        n.text = 'см. [[Цель]]';
        await v.save(n);
      }
      final e = await v.createNode(
        NodeType.note,
        null,
        title: 'Битва',
        template: 'event',
      );
      e.text = '[[Цель]]';
      await v.save(e);
    });
    await pumpIo(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Цель'));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    await tester.dragUntilVisible(
      find.byKey(const Key('backlinksHead')),
      find.byType(ListView).first,
      const Offset(0, -300),
    );
    expect(find.text('Связано · 7'), findsOneWidget);
    // Folded: three shown and «show all».
    expect(find.text('Показать все (7)'), findsOneWidget);
    expect(find.textContaining('Персонажи ·'), findsNothing);
    await tester.tap(find.byKey(const Key('backlinksAll')));
    await tester.pumpAndSettle();
    expect(find.text('Персонажи · 6'), findsOneWidget);
    expect(find.text('Бои и события · 1'), findsOneWidget);
    // A kind folds on its own.
    await tester.tap(find.byKey(const Key('backlinksKind_Персонажи')));
    await tester.pumpAndSettle();
    expect(find.text('Герой 0'), findsNothing);
    expect(find.text('Битва'), findsOneWidget);
  });

  testWidgets('after locking, the app opens where it was left', (tester) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    await tester.runAsync(() async {
      final f = await v.createNode(NodeType.folder, null, title: 'Аниме');
      final n = await v.createNode(NodeType.note, f.id, title: 'Заметка');
      n.text = 'текст внутри';
      await v.save(n);
    });
    await pumpIo(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Аниме'));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Заметка'));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    unawaited(app.lock());
    await pumpUntil(tester, find.byKey(const Key('masterPw')));
    await tester.enterText(find.byKey(const Key('masterPw')), 'master');
    await tester.tap(find.byKey(const Key('unlockBtn')));
    await pumpUntil(tester, find.text('текст внутри'));
    await tester.pumpAndSettle();
    expect(find.text('текст внутри'), findsOneWidget);
    // Back goes to its folder, then home.
    await tester.binding.handlePopRoute();
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(find.text('Заметка'), findsOneWidget);
    expect(find.text('Аниме'), findsWidgets);
  });
}
