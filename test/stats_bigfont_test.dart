import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/title_parts.dart';
import 'package:notty/ui/drawer_items.dart';

import 'fakes.dart';

void main() {
  testWidgets('статистика на крупном шрифте строится без переполнений', (
    t,
  ) async {
    final (app, _) = await startApp(t);
    t.view.physicalSize = const Size(480, 2600);
    t.view.devicePixelRatio = 1;
    await setupVault(t);
    final v = app.vault;
    await t.runAsync(() async {
      for (final name in ['Персонажей много', 'Длинноеназваниебезпробелов']) {
        final n = await v.createNode(
          NodeType.note,
          null,
          title: name,
          template: 'title',
        );
        n.data['kind'] = 'Аниме';
        n.data['status'] = 'Просмотрено';
        applyParts(n, [TitlePart(count: 12, year: '2024', rating: 9)]);
        await v.save(n);
      }
      await v.flush();
    });
    // Large font everywhere.
    t.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    final ctx = t.element(find.byType(Scaffold).first);
    drawerItems.firstWhere((d) => d.id == 'stats').open(ctx);
    for (var i = 0; i < 10; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 2)),
      );
      await t.pump(const Duration(milliseconds: 120));
    }
    expect(find.text('Статистика'), findsOneWidget);
    expect(t.takeException(), isNull, reason: 'нет переполнений на 1.5×');
  });
}
