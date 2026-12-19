import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/criteria.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/templates.dart';

import 'helpers.dart';

void main() {
  test('a tier list gathers a folder\'s characters; reset and clear', () async {
    final (_, v) = await newVault();
    final bleach = await v.createNode(NodeType.folder, null, title: 'Блич');
    final squad = await v.createNode(
      NodeType.folder,
      bleach.id,
      title: 'Нулевой отряд',
    );
    for (final (t, f) in [
      ('Сендзюмару', squad.id),
      ('Ичибей', squad.id),
      ('Ичиго', bleach.id),
    ]) {
      await v.createNode(NodeType.note, f, title: t, template: 'character');
    }
    await v.createNode(
      NodeType.note,
      squad.id,
      title: 'Банкай',
      template: 'technique',
    );
    await v.createNode(
      NodeType.note,
      null,
      title: 'Наруто',
      template: 'character',
    );
    final tier = await v.createNode(
      NodeType.note,
      null,
      title: 'Сила',
      template: 'tier',
    );
    tier.data['tierFolder'] = bleach.id;
    tier.data['tierKind'] = 'character';
    expect(syncTier(tier, v), isTrue);
    String names(List<RankEntry> l) =>
        (l.map((e) => e.text).toList()..sort()).join(',');
    expect(names(tierPool(tier)), 'Ичибей,Ичиго,Сендзюмару');

    // Placed by hand, then «Сбросить»: all back unplaced and unpinned.
    final rows = tierRows(tier);
    final pool = tierPool(tier);
    rows.first.items.add(pool.removeAt(0)..pinned = true);
    setTiers(tier, rows, pool);
    resetTier(tier);
    expect(tierRows(tier).every((r) => r.items.isEmpty), isTrue);
    expect(tierPool(tier).length, 3);
    expect(tierPool(tier).any((e) => e.pinned), isFalse);

    // «Очистить»: nobody, and they do not come straight back.
    clearTier(tier, v);
    syncTier(tier, v);
    expect(tierPool(tier), isEmpty);

    // Only a squad: gathered anew without the ones kept out.
    tier.data
      ..['tierFolder'] = squad.id
      ..remove('tierOut');
    syncTier(tier, v);
    expect(names(tierPool(tier)), 'Ичибей,Сендзюмару');
  });
}
