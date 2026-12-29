import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/ui/screens/folder_screen.dart';

import 'fakes.dart';

void main() {
  testWidgets('a folder gone under another screen never stays empty', (
    t,
  ) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    late Node folder;
    await t.runAsync(() async {
      folder = await v.createNode(NodeType.folder, null, title: 'Папка');
    });
    await t.pumpAndSettle();
    final nav = Navigator.of(t.element(find.byType(Scaffold).first));
    unawaited(
      nav.push(
        MaterialPageRoute<void>(
          builder: (_) => FolderScreen(folderId: folder.id),
        ),
      ),
    );
    await t.pumpAndSettle();
    // A dialog lies over it, so the folder is drawn anew under it.
    unawaited(
      showDialog<void>(
        context: nav.context,
        builder: (_) => const AlertDialog(title: Text('Сверху')),
      ),
    );
    await t.pumpAndSettle();
    await t.runAsync(() => v.trash(folder.id));
    await t.pumpAndSettle();
    expect(find.text('Сверху'), findsOneWidget);
    nav.pop();
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 2));
    // Back home, and home itself is not popped.
    expect(find.text('Главная'), findsOneWidget);
    expect(find.byType(FolderScreen), findsOneWidget);
    expect(nav.canPop(), isFalse);
  });
}
