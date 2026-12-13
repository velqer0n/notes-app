import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/ui/screens/trash_screen.dart';

import 'fakes.dart';

void main() {
  testWidgets('trash: grid by default, list on demand, restore from grid', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final (a, b) = await io(tester, () async {
      final a = await v.createNode(NodeType.note, null, title: 'Первая');
      final b = await v.createNode(NodeType.note, null, title: 'Вторая');
      await v.trash(a.id);
      await v.trash(b.id);
      return (a, b);
    });
    await tester.pumpAndSettle();
    unawaited(
      Navigator.push(
        tester.element(find.byType(Scaffold).first),
        MaterialPageRoute(builder: (_) => const TrashScreen()),
      ),
    );
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Восстановить'), findsNothing); // grid
    await tester.tap(find.text('Первая'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('trashRestore')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(v.get(a.id)!.isTrashed, isFalse);

    await tester.tap(find.byKey(const Key('trashView')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(v.settings.trashList, isTrue);
    expect(find.byTooltip('Восстановить'), findsOneWidget);
    expect(v.get(b.id)!.isTrashed, isTrue);
  });
}
