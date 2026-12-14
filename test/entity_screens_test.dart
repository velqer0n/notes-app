import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/episodes.dart';
import 'package:notty/data/events.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/title_parts.dart';
import 'package:notty/ui/navigation.dart';

import 'fakes.dart';

Future<void> _open(WidgetTester tester, Node n) async {
  unawaited(openNode(tester.element(find.byType(Scaffold).last), n));
  await pumpIo(tester);
  await tester.pumpAndSettle();
}

void _back(WidgetTester tester) =>
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();

void main() {
  testWidgets('event: episode from the list, result, place on the path', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final (show, hero, battle) = await io(tester, () async {
      final show = await v.createNode(
        NodeType.note,
        null,
        title: 'Клинок',
        template: 'title',
      );
      applyParts(show, [TitlePart(count: 12), TitlePart(count: 12)]);
      final hero = await v.createNode(
        NodeType.note,
        null,
        title: 'Рэн',
        template: 'character',
      );
      hero.data['sourceId'] = show.id;
      await v.save(hero);
      // A moment in episode 20, before which the battle must come.
      show.setEpisode(20, EpisodeMark(people: [hero.id], best: 'Прощание'));
      await v.save(show);
      final battle = await v.createNode(
        NodeType.note,
        null,
        title: 'Битва у моста',
        template: 'event',
      );
      battle.data.addAll({'kind': 'Битва', 'sourceId': show.id});
      await v.save(battle);
      final r = await v.addRelation(battle, 'participant', hero);
      await v.updateRelation(battle.id, r!.id, (x) => x.side = 1);
      return (show, hero, battle);
    });
    await tester.pumpAndSettle();
    await _open(tester, battle);

    // "где:" → 2 сезон → серия 5 (17th of the title).
    await tester.tap(find.byKey(const Key('eventEp')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('epPart_1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('epPick_17')));
    await tester.pumpAndSettle();
    expect(v.get(battle.id)!.eventEpisode, 17);
    expect(find.text('где: 2 сезон · серия 5'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('outcome_side1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('outcome_side1')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('eventResult')), findsOneWidget);
    expect(find.text('Победа: Рэн'), findsOneWidget);
    _back(tester);
    await tester.pumpAndSettle();

    // On the hero's path the battle stands before the episode-20 moment.
    await _open(tester, hero);
    await charTab(tester, 'path');
    final ev = tester.getTopLeft(find.byKey(Key('eventRow_${battle.id}'))).dy;
    final mo = tester.getTopLeft(find.byKey(Key('mention_${show.id}_20'))).dy;
    expect(ev, lessThan(mo));
    expect(find.text('Битва · 2 сезон · серия 5'), findsOneWidget);
  });

  testWidgets('technique: rank, element, power; organisation: count', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final (tech, guild) = await io(tester, () async {
      final tech = await v.createNode(
        NodeType.note,
        null,
        title: 'Пламенный клинок',
        template: 'technique',
      );
      final guild = await v.createNode(
        NodeType.note,
        null,
        title: 'Орден',
        template: 'group',
      );
      for (final name in ['А', 'Б']) {
        final c = await v.createNode(
          NodeType.note,
          null,
          title: name,
          template: 'character',
        );
        await v.addRelation(guild, 'hasMember', c);
        await v.addRelation(tech, 'usedBy', c);
      }
      return (tech, guild);
    });
    await tester.pumpAndSettle();
    await _open(tester, tech);
    await tester.tap(find.byKey(const Key('techRank')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pick_rank_S')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('techElement')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pick_element_Огонь')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('techPower_7')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('entityKind')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pick_kind_Магия')));
    await tester.pumpAndSettle();
    final t = v.get(tech.id)!;
    expect(t.str('rank'), 'S');
    expect(t.str('element'), 'Огонь');
    expect(t.data['power'], 7);
    expect(t.str('kind'), 'Магия');
    expect(find.text('Ранг S'), findsOneWidget);
    expect(find.text('Сила 7'), findsOneWidget);
    expect(find.text('Владельцы (2)'), findsOneWidget);
    _back(tester);
    await tester.pumpAndSettle();

    await _open(tester, guild);
    expect(find.text('2 участника'), findsOneWidget);
    // Only members: one header for them, not two.
    expect(find.text('Участники (2)'), findsOneWidget);
    expect(find.text('Состав (2)'), findsNothing);
  });
}
