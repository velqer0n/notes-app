import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/events.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/vault.dart';
import 'package:notty/ui/navigation.dart';
import 'package:notty/ui/screens/timeline_screen.dart';

import 'fakes.dart';

Future<Node> _make(
  WidgetTester tester,
  Vault v,
  String title, {
  String? template,
  Map<String, dynamic> data = const {},
}) async {
  final n = (await tester.runAsync(
    () => v.createNode(NodeType.note, null, title: title, template: template),
  ))!;
  if (data.isNotEmpty) {
    n.data.addAll(data);
    await tester.runAsync(() => v.save(n));
  }
  return n;
}

Future<void> _settle(WidgetTester tester) async {
  await pumpIo(tester);
  await tester.pumpAndSettle();
}

Finder _vertical() => find
    .byWidgetPredicate(
      (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
    )
    .first;

Future<void> _show(WidgetTester tester, Finder f) async {
  await tester.scrollUntilVisible(f, 200, scrollable: _vertical());
  await tester.pumpAndSettle();
  unawaited(Scrollable.ensureVisible(tester.element(f), alignment: 0.4));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('battle: sides, outcome, record on the character, timeline', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final a = await _make(tester, v, 'Герой', template: 'character');
    final b = await _make(tester, v, 'Злодей', template: 'character');
    final battle = await _make(
      tester,
      v,
      'Битва у моста',
      template: 'event',
      data: {'kind': 'Битва', 'when': 'серия 12', 'order': '12'},
    );
    await tester.pumpAndSettle();

    unawaited(openNode(tester.element(find.byType(Scaffold).first), battle));
    await _settle(tester);
    // Not in view mode: new note opens for editing? Ensure the hub shows.
    await _show(tester, find.byKey(const Key('addPart_1')));
    await tester.tap(find.byKey(const Key('addPart_1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('pickItem_${a.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pickManyOk')));
    await _settle(tester);
    await _show(tester, find.byKey(const Key('addPart_2')));
    await tester.tap(find.byKey(const Key('addPart_2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('pickItem_${b.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pickManyOk')));
    await _settle(tester);
    final (s1, s2, _) = participantsOf(v, battle);
    expect(s1.single.other.id, a.id);
    expect(s2.single.other.id, b.id);

    await _show(tester, find.byKey(const Key('outcome_side1')));
    await tester.tap(find.byKey(const Key('outcome_side1')));
    await _settle(tester);
    expect(battle.outcome, Outcome.side1);

    // The loser was wounded.
    await _show(tester, find.byKey(Key('part_${b.id}')));
    await tester.longPress(find.byKey(Key('part_${b.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('partRole_ранен')));
    await _settle(tester);
    expect(participantsOf(v, battle).$2.single.role, 'ранен');
    expect(battleRecord(v, a).wins, 1);
    expect(battleRecord(v, b).losses, 1);

    // The timeline from the side menu.
    unawaited(
      Navigator.push(
        tester.element(find.byType(Scaffold).first),
        MaterialPageRoute(builder: (_) => const TimelineScreen()),
      ),
    );
    await _settle(tester);
    expect(find.byKey(Key('tl_${battle.id}')), findsOneWidget);
    expect(find.byKey(const Key('topFighters')), findsOneWidget);
    expect(find.textContaining('победа: Герой'), findsOneWidget);
  });

  testWidgets('character: events list and milestones', (tester) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final c = await _make(tester, v, 'Герой', template: 'character');
    final e = await _make(
      tester,
      v,
      'Экзамен',
      template: 'event',
      data: {'kind': 'Экзамен / турнир'},
    );
    await tester.runAsync(() => v.addRelation(e, 'participant', c));
    await tester.pumpAndSettle();

    unawaited(openNode(tester.element(find.byType(Scaffold).first), c));
    await _settle(tester);
    await charTab(tester, 'path');
    await _show(tester, find.byKey(Key('eventRow_${e.id}')));
    expect(find.byKey(Key('eventRow_${e.id}')), findsOneWidget);

    await _show(tester, find.byKey(const Key('addMilestone')));
    await tester.tap(find.byKey(const Key('addMilestone')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('milestoneWhen')), '12 лет');
    await tester.tap(find.text('повысил ранг'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('milestoneSave')));
    await _settle(tester);
    expect(c.milestones.single.text, 'повысил ранг');
    expect(c.milestones.single.when, '12 лет');
    expect(find.byKey(const Key('milestone_0')), findsOneWidget);

    // Long press → delete.
    await tester.longPress(find.byKey(const Key('milestone_0')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('milestoneDelete')));
    await _settle(tester);
    expect(c.milestones, isEmpty);
  });
}
