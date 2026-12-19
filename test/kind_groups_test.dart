import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/kind_groups.dart';
import 'package:notty/data/models.dart';
import 'package:notty/ui/widgets/item_tile.dart';

import 'fakes.dart';
import 'helpers.dart';

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await pumpIo(tester);
    await tester.pump(const Duration(milliseconds: 50));
  }
  await tester.pumpAndSettle();
}

void main() {
  test('characters split by organisation (with its parts), gender', () async {
    final (_, v) = await newVault();
    final f = await v.createFolder(null, 'Блич');
    final gotei = await v.createNode(
      NodeType.note,
      f.id,
      title: 'Готей 13',
      template: 'group',
    );
    final squad = await v.createNode(
      NodeType.note,
      f.id,
      title: '4 отряд',
      template: 'group',
    );
    await v.addRelation(squad, 'partOf', gotei);
    final a = await v.createNode(
      NodeType.note,
      f.id,
      title: 'Унохана',
      template: 'character',
    );
    a.data['gender'] = 'Женский';
    await v.save(a);
    final b = await v.createNode(
      NodeType.note,
      f.id,
      title: 'Ичиго',
      template: 'character',
    );
    b.data['gender'] = 'Мужской';
    await v.save(b);
    await v.addRelation(squad, 'hasMember', a);
    final subs = kindSubs('Персонажи', [a, b], v.orgIndex());
    final labels = [for (final s in subs) '${s.label}·${s.depth}·${s.count}'];
    expect(labels, containsAll(['Готей 13·0·1', '4 отряд·1·1']));
    expect(labels, containsAll(['Женские·0·1', 'Мужские·0·1']));
    final org = subs.firstWhere((s) => s.label == 'Готей 13');
    expect(fitsKindSub(a, org.id, v.orgIndex()), isTrue);
    expect(fitsKindSub(b, org.id, v.orgIndex()), isFalse);
    // One value for everyone splits nothing.
    expect(
      kindSubs('Персонажи', [a], v.orgIndex()).where((s) => s.section == 'Пол'),
      isEmpty,
    );
  });

  testWidgets('kind chips gather from subfolders and open their lines', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    await io(tester, () async {
      final u = await v.createFolder(null, 'Вселенная');
      final chars = await v.createFolder(u.id, 'Персонажи');
      final girls = await v.createFolder(chars.id, 'Девушки');
      for (var i = 0; i < 6; i++) {
        final c = await v.createNode(
          NodeType.note,
          i < 3 ? girls.id : chars.id,
          title: 'Герой $i',
          template: 'character',
        );
        c.data['gender'] = i < 3 ? 'Женский' : 'Мужской';
        await v.save(c);
      }
      for (var i = 0; i < 2; i++) {
        final t = await v.createNode(
          NodeType.note,
          u.id,
          title: 'Банкай $i',
          template: 'technique',
        );
        await v.save(t);
      }
    });
    await tester.pumpAndSettle();
    await tester.tap(find.text('Вселенная'));
    await _settle(tester);
    // Only a folder and two notes here, but the characters inside count.
    expect(find.byKey(const Key('kindChips')), findsOneWidget);
    expect(find.text('Персонажи 6'), findsOneWidget);
    await tester.tap(find.byKey(const Key('kind_Персонажи')));
    await _settle(tester);
    expect(find.byKey(const Key('kindSubs')), findsOneWidget);
    await tester.tap(find.byKey(const Key('kindSub_Женские')));
    await _settle(tester);
    expect(find.text('Персонажи: Женские 3'), findsOneWidget);
    expect(find.byType(ItemTile), findsNWidgets(3));
    // The whole kind again.
    await tester.ensureVisible(find.byKey(const Key('kind_Персонажи')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('kind_Персонажи')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('kindSub_all')));
    await _settle(tester);
    expect(find.byType(ItemTile), findsNWidgets(6));
    await tester.drag(find.byKey(const Key('kindChips')), const Offset(600, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('kind_all')));
    await _settle(tester);
    expect(find.byType(ItemTile), findsNWidgets(3));
  });
}
