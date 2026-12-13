import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/relations.dart';

import 'helpers.dart';

void main() {
  test('a leader is not also listed as a member', () async {
    final (_, v) = await newVault();
    final mei = await v.createNode(NodeType.note, null, title: 'Мэй');
    final land = await v.createNode(NodeType.note, null, title: 'Mizu no kuni');
    await v.addRelation(mei, 'member', land);
    await v.addRelation(mei, 'leads', land);
    expect(v.relationsOf(mei), hasLength(2));
    final shown = withoutRepeats(v.relationsOf(mei));
    expect(shown.map((r) => r.kind.id), ['leads']);
    // From the group: only "Лидер", not also "Участники".
    final there = withoutRepeats(v.relationsOf(land));
    expect(there.map((r) => r.kind.id), ['leader']);
  });
}
