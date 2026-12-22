import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/events.dart';
import 'package:notty/data/fights.dart';
import 'package:notty/data/kind_groups.dart';
import 'package:notty/data/models.dart';
import 'package:notty/ui/navigation.dart';
import 'package:notty/ui/widgets/universe_hub.dart';

import 'fakes.dart';
import 'helpers.dart';

void main() {
  test('fight marks count in the record: всухую, слив', () async {
    final (_, v) = await newVault();
    final a = await v.createNode(
      NodeType.note,
      null,
      title: 'Кенпачи',
      template: 'character',
    );
    final b = await v.createNode(
      NodeType.note,
      null,
      title: 'Гремми',
      template: 'character',
    );
    final fight = await v.createNode(
      NodeType.note,
      null,
      title: 'Бой',
      template: 'event',
    );
    fight.data['kind'] = 'Битва';
    fight.outcome = Outcome.side1;
    fight.fightTags = ['Всухую', 'Слив'];
    fight.phases = [FightPhase(title: 'Банкай', lead: 1, when: 'серия 26')];
    await v.save(fight);
    final ra = await v.addRelation(fight, 'participant', a);
    await v.updateRelation(fight.id, ra!.id, (x) => x.side = 1);
    final rb = await v.addRelation(fight, 'participant', b);
    await v.updateRelation(fight.id, rb!.id, (x) => x.side = 2);
    final ga = battleRecord(v, a), gb = battleRecord(v, b);
    expect((ga.wins, ga.dryWins, ga.slivs), (1, 1, 0));
    expect((gb.losses, gb.dryLosses, gb.slivs), (1, 1, 1));
    final p = v.get(fight.id)!.phases.single;
    expect((p.title, p.lead, p.when), ('Банкай', 1, 'серия 26'));
  });

  test('who only helped: no win of his own, not named the winner', () async {
    final (_, v) = await newVault();
    Future<Node> note(String t, String kind) =>
        v.createNode(NodeType.note, null, title: t, template: kind);
    final main = await note('Зараки', 'character');
    final aid = await note('Ренджи', 'character');
    final foe = await note('Жерар', 'character');
    final fight = await note('Бой', 'event');
    fight.data['kind'] = 'Битва';
    fight.outcome = Outcome.side1;
    await v.save(fight);
    // The helper is added first: the winner must still be the main one.
    for (final (who, side, helped) in [
      (aid, 1, true),
      (main, 1, false),
      (foe, 2, false),
    ]) {
      final r = await v.addRelation(fight, 'participant', who);
      await v.updateRelation(fight.id, r!.id, (x) {
        x.side = side;
        x.helped = helped;
        if (who == foe) x.role = 'погиб';
      });
    }
    final death = await note('Смерть Жерара', 'event');
    death.data['kind'] = 'Смерть';
    await v.save(death);
    final d = await v.addRelation(death, 'participant', foe);
    await v.updateRelation(death.id, d!.id, (x) => x.side = 1);
    expect(winnersOf(v, v.get(fight.id)!), 'Зараки');
    final a = battleRecord(v, aid), m = battleRecord(v, main);
    expect((a.battles, a.wins, a.helped), (0, 0, 1));
    expect((m.battles, m.wins, m.helped), (1, 1, 0));
    // The same death in the battle and as an event is one.
    expect(battleRecord(v, foe).deaths, 1);
  });

  testWidgets('battle of many: main ones, «Помогали», «Кто что делал»', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final fight = await io(tester, () async {
      final e = await v.createNode(
        NodeType.note,
        null,
        title: 'Капитаны против Жерара',
        template: 'event',
      );
      e.data['kind'] = 'Битва';
      await v.save(e);
      for (final (t, side) in [('Зараки', 1), ('Ренджи', 1), ('Жерар', 2)]) {
        final p = await v.createNode(
          NodeType.note,
          null,
          title: t,
          template: 'character',
        );
        final r = await v.addRelation(
          e,
          'participant',
          p,
          note: t == 'Ренджи' ? 'начал бой и выбыл' : '',
        );
        await v.updateRelation(e.id, r!.id, (x) => x.side = side);
      }
      return e;
    });
    await tester.pumpAndSettle();
    unawaited(openNode(tester.element(find.byType(Scaffold).last), fight));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('helpers_1')), findsNothing);
    expect(find.byKey(const Key('whoDidWhat')), findsOneWidget);
    await tester.longPress(find.text('Ренджи').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('partHelped')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(find.text('Помогали (1)'), findsOneWidget);
    expect(find.text('Сторона 1 (1)'), findsOneWidget);
  });

  test('counter-picks are listed once from either side; turncoats', () async {
    final (_, v) = await newVault();
    final f = await v.createFolder(null, 'Блич');
    Future<Node> ch(String t) =>
        v.createNode(NodeType.note, f.id, title: t, template: 'character');
    final lille = await ch('Лилле Барро');
    final nanao = await ch('Нанао');
    final yhwach = await ch('Яхве');
    final ichigo = await ch('Ичиго');
    final r = await v.addRelation(lille, 'counteredBy', nanao);
    await v.updateRelation(lille.id, r!.id, (x) => x.note = 'Котэндзайсин');
    await v.addRelation(ichigo, 'counters', yhwach);
    final list = counterPicks(v, v.notesUnder(f.id));
    expect(
      [for (final p in list) '${p.counter.title}>${p.victim.title}:${p.why}'],
      ['Нанао>Лилле Барро:Котэндзайсин', 'Ичиго>Яхве:'],
    );

    final sr = await v.createNode(
      NodeType.note,
      f.id,
      title: 'Штернриттеры',
      template: 'group',
    );
    final bazz = await ch('Базз-Би');
    final m = await v.addRelation(bazz, 'member', sr);
    await v.updateRelation(bazz.id, m!.id, (x) {
      x.loyalty = 'feigned';
      x.period = 'до серии 20';
    });
    await v.addRelation(yhwach, 'leads', sr);
    final orgs = v.orgIndex();
    expect(isTurncoat(bazz, orgs), isTrue);
    expect(isTurncoat(yhwach, orgs), isFalse);
    final sub = kindSubs('Персонажи', [
      bazz,
      yhwach,
    ], orgs).firstWhere((s) => s.id == 'turncoat');
    expect(sub.count, 1);
    expect(
      orgs.groupsOf(bazz).single.label,
      'до серии 20 · не был верен, ждал момента',
    );
  });

  testWidgets('battle: mark, why and a stage from the event screen', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final fight = await io(tester, () async {
      final e = await v.createNode(
        NodeType.note,
        null,
        title: 'Бой у ворот',
        template: 'event',
      );
      e.data['kind'] = 'Битва';
      await v.save(e);
      return e;
    });
    await tester.pumpAndSettle();
    unawaited(openNode(tester.element(find.byType(Scaffold).last), fight));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    final tag = find.byKey(const Key('fightTag_Групповой'));
    await tester.ensureVisible(tag);
    await tester.pumpAndSettle();
    await tester.tap(tag);
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(v.get(fight.id)!.fightTags, ['Групповой']);
    await tester.ensureVisible(find.byKey(const Key('phaseAdd')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('phaseAdd')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('phaseTitle')), 'Подмога');
    await tester.tap(find.byKey(const Key('phaseLead_2')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('phaseSave')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(v.get(fight.id)!.phases.single.title, 'Подмога');
    expect(find.text('1. Подмога'), findsOneWidget);
  });
}
