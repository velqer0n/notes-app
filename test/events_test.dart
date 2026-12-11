import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/events.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/vault.dart';

import 'helpers.dart';

void main() {
  late Vault v;
  Future<Node> make(
    String title,
    String template, [
    Map<String, Object>? d,
  ]) async {
    final n = await v.createNode(
      NodeType.note,
      null,
      title: title,
      template: template,
    );
    if (d != null) n.data.addAll(d);
    await v.save(n);
    return n;
  }

  Future<void> join(Node e, Node c, int side, [String role = '']) async {
    final r = await v.addRelation(e, 'participant', c);
    await v.updateRelation(e.id, r!.id, (x) {
      x.side = side;
      x.role = role;
    });
  }

  test('battle record, deaths and kills from events', () async {
    (_, v) = await newVault();
    final naruto = await make('Наруто', 'character');
    final sasuke = await make('Саске', 'character');
    final pain = await make('Пейн', 'character');
    final b1 = await make('Наруто vs Пейн', 'event', {
      'kind': 'Битва',
      'order': '3',
    });
    final b2 = await make('Долина завершения', 'event', {
      'kind': 'Битва',
      'order': '1',
    });
    final b3 = await make('Финал', 'event', {'kind': 'Битва', 'order': '5'});
    final death = await make('Смерть Пейна', 'event', {
      'kind': 'Смерть',
      'order': '4',
    });
    b1.outcome = Outcome.side1;
    b2.outcome = Outcome.side2;
    b3.outcome = Outcome.draw;
    for (final e in [b1, b2, b3]) {
      await v.save(e);
    }
    await join(b1, naruto, 1);
    await join(b1, pain, 2);
    await join(b2, naruto, 1);
    await join(b2, sasuke, 2);
    await join(b3, naruto, 1);
    await join(b3, sasuke, 2, 'ранен');
    await join(death, pain, 1);
    await join(death, naruto, 2);

    final r = battleRecord(v, naruto);
    expect((r.battles, r.wins, r.losses, r.draws), (3, 1, 1, 1));
    expect(r.kills, 1);
    expect(battleRecord(v, pain).deaths, 1);
    expect(battleRecord(v, pain).losses, 1);
    expect(battleRecord(v, sasuke).wins, 1);

    // Ordered by place on the timeline.
    expect(eventsOf(v, naruto).map((p) => p.event.title), [
      'Долина завершения',
      'Наруто vs Пейн',
      'Смерть Пейна',
      'Финал',
    ]);
    final (s1, s2, none) = participantsOf(v, b3);
    expect(s1.single.other.id, naruto.id);
    expect(s2.single.role, 'ранен');
    expect(none, isEmpty);

    final tl = timeline(v, null);
    expect(tl.map((e) => e.event.title).first, 'Долина завершения');
    expect(
      tl.first.people.map((p) => p.id),
      containsAll([naruto.id, sasuke.id]),
    );
    expect(timeline(v, null, kind: 'Смерть').single.event.id, death.id);
    final top = topFighters(v, null);
    expect(top.first.$1.id, anyOf(naruto.id, sasuke.id));
    expect(top.map((t) => t.$1.id), isNot(contains(null)));
  });

  test('milestones are stored on the character', () async {
    (_, v) = await newVault();
    final c = await make('Какаши', 'character');
    c.milestones = [Milestone(when: '6 лет', text: 'стал генином')];
    await v.save(c);
    final again = v.get(c.id)!;
    expect(again.milestones.single.text, 'стал генином');
    expect(again.milestones.single.number, 6);
  });
}
