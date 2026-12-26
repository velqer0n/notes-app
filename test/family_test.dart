import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/family.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/relations.dart';
import 'package:notty/data/vault.dart';

import 'helpers.dart';

void main() {
  late Vault v;
  Future<Node> ch(String title, [String gender = '']) async {
    final n = await v.createNode(
      NodeType.note,
      null,
      title: title,
      template: 'character',
    );
    if (gender.isNotEmpty) n.data['gender'] = gender;
    await v.save(n);
    return n;
  }

  Future<void> rel(Node a, String type, Node b) async =>
      v.addRelation(a, type, b);

  test(
    'family tree: generations, couples, children under the couple',
    () async {
      (_, v) = await newVault();
      final minato = await ch('Минато', 'Мужской');
      final kushina = await ch('Кушина', 'Женский');
      final naruto = await ch('Наруто', 'Мужской');
      final hinata = await ch('Хината', 'Женский');
      final hiashi = await ch('Хиаши', 'Мужской');
      final hanabi = await ch('Ханаби', 'Женский');
      final boruto = await ch('Боруто', 'Мужской');
      final himawari = await ch('Химавари', 'Женский');
      await rel(naruto, 'parent', minato);
      await rel(kushina, 'child', naruto);
      await rel(minato, 'spouse', kushina);
      await rel(naruto, 'spouse', hinata);
      await rel(hinata, 'parent', hiashi);
      // Entered only as a sister: gets Хиаши as parent too.
      await rel(hanabi, 'sibling', hinata);
      for (final c in [boruto, himawari]) {
        await rel(c, 'parent', naruto);
        await rel(c, 'parent', hinata);
      }

      final g = KinGraph.of(v);
      expect(g.parentsOf(hanabi.id), contains(hiashi.id));
      expect(g.siblingsOf(boruto.id), {himawari.id});
      expect(g.rootOf(boruto.id), anyOf(minato.id, kushina.id));
      final roots = g.roots();
      expect(roots, contains(hiashi.id));
      // Кушина married in alongside Минато: one tree, not two.
      expect(
        roots.where((r) => r == minato.id || r == kushina.id),
        hasLength(1),
      );

      final t = layoutTree(g, minato.id);
      expect(t.generations, 3);
      final m = t.slotOf(minato.id)!, k = t.slotOf(kushina.id)!;
      final n = t.slotOf(naruto.id)!, h = t.slotOf(hinata.id)!;
      final b = t.slotOf(boruto.id)!, hm = t.slotOf(himawari.id)!;
      expect(m.y, k.y);
      expect(n.y, greaterThan(m.y));
      expect(b.y, greaterThan(n.y));
      expect(h.inLaw, isTrue); // has her own family
      // Children hang under the middle of Наруто–Хината.
      final mid = (n.cx + h.cx) / 2;
      expect(((b.cx + hm.cx) / 2 - mid).abs(), lessThan(1));
      // Cards never overlap.
      for (final a in t.slots) {
        for (final c in t.slots) {
          if (identical(a, c) || a.y != c.y) continue;
          expect(
            (a.x - c.x).abs(),
            greaterThanOrEqualTo(TreeMetrics.nodeW),
            reason: '${a.id} / ${c.id}',
          );
        }
      }

      // Folded: descendants hidden, counted.
      final f = layoutTree(g, minato.id, folded: {naruto.id});
      expect(f.slotOf(boruto.id), isNull);
      expect(f.slotOf(naruto.id)!.folded, 2);

      // Kinship words.
      String? term(Node a, Node b) => kinTerm(g, a.id, kinPath(g, a.id, b.id)!);
      expect(term(boruto, minato), 'дедушка');
      expect(term(boruto, hanabi), 'тётя');
      expect(term(hanabi, boruto), 'племянник');
      expect(term(himawari, boruto), 'брат');
      expect(term(naruto, hiashi), 'тесть');
      expect(term(hinata, minato), 'свёкор');
      expect(term(kushina, hinata), 'невестка');
      expect(
        kinChain(g, boruto.id, kinPath(g, boruto.id, minato.id)!),
        'Боруто → Наруто → Минато',
      );
    },
  );

  test('two marriages: children of each under their own couple', () async {
    (_, v) = await newVault();
    final p = await ch('Пол', 'Мужской');
    final a = await ch('Первая', 'Женский');
    final b = await ch('Вторая', 'Женский');
    final x = await ch('Сын от первой');
    final y = await ch('Дочь от второй');
    await rel(p, 'spouse', a);
    await rel(p, 'spouse', b);
    final ex = p.relations.first;
    await v.updateRelation(p.id, ex.id, (r) => r.former = true);
    await rel(x, 'parent', p);
    await rel(x, 'parent', a);
    await rel(y, 'parent', p);
    await rel(y, 'parent', b);
    final g = KinGraph.of(v);
    final t = layoutTree(g, p.id);
    final sp = t.slotOf(p.id)!, sa = t.slotOf(a.id)!, sb = t.slotOf(b.id)!;
    // One wife on each side.
    expect((sa.x < sp.x) != (sb.x < sp.x), isTrue);
    final sx = t.slotOf(x.id)!, sy = t.slotOf(y.id)!;
    // Each child is on the side of its mother.
    expect(sx.x < sp.x, sa.x < sp.x);
    expect(sy.x < sp.x, sb.x < sp.x);
    expect(
      t.lines.where((l) => l.kind == TreeLineKind.spouse && l.dashed),
      hasLength(1),
    );
    expect(kinTerm(g, p.id, kinPath(g, p.id, a.id)!), 'бывшая жена');
    expect(kinTerm(g, p.id, kinPath(g, p.id, b.id)!), 'жена');
    expect(kinTerm(g, b.id, kinPath(g, b.id, x.id)!), 'ребёнок супруга');
  });

  test('brothers without parents hang from "?"; teachers tree', () async {
    (_, v) = await newVault();
    final itachi = await ch('Итачи');
    final sasuke = await ch('Саске');
    await rel(itachi, 'sibling', sasuke);
    final g = KinGraph.of(v);
    final t = layoutTree(g, g.rootOf(sasuke.id));
    expect(t.slots.where((s) => s.unknown), hasLength(1));
    expect(t.slotOf(itachi.id)!.y, t.slotOf(sasuke.id)!.y);

    final jiraiya = await ch('Джирайя');
    final minato = await ch('Минато');
    final kakashi = await ch('Какаши');
    await rel(minato, 'mentor', jiraiya);
    await rel(minato, 'student', kakashi);
    await rel(kakashi, 'student', sasuke);
    final m = KinGraph.of(v, kind: TreeKind.mentor);
    expect(m.rootOf(sasuke.id), jiraiya.id);
    final mt = layoutTree(m, jiraiya.id);
    expect(mt.generations, 4);
    // Brothers are not part of the teachers' tree.
    expect(mt.slotOf(itachi.id), isNull);
  });

  void apart(TreeLayout t) {
    for (final a in t.slots) {
      for (final b in t.slots) {
        if (identical(a, b) || a.y != b.y) continue;
        expect((a.x - b.x).abs(), greaterThanOrEqualTo(TreeMetrics.nodeW));
      }
    }
  }

  group('the tree of one person', () {
    late Node ori, ichi, sora, karin, yuzu, kazui;
    setUp(() async {
      (_, v) = await newVault();
      ori = await ch('Орихиме', 'Женский');
      ichi = await ch('Ичиго', 'Мужской');
      sora = await ch('Сора', 'Мужской');
      karin = await ch('Карин', 'Женский');
      yuzu = await ch('Юзу', 'Женский');
      kazui = await ch('Казуи', 'Мужской');
      await rel(ori, 'spouse', ichi);
      await rel(sora, 'sibling', ori);
      await rel(karin, 'sibling', ichi);
      await rel(yuzu, 'sibling', ichi);
      await rel(kazui, 'parent', ori);
      await rel(kazui, 'parent', ichi);
    });
    TreeLayout of(KinGraph g, Node n, {bool kin = false}) =>
        layoutTree(g, g.rootOf(n.id), focus: n.id, kin: kin);

    test('no grandparents entered: a "?" on both sides', () {
      final g = KinGraph.of(v);
      final t = of(g, kazui);
      expect(t.slots.where((s) => s.unknown), hasLength(2));
      expect(t.slotOf(ori.id)!.y, t.slotOf(ichi.id)!.y);
      expect(t.slotOf(kazui.id)!.y, greaterThan(t.slotOf(ori.id)!.y));
      for (final n in [sora, karin, yuzu]) {
        expect(t.slotOf(n.id), isNull);
      }
      expect(sideKin(g, kazui.id), {sora.id, karin.id, yuzu.id});
      apart(t);
    });

    test('grandparents known on one side only: still both sides', () async {
      final isshin = await ch('Ишшин', 'Мужской');
      final masaki = await ch('Масаки', 'Женский');
      await rel(isshin, 'spouse', masaki);
      for (final c in [ichi, karin, yuzu]) {
        await rel(c, 'parent', isshin);
        await rel(c, 'parent', masaki);
      }
      final g = KinGraph.of(v);
      final t = of(g, kazui);
      final top = t.slotOf(isshin.id)!.y;
      expect(t.slotOf(masaki.id)!.y, top);
      // The mother's side is there too, as "?".
      final q = t.slots.singleWhere((s) => s.unknown);
      expect(q.id, '$unknownPrefix${ori.id}');
      expect(q.y, top);
      expect(t.slotOf(karin.id), isNull);
      apart(t);

      final k = of(g, kazui, kin: true);
      final y = k.slotOf(ori.id)!.y;
      for (final n in [ichi, sora, karin, yuzu]) {
        expect(k.slotOf(n.id)!.y, y, reason: n.title);
      }
      // Each side's brothers and sisters are on its outer side.
      final (l, r) = k.slotOf(ori.id)!.x < k.slotOf(ichi.id)!.x
          ? (ori, ichi)
          : (ichi, ori);
      double x(Node n) => k.slotOf(n.id)!.x;
      expect(x(l), lessThan(x(r)));
      for (final n in [sora, karin, yuzu]) {
        final ofLeft = (n == sora) == (l == ori);
        expect(ofLeft ? x(n) < x(l) : x(n) > x(r), isTrue, reason: n.title);
      }
      apart(k);
    });

    test('from the middle: own children below, parents above', () async {
      final isshin = await ch('Ишшин', 'Мужской');
      await rel(ichi, 'parent', isshin);
      final g = KinGraph.of(v);
      final t = of(g, ichi, kin: true);
      expect(t.slotOf(isshin.id)!.y, lessThan(t.slotOf(ichi.id)!.y));
      expect(t.slotOf(kazui.id)!.y, greaterThan(t.slotOf(ichi.id)!.y));
      expect(t.slotOf(karin.id)!.y, t.slotOf(ichi.id)!.y);
      apart(t);
    });

    test(
      'parents who are cousins, and a loop by mistake, do not hang',
      () async {
        final deda = await ch('Дед');
        await rel(ori, 'parent', deda);
        await rel(ichi, 'parent', deda);
        var t = of(KinGraph.of(v), kazui);
        expect(t.slots.where((s) => s.id == deda.id), hasLength(2));
        apart(t);
        await rel(deda, 'parent', kazui);
        t = of(KinGraph.of(v), kazui, kin: true);
        expect(t.slots, isNotEmpty);
      },
    );
  });
}
