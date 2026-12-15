import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/ui/navigation.dart';

import 'fakes.dart';

void main() {
  testWidgets('a title\'s text folds, and stays folded', (tester) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final t = await io(tester, () async {
      final t = await v.createNode(
        NodeType.note,
        null,
        title: 'Кагуя',
        template: 'title',
      );
      t.text = 'Первая строка описания.\nВторая.';
      await v.save(t);
      return t;
    });
    await tester.pumpAndSettle();
    unawaited(openNode(tester.element(find.byType(Scaffold).last), t));
    for (var i = 0; i < 6; i++) {
      await pumpIo(tester);
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();
    final fold = find.byKey(const Key('textFold'));
    await tester.ensureVisible(fold);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('contentField')), findsOneWidget);
    final updated = v.get(t.id)!.updatedAt;

    await tester.tap(fold);
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('contentField')), findsNothing);
    expect(find.text('Первая строка описания. Вторая.'), findsOneWidget);
    expect(v.get(t.id)!.data['textFolded'], isTrue);
    expect(v.get(t.id)!.updatedAt, updated, reason: 'not an edit');

    await tester.tap(find.byKey(const Key('textFoldPreview')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('contentField')), findsOneWidget);
  });
}
