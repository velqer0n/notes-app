import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/ui/screens/tree_screen.dart';

import 'fakes.dart';

void main() {
  testWidgets('карточка древа не вылезает при крупном шрифте', (t) async {
    final (app, s) = await startApp(t);
    t.view.physicalSize = const Size(360, 1500);
    t.view.devicePixelRatio = 1;
    t.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await setupVault(t);
    final v = app.vault;
    final parent = await io(t, () async {
      final p = await v.createNode(
        NodeType.note,
        null,
        title: 'Персонаж с очень длинным именем для проверки',
        template: 'character',
      );
      p.data['role'] = 'Главный герой';
      final kid = await v.createNode(
        NodeType.note,
        null,
        title: 'Ребёнок с тоже длинным именем',
        template: 'character',
      );
      await v.addRelation(p, 'child', kid);
      await v.save(p);
      return p;
    });
    unawaited(openTree(t.element(find.byType(Scaffold).first), parent));
    for (var i = 0; i < 8; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 2)),
      );
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(TreeScreen), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
