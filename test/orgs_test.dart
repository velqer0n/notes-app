import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/orgs.dart';
import 'package:notty/data/vault.dart';

import 'helpers.dart';

void main() {
  late Vault v;
  late Node title;

  Future<Node> char(String name, {String text = ''}) async {
    final n = await v.createNode(
      NodeType.note,
      null,
      title: name,
      template: 'character',
    );
    n.data['sourceId'] = title.id;
    n.text = text;
    await v.save(n);
    return n;
  }

  Future<Node> org(String name, {Node? partOf}) async {
    final g = await v.createNode(
      NodeType.note,
      null,
      title: name,
      template: 'group',
    );
    g.data['sourceId'] = title.id;
    await v.save(g);
    if (partOf != null) await v.addRelation(g, 'partOf', partOf);
    return g;
  }

  Future<void> role(Node m, Node g, String r, {bool former = false}) async {
    final rel = (await v.addRelation(m, 'member', g))!;
    await v.updateRelation(m.id, rel.id, (x) {
      x.role = r;
      x.former = former;
    });
  }

  setUp(() async {
    (_, v) = await newVault();
    title = await v.createNode(
      NodeType.note,
      null,
      title: 'Блич',
      template: 'title',
    );
  });

  test('rank: captain, lieutenant, numbered officers, others, former', () {
    expect(rankOfRole('', leader: true), 0);
    expect(rankOfRole('капитан'), 1);
    expect(rankOfRole('Председатель'), 1);
    expect(rankOfRole('вице-председатель'), 2);
    expect(rankOfRole('заместитель капитана'), 2);
    expect(rankOfRole('лейтенант'), 2);
    expect(rankOfRole('3-й офицер'), lessThan(rankOfRole('5-й офицер')));
    expect(rankOfRole('5-й офицер'), lessThan(rankOfRole('медик')));
    expect(rankOfRole('медик'), lessThan(rankOfRole('')));
    expect(rankOfRole('капитан', former: true), greaterThan(rankOfRole('')));
  });

  test('tree: Готей 13 › 11 отряд, members by rank, counts', () async {
    final gotei = await org('Готей 13');
    final s11 = await org('11 отряд', partOf: gotei);
    final s2 = await org('2 отряд');
    await v.addRelation(gotei, 'subOrg', s2); // added from the other side
    final zero = await org('Нулевой отряд');

    final ikkaku = await char('Иккаку');
    final kenpachi = await char('Кэмпачи');
    final yachiru = await char('Ячиру');
    final yumichika = await char('Юмичика');
    final soi = await char('Сой Фон');
    await char('Ичиго');
    await role(ikkaku, s11, '3-й офицер');
    await role(yumichika, s11, '5-й офицер');
    await role(yachiru, s11, 'лейтенант');
    await role(kenpachi, s11, 'капитан');
    await v.addRelation(s2, 'leader', soi);

    final ix = v.orgIndex();
    expect(identical(ix, v.orgIndex()), isTrue, reason: 'cached');
    expect(ix.childrenOf(gotei).map((g) => g.title), ['2 отряд', '11 отряд']);
    expect(ix.pathOf(s11), 'Готей 13 › 11 отряд');
    expect(ix.membersOf(s11).map((m) => m.member.title), [
      'Кэмпачи',
      'Ячиру',
      'Иккаку',
      'Юмичика',
    ]);
    expect(ix.membersOf(s2).single.leader, isTrue);
    expect(ix.allMemberIds(gotei).length, 5);
    expect(ix.groupsOf(kenpachi).single.group.id, s11.id);

    final chars = v.workCharacters(title);
    final work = ix.groupsOfWork(v.groupsOf(title.id), chars);
    expect(work.map((g) => g.id).toSet(), {gotei.id, s11.id, s2.id, zero.id});
    expect(ix.tops(work).map((g) => g.title), ['Готей 13', 'Нулевой отряд']);
    expect(ix.flatten(work).map((e) => '${e.$2}${e.$1.title}'), [
      '0Готей 13',
      '12 отряд',
      '111 отряд',
      '0Нулевой отряд',
    ]);
    expect(chars.where((c) => !ix.inAny(c)).map((c) => c.title), ['Ичиго']);

    // A change makes a new index.
    await role(await char('Ячиру 2'), zero, '');
    expect(identical(ix, v.orgIndex()), isFalse);
  });

  test('member and leader of the same group: one line; no loops', () async {
    final a = await org('Акацуки');
    final b = await org('Ветвь', partOf: a);
    await v.addRelation(a, 'partOf', b); // would be a loop: ignored
    final pain = await char('Пейн');
    await v.addRelation(pain, 'member', a);
    await v.addRelation(a, 'leader', pain);
    final ix = v.orgIndex();
    final m = ix.membersOf(a).single;
    expect(m.leader, isTrue);
    expect(m.label, 'лидер');
    expect(ix.tops([a, b]).length, 1);
  });

  test('former members go last and are marked', () async {
    final council = await org('Студсовет');
    final discipline = await org('Дисциплинарный комитет');
    final ino = await char('Ино');
    final miko = await char('Мико');
    await role(ino, discipline, '', former: true);
    await role(miko, discipline, 'член');
    await role(ino, council, 'секретарь');
    final ix = v.orgIndex();
    expect(ix.membersOf(discipline).map((m) => m.member.title), [
      'Мико',
      'Ино',
    ]);
    expect(ix.membersOf(discipline).last.label, 'бывш.');
    expect(ix.groupsOf(ino).length, 2);
    expect(ix.allMemberIds(discipline, withFormer: false), {miko.id});
  });

  test('suggestions from descriptions take the most precise org', () async {
    final gotei = await org('Готей 13');
    final s11 = await org('11 отряд', partOf: gotei);
    await org('1 отряд', partOf: gotei);
    final council = await org('Студенческий совет');
    final k = await char(
      'Кэмпачи',
      text: 'Капитан 11-го отряда Готея 13, любит сражаться.',
    );
    final s = await char(
      'Сиро',
      text: 'Член студенческого совета академии Сютин.',
    );
    final x = await char('Ичиго', text: 'Заменитель синигами, 15 лет.');
    final ix = v.orgIndex();
    final groups = ix.groupsOfWork(v.groupsOf(title.id), []);
    expect(suggestGroups(k, groups, ix).map((g) => g.title), ['11 отряд']);
    expect(suggestGroups(s, groups, ix).single.id, council.id);
    expect(suggestGroups(x, groups, ix), isEmpty);

    // Not offered again once in it.
    await v.addRelation(k, 'member', s11);
    final ix2 = v.orgIndex();
    expect(suggestGroups(k, groups, ix2), isEmpty);
  });
}
