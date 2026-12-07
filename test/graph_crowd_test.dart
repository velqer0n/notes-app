import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/graph.dart';
import 'package:notty/data/models.dart';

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
}
