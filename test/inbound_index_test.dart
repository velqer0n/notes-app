import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/models.dart';

import 'helpers.dart';

void main() {
  test('входящие связи резолвятся через обратный индекс', () async {
    final (_, v) = await newVault();
    final a = await v.createNode(NodeType.note, null, title: 'A');
    final b = await v.createNode(NodeType.note, null, title: 'B');
    final c = await v.createNode(NodeType.note, null, title: 'C');
    // A -> B (friend), A -> C, C -> B: B has two different inbound owners.
    await v.addRelation(a, 'friend', b);
    await v.addRelation(a, 'friend', c);
    await v.addRelation(c, 'friend', b);
    // B sees A and C as inbound.
    final bIn = v.relationsOf(b).map((r) => r.other.id).toSet();
    expect(bIn, containsAll([a.id, c.id]));
    // Second call (served from the cached index) is identical.
    expect(v.relationsOf(b).map((r) => r.other.id).toSet(), bIn);
    // After adding one more relation the index refreshes.
    final d = await v.createNode(NodeType.note, null, title: 'D');
    await v.addRelation(d, 'friend', b);
    expect(
      v.relationsOf(b).map((r) => r.other.id).toSet(),
      containsAll([a.id, c.id, d.id]),
    );
  });
}
