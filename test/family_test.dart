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

  test('bilateral: grandparents on both sides, siblings behind kin', () async {
    (_, v) = await newVault();
    final ori = await ch('Орихиме', 'Женский');
    final ichi = await ch('Ичиго', 'Мужской');
    final sora = await ch('Сора', 'Мужской');
    final karin = await ch('Карин', 'Женский');
    final yuzu = await ch('Юзу', 'Женский');
    final kazui = await ch('Казуи', 'Мужской');
    await rel(ori, 'spouse', ichi);
    await rel(sora, 'sibling', ori);
    await rel(karin, 'sibling', ichi);
    await rel(yuzu, 'sibling', ichi);
    await rel(kazui, 'parent', ori);
    await rel(kazui, 'parent', ichi);
    final g = KinGraph.of(v);

    // Compact (no kin): the couple, the child, and a "?" over each side —
    // the grandparents show on both, no uncles or aunts.
    final c = layoutTree(g, ori.id, bilateral: true, kin: false);
    expect(c.slots.where((s) => s.unknown), hasLength(2));
    expect(c.slotOf(ori.id)!.y, c.slotOf(ichi.id)!.y);
    expect(c.slotOf(kazui.id)!.y, greaterThan(c.slotOf(ori.id)!.y));
    final grandY = c.slots.firstWhere((s) => s.unknown).y;
    expect(grandY, lessThan(c.slotOf(ori.id)!.y));
    expect(c.slotOf(sora.id), isNull);
    expect(c.slotOf(karin.id), isNull);
    expect(c.slotOf(yuzu.id), isNull);

    // With kin: uncles and aunts on both sides, beside the parents.
    final k = layoutTree(g, ori.id, bilateral: true, kin: true);
    expect(k.slotOf(sora.id)!.y, k.slotOf(ori.id)!.y);
    expect(k.slotOf(karin.id)!.y, k.slotOf(ori.id)!.y);
    expect(k.slotOf(yuzu.id)!.y, k.slotOf(ori.id)!.y);
    // Sora on Орихиме's side, Карин/Юзу on Ичиго's side.
    expect(k.slotOf(sora.id)!.x < k.slotOf(ori.id)!.x, isTrue);
    expect(k.slotOf(karin.id)!.x > k.slotOf(ichi.id)!.x, isTrue);
    // No two cards in a row overlap.
    for (final a in k.slots) {
      for (final b in k.slots) {
        if (identical(a, b) || a.y != b.y) continue;
        expect((a.x - b.x).abs(), greaterThanOrEqualTo(TreeMetrics.nodeW));
      }
    }
  });
}
