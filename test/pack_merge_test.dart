import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/folder_pack.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/relations.dart';
import 'package:notty/data/vault.dart';

import 'helpers.dart';

/// A lore pack like the Bleach one: anchor title, a character the user
/// already has, a new technique in a subfolder.
Future<File> _pack(Directory tmp, {String extra = ''}) async {
  final (_, v) = await newVault();
  final root = await v.createNode(NodeType.folder, null, title: 'Блич');
  final t = await v.createNode(
    NodeType.note,
    root.id,
    title: 'Блич',
    template: 'title',
  );
  t.data.addAll({'anchor': true, 'shiki': 'a269'});
  await v.save(t);
  final squad = await v.createNode(
    NodeType.folder,
    root.id,
    title: '6-й отряд',
  );
  final renji = await v.createNode(
    NodeType.note,
    squad.id,
    title: 'Ренджи Абарай',
    template: 'character',
  );
  renji.data.addAll({
    'lid': 'ch:renji',
    'sourceId': t.id,
    'aliases': ['Абарай Ренджи'],
    'text': 'Лейтенант 6-го отряда.',
  });
  renji.sections = [Section(title: 'Силы', text: 'Шикай: Забимару$extra')];
  await v.save(renji);
  final zab = await v.createNode(
    NodeType.note,
    squad.id,
    title: 'Забимару',
    template: 'technique',
  );
  zab.data.addAll({'lid': 'tq:zabimaru', 'sourceId': t.id});
  await v.save(zab);
  await v.addRelation(renji, 'technique', zab);
  final out = File('${tmp.path}/lore_${extra.length}.notty');
  await exportFolder(v, root, '1', out, tmp, iterations: 1000);
  return out;
}

List<Node> _named(Vault v, String title) => [
  for (final n in v.all)
    if (n.title == title && !n.isTrashed) n,
];

void main() {
  test(
    'a lore pack adds to the title the user has, twice without doubles',
    () async {
      final tmp = await tempDir();
      final pack = await _pack(tmp);
      final (_, v) = await newVault();
      final home = await v.createNode(NodeType.folder, null, title: 'Блич');
      final mine = await v.createNode(
        NodeType.note,
        home.id,
        title: 'Блич',
        template: 'title',
      );
      mine.data.addAll({'shiki': 'a269', 'rating': 9});
      await v.save(mine);
      final renji = await v.createNode(
        NodeType.note,
        home.id,
        title: 'Абарай Ренджи',
        template: 'character',
      );
      renji.data.addAll({'sourceId': mine.id, 'text': 'Мой любимый.'});
      await v.save(renji);

      var report = (0, 0);
      final root = await importFolder(
        v,
        pack,
        '1',
        null,
        tmp,
        report: (a, u) => report = (a, u),
      );
      expect(root.id, home.id);
      expect(_named(v, 'Блич').where((n) => n.isFolder), hasLength(1));
      expect(_named(v, 'Блич').where((n) => !n.isFolder), hasLength(1));
      // My character: my text kept, the pack's section and link added.
      expect(renji.text, 'Мой любимый.');
      expect(
        renji.sections.firstWhere((s) => s.title == 'Силы').text,
        'Шикай: Забимару',
      );
      final zab = _named(v, 'Забимару').single;
      expect(renji.relations.single.targetId, zab.id);
      expect(zab.data['sourceId'], mine.id);
      expect(v.get(zab.parentId!)!.title, '6-й отряд');
      expect(v.get(zab.parentId!)!.parentId, home.id);
      expect(report, (2, 1)); // new: squad, technique; filled: Renji

      // The next pack updates: no second squad, technique or Renji.
      await importFolder(v, await _pack(tmp, extra: '!'), '1', null, tmp);
      expect(_named(v, '6-й отряд'), hasLength(1));
      expect(_named(v, 'Забимару'), hasLength(1));
      expect(_named(v, 'Ренджи Абарай'), isEmpty);
      expect(renji.relations, hasLength(1));
    },
  );

  test('without the title it comes in as its own folder', () async {
    final tmp = await tempDir();
    final pack = await _pack(tmp);
    final (_, v) = await newVault();
    final root = await importFolder(v, pack, '1', null, tmp);
    expect(root.isFolder, isTrue);
    expect(_named(v, 'Блич'), hasLength(2));
    expect(_named(v, 'Ренджи Абарай'), hasLength(1));
  });

  test(
    'a newer pack replaces its notes unless the user changed them',
    () async {
      final tmp = await tempDir();
      final (_, v) = await newVault();
      final home = await v.createNode(NodeType.folder, null, title: 'Блич');
      final mine = await v.createNode(
        NodeType.note,
        home.id,
        title: 'Блич',
        template: 'title',
      );
      mine.data['shiki'] = 'a269';
      await v.save(mine);
      await importFolder(v, await _pack(tmp), '1', null, tmp);
      Node renji() => _named(v, 'Ренджи Абарай').single;
      String powers() =>
          renji().sections.firstWhere((s) => s.title == 'Силы').text;
      expect(powers(), 'Шикай: Забимару');

      await importFolder(v, await _pack(tmp, extra: '!'), '1', null, tmp);
      expect(powers(), 'Шикай: Забимару!');
      expect(renji().relations, hasLength(1));

      final r = renji();
      r.data['text'] = 'Моя правка.';
      await v.save(r);
      await importFolder(v, await _pack(tmp, extra: '!!'), '1', null, tmp);
      expect(renji().text, 'Моя правка.');
      expect(powers(), 'Шикай: Забимару!');
    },
  );
}
