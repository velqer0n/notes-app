import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/title_parts.dart';
import 'package:notty/ui/navigation.dart';

import 'fakes.dart';

void main() {
  testWidgets('отмена «+1 серия» после выхода не роняет экран', (t) async {
    final (app, s) = await startApp(t);
    t.view.physicalSize = const Size(412, 1600);
    t.view.devicePixelRatio = 1;
    await setupVault(t);
    final v = app.vault;
    final n = await io(t, () async {
      final n = await v.createNode(
        NodeType.note,
        null,
        title: 'Тайтл',
        template: 'title',
      );
      n.data['kind'] = 'Аниме';
      applyParts(n, [TitlePart(count: 12, year: '2020')]);
      await v.save(n);
      return n;
    });
    Future<void> go([int k = 8]) async {
      for (var i = 0; i < k; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 2)),
        );
        await t.pump(const Duration(milliseconds: 120));
      }
    }

    unawaited(openNode(t.element(find.byType(Scaffold).first), n));
    await go();
    await t.tap(find.byKey(const Key('continuePlus')));
    await go(4);
    // Leave the screen, then undo from the toast.
    t.state<NavigatorState>(find.byType(Navigator).first).pop();
    await go(6);
    await t.tap(find.text('ОТМЕНИТЬ'));
    await go(10);
    expect(t.takeException(), isNull);
  });
}
