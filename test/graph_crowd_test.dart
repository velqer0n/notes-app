import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/graph.dart';
import 'package:notty/data/models.dart';

import 'helpers.dart';

void main() {
  test('hundreds of notes around one title do not sit on each other', () {
    final center = Node(id: 'center', type: NodeType.note, title: 'Аниме');
    final others = [
      for (var i = 0; i < 300; i++)
        Node(id: 'n$i', type: NodeType.note, title: 'Персонаж $i'),
    ];
    final g = RelGraph(
      [center, ...others],
      [
        for (final o in others)
          GEdge(o.id, center.id, 'тайтл', EdgeKind.source),
      ],
      center.id,
    );
    final ps = forceLayout(g).values.toList();
    var minD = double.infinity;
    for (var i = 0; i < ps.length; i++) {
      for (var j = i + 1; j < ps.length; j++) {
        minD = math.min(minD, (ps[i] - ps[j]).distance);
      }
    }
    // A circle with its label is about 70 px wide.
    expect(minD, greaterThan(70));
  });

  test('the graph stops at the title a note is from', () async {
    final (_, v) = await newVault();
    final title = await v.createNode(
      NodeType.note,
      null,
      title: 'Блич',
      template: 'title',
    );
    final made = <String, Node>{};
    for (final name in ['Ичиго', 'Рукия', 'Бьякуя', 'Кон']) {
      final n = await v.createNode(
        NodeType.note,
        null,
        title: name,
        template: 'character',
      );
      n.data['sourceId'] = title.id;
      await v.save(n);
      made[name] = n;
    }
    await v.addRelation(made['Ичиго']!, 'friend', made['Рукия']!);
    await v.addRelation(made['Рукия']!, 'sibling', made['Бьякуя']!);
    String names(RelGraph g) =>
        (g.nodes.map((n) => n.title).toList()..sort()).join(', ');

    expect(const GraphFilter().depth, 1);
    expect(
      names(buildGraph(v, centerId: made['Ичиго']!.id, depth: 1)),
      'Блич, Ичиго, Рукия',
    );
    // Two steps go through Rukia to Byakuya, not through the title to Kon.
    expect(
      names(buildGraph(v, centerId: made['Ичиго']!.id, depth: 2)),
      'Блич, Бьякуя, Ичиго, Рукия',
    );
    // From the title itself everything from it is a direct link.
    expect(buildGraph(v, centerId: title.id).nodes, hasLength(5));
  });
}
