import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/title_parts.dart';
import 'package:notty/ui/drawer_items.dart';

import 'fakes.dart';

void main() {
  testWidgets('запертая папка не светится в баннере, древе и корзине', (
    t,
  ) async {
    final (app, s) = await startApp(t);
    t.view.physicalSize = const Size(500, 3000);
    t.view.devicePixelRatio = 1;
    await setupVault(t);
    final v = app.vault;
    late Node f;
    await t.runAsync(() async {
      f = await v.createNode(NodeType.folder, null, title: 'Личное');
      final now = DateTime.now();
      final title = await v.createNode(
        NodeType.note,
        f.id,
        title: 'СЕКРЕТ онгоинг',
        template: 'title',
      );
      title.data['kind'] = 'Аниме';
      title.data['status'] = 'Смотрю';
      title.data['airs'] = now
          .add(const Duration(hours: 2))
          .toIso8601String()
          .substring(0, 16);
      applyParts(title, [TitlePart(count: 12, year: '2026')]);
      await v.save(title);
      final par = await v.createNode(
        NodeType.note,
        f.id,
        title: 'СЕКРЕТ родитель',
        template: 'character',
      );
      final kid = await v.createNode(
        NodeType.note,
        f.id,
        title: 'СЕКРЕТ ребёнок',
        template: 'character',
      );
      await v.addRelation(par, 'child', kid);
      await v.save(par);
      final gone = await v.createNode(
        NodeType.note,
        f.id,
        title: 'СЕКРЕТ удалённая',
      );
      await v.save(gone);
      await v.trash(gone.id);
      await v.setFolderPassword(f.id, '1234');
      v.relockFolders();
      await v.flush();
    });
    Future<void> go([int k = 8]) async {
      for (var i = 0; i < k; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 2)),
        );
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    BuildContext ctx() => t.element(find.byType(Scaffold).first);
    bool anySecret() {
      for (final e in find.byType(Text, skipOffstage: true).evaluate()) {
        final w = e.widget as Text;
        final x = w.data ?? w.textSpan?.toPlainText() ?? '';
        if (x.contains('СЕКРЕТ')) return true;
      }
      return false;
    }

    await go();
    expect(anySecret(), isFalse, reason: 'баннер на главной');
    Future<void> open(String id) async {
      final d = drawerItems.firstWhere((d) => d.id == id);
      d.open(ctx());
      await go();
      expect(anySecret(), isFalse, reason: id);
      t
          .state<NavigatorState>(find.byType(Navigator).first)
          .popUntil((r) => r.isFirst);
      await go(4);
    }

    await open('trees');
    await open('trash');
    // данные тоже не отдаются
    expect(v.trashed().where((n) => n.title.contains('СЕКРЕТ')), isEmpty);
  });
}
