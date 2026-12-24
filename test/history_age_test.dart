import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/models.dart';

import 'helpers.dart';

void main() {
  test('versions of notes long untouched go, the notes stay', () async {
    final (_, v) = await newVault();
    Future<Node> note(String t, int daysAgo) async {
      final n = await v.createNode(NodeType.note, null, title: t);
      for (var i = 0; i < 3; i++) {
        n.title = '$t $i';
        await v.save(n);
        await v.snapshot(n);
      }
      n.updatedAt = DateTime.now().subtract(Duration(days: daysAgo));
      await v.save(n, touch: false);
      return n;
    }

    final old = await note('Старая', 10);
    final fresh = await note('Новая', 0);
    final had = (await v.versions(old.id)).length;
    expect(had, greaterThan(0));
    final (notes, bytes) = await v.dropOldHistory(
      const Duration(days: 3),
      count: true,
    );
    expect((notes, bytes > 0), (1, true));
    expect((await v.versions(old.id)).length, had, reason: 'only counted');
    await v.dropOldHistory(const Duration(days: 3));
    expect(await v.versions(old.id), isEmpty);
    expect(await v.versions(fresh.id), isNotEmpty);
    expect(v.get(old.id)!.title, 'Старая 2');
  });
}
