import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';

import 'fakes.dart';

void main() {
  testWidgets('drawer «Папки»: tree, search, open a deep folder', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final (a, c) = await io(tester, () async {
      final a = await v.createNode(NodeType.folder, null, title: 'Аниме');
      final b = await v.createNode(NodeType.folder, a.id, title: 'Сёнены');
      final c = await v.createNode(NodeType.folder, b.id, title: 'Блич');
      await v.createNode(NodeType.note, c.id, title: 'Заметка в Бличе');
      return (a, c);
    });
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.menu));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('drawer_folders')));
    await tester.pumpAndSettle();
    expect(find.byKey(Key('folderRow_${a.id}')), findsOneWidget);
    expect(find.byKey(Key('folderRow_${c.id}')), findsNothing);

    // Search finds the deep one, with where it is.
    await tester.enterText(find.byKey(const Key('foldersSearch')), 'бли');
    await tester.pumpAndSettle();
    expect(find.text('Аниме › Сёнены · 1'), findsOneWidget);
    await tester.tap(find.byKey(Key('folderRow_${c.id}')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(find.text('Заметка в Бличе'), findsOneWidget);
  });
}
