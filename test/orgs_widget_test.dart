import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/vault.dart';

import 'fakes.dart';

Future<void> _show(WidgetTester tester, Key key) async {
  await tester.scrollUntilVisible(
    find.byKey(key),
    300,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.drag(find.byType(Scrollable).first, const Offset(0, -200));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('title: characters by organisation, then «Разложить»', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final Vault v = app.vault;
    late Node title, gotei, s11, kenpachi, ikkaku, ichigo, rukia;
    await io(tester, () async {
      title = await v.createNode(
        NodeType.note,
        null,
        title: 'Блич',
        template: 'title',
      );
      Future<Node> make(
        String name,
        String template, [
        String text = '',
      ]) async {
        final n = await v.createNode(
          NodeType.note,
          null,
          title: name,
          template: template,
        );
        n.data['sourceId'] = title.id;
        n.text = text;
        await v.save(n);
        return n;
      }

      gotei = await make('Готей 13', 'group');
      s11 = await make('11 отряд', 'group');
      await v.addRelation(s11, 'partOf', gotei);
      kenpachi = await make('Кэмпачи', 'character');
      ikkaku = await make('Иккаку', 'character', 'Третий офицер 11 отряда.');
      ichigo = await make('Ичиго', 'character');
      rukia = await make('Рукия', 'character');
      final r = (await v.addRelation(kenpachi, 'member', s11))!;
      await v.updateRelation(kenpachi.id, r.id, (x) => x.role = 'капитан');
    });
    await tester.pumpAndSettle();
    await tester.tap(find.text('Блич'));
    await pumpIo(tester);
    await tester.pumpAndSettle();

    // Organisations have members: the tree is shown at once, opened.
    await _show(tester, const Key('hubSort'));
    expect(find.byKey(Key('orgRow_${gotei.id}')), findsOneWidget);
    expect(find.byKey(Key('orgRow_${s11.id}')), findsOneWidget);
    expect(find.byKey(Key('orgMember_${kenpachi.id}')), findsOneWidget);
    expect(find.text('капитан'), findsOneWidget);
    expect(find.byKey(const Key('orgNone')), findsOneWidget);
    // «Без организации» is closed: open it.
    expect(find.byKey(Key('orgMember_${ichigo.id}')), findsNothing);
    await tester.tap(find.byKey(const Key('orgNone')));
    await tester.pumpAndSettle();
    expect(find.byKey(Key('orgMember_${ichigo.id}')), findsOneWidget);

    // Back to a plain list.
    await tester.tap(find.byKey(const Key('hubViewList')));
    await tester.pumpAndSettle();
    expect(find.byKey(Key('orgRow_${gotei.id}')), findsNothing);
    await tester.tap(find.byKey(const Key('hubViewOrgs')));
    await tester.pumpAndSettle();
    expect(find.byKey(Key('orgRow_${gotei.id}')), findsOneWidget);

    await tester.tap(find.byKey(const Key('hubSort')));
    await tester.pumpAndSettle();
    expect(find.text('Разложить по организациям'), findsOneWidget);
    // Only those in no organisation; Кэмпачи is in one.
    expect(find.byKey(Key('sortChar_${kenpachi.id}')), findsNothing);
    expect(find.byKey(Key('sortChar_${ichigo.id}')), findsOneWidget);

    // A suggestion from the description.
    expect(find.byKey(Key('sortSug_${ikkaku.id}_${s11.id}')), findsOneWidget);
    await tester.tap(find.byKey(Key('sortSug_${ikkaku.id}_${s11.id}')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(v.orgIndex().groupsOf(ikkaku).single.group.id, s11.id);
    expect(find.byKey(Key('sortChar_${ikkaku.id}')), findsNothing);

    // An org tapped with nobody chosen: just a hint.
    await tester.tap(find.byKey(Key('sortOrg_${gotei.id}')));
    await tester.pumpAndSettle();
    expect(v.orgIndex().groupsOf(ichigo), isEmpty);

    // Two chosen, then a new subdivision for them.
    await tester.tap(find.byKey(Key('sortChar_${ichigo.id}')));
    await tester.tap(find.byKey(Key('sortChar_${rukia.id}')));
    await tester.pumpAndSettle();
    expect(find.text('Выбрано: 2 — нажмите организацию'), findsOneWidget);
    await tester.tap(find.byKey(const Key('sortNewOrg')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('newOrgName')), '13 отряд');
    await tester.tap(find.byKey(const Key('newOrgParent')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Готей 13').last);
    await tester.pumpAndSettle();
    expect(find.text('Создать и добавить (2)'), findsOneWidget);
    await tester.tap(find.byKey(const Key('newOrgOk')));
    // Saving takes longer on a loaded machine: wait for the members.
    for (var i = 0; i < 100; i++) {
      await pumpIo(tester);
      final made = v.all.where((n) => n.title == '13 отряд');
      if (made.isNotEmpty && v.orgIndex().membersOf(made.first).length == 2) {
        break;
      }
    }
    await tester.pumpAndSettle();
    final s13 = v.all.firstWhere((n) => n.title == '13 отряд');
    expect(s13.data['template'], 'group');
    expect(s13.data['sourceId'], title.id);
    final ix = v.orgIndex();
    expect(ix.parentOf(s13)?.id, gotei.id);
    expect(ix.membersOf(s13).map((m) => m.member.id).toSet(), {
      ichigo.id,
      rukia.id,
    });
    expect(find.text('Все персонажи разложены 🎉'), findsOneWidget);

    // Everyone: change a role, make someone former.
    await tester.tap(find.byKey(const Key('sortAll')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('sortMem_${rukia.id}_${s13.id}')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('memRole')), 'лейтенант');
    await tester.tap(find.byKey(const Key('memFormer')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('memSave')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    final m = v.orgIndex().groupsOf(rukia).single;
    expect(m.role, 'лейтенант');
    expect(m.former, isTrue);
    expect(find.text('13 отряд · бывш. лейтенант'), findsOneWidget);

    // And out of it.
    await tester.tap(find.byKey(Key('sortMem_${ichigo.id}_${s13.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('memRemove')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(v.orgIndex().groupsOf(ichigo), isEmpty);
  });

  testWidgets('organisation: subdivisions as folders, members by rank', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final Vault v = app.vault;
    late Node gotei, s11;
    await io(tester, () async {
      Future<Node> make(String name, String template) =>
          v.createNode(NodeType.note, null, title: name, template: template);
      gotei = await make('Готей 13', 'group');
      s11 = await make('11 отряд', 'group');
      await v.addRelation(s11, 'partOf', gotei);
      for (final (name, role) in [
        ('Юмичика', '5-й офицер'),
        ('Иккаку', '3-й офицер'),
        ('Ячиру', 'лейтенант'),
        ('Кэмпачи', 'капитан'),
      ]) {
        final c = await make(name, 'character');
        final r = (await v.addRelation(c, 'member', s11))!;
        await v.updateRelation(c.id, r.id, (x) => x.role = role);
      }
    });
    await tester.pumpAndSettle();
    await tester.tap(find.text('11 отряд'));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    final names = ['Кэмпачи', 'Ячиру', 'Иккаку', 'Юмичика'];
    await tester.scrollUntilVisible(
      find.text('Юмичика'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    final ys = [for (final n in names) tester.getTopLeft(find.text(n)).dy];
    final xs = [for (final n in names) tester.getTopLeft(find.text(n)).dx];
    // Two to a row, in rank order.
    expect(ys[0] < ys[2] || (ys[0] == ys[1] && xs[0] < xs[1]), isTrue);
    expect(ys[0], ys[1]);
    expect(xs[0], lessThan(xs[1]));
    expect(ys[2], greaterThan(ys[0]));

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Готей 13'));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(Key('orgCard_${s11.id}')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('4 участника'), findsOneWidget);
  });
}
