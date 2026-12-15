import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/ui/navigation.dart';
import 'package:notty/ui/screens/editor_screen.dart';
import 'package:notty/ui/screens/folder_screen.dart';

import 'fakes.dart';

void main() {
  testWidgets('a note deleted in a folder: back to the folder, not out', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final folder = await io(tester, () async {
      final f = await v.createNode(NodeType.folder, null, title: 'Смотрел');
      await v.createNode(NodeType.note, f.id, title: 'Лишняя');
      return f;
    });
    await tester.pumpAndSettle();
    final nav = Navigator.of(tester.element(find.byType(Scaffold).last));
    nav.push(folderRoute(folder.id));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Лишняя'));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(find.byType(EditorScreen), findsOneWidget);

    await tester.tap(find.byKey(const Key('editorMenu')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Удалить').last);
    for (var i = 0; i < 5; i++) {
      await pumpIo(tester);
      await tester.pumpAndSettle();
    }
    expect(find.byType(EditorScreen), findsNothing);
    // Still in «Смотрел» (home is a folder screen too).
    expect(
      find.byWidgetPredicate(
        (w) => w is FolderScreen && w.folderId == folder.id,
      ),
      findsOneWidget,
    );
  });
}
