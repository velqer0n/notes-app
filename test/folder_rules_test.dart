import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/folder_rules.dart';
import 'package:notty/data/models.dart';

import 'helpers.dart';

void main() {
  test('new records get what their folder says, old ones stay', () async {
    final (_, v) = await newVault();
    final top = await v.createFolder(null, 'Наруто');
    final old = await v.createNode(
      NodeType.note,
      top.id,
      template: 'character',
    );
    final title = await v.createNode(
      NodeType.note,
      null,
      title: 'Наруто',
      template: 'title',
    );
    FolderRules(
      tags: ['шиноби'],
      title: title.id,
      group: 'Наруто',
    ).writeTo(top);
    final sub = await v.createFolder(top.id, 'Персонажи');
    const FolderRules(plus: 'character', tags: ['герой']).writeTo(sub);

    final c = await v.createNode(NodeType.note, sub.id, template: 'character');
    expect(c.tags, ['шиноби', 'герой']);
    expect(c.data['sourceId'], title.id);
    final film = await v.createNode(NodeType.note, sub.id, template: 'title');
    expect(film.data['franchise'], 'Наруто');
    expect(film.data.containsKey('sourceId'), isFalse);
    final plain = await v.createNode(NodeType.note, sub.id);
    expect(plain.data.containsKey('sourceId'), isFalse);

    expect(rulesIn(v, sub.id).plus, 'character');
    expect(rulesIn(v, top.id).plus, isNull);
    expect(old.tags, isEmpty);
    expect(old.data['sourceId'], isNull);
    expect((await v.createFolder(sub.id, 'x')).tags, isEmpty);

    const FolderRules().writeTo(sub);
    expect(sub.data.containsKey('fresh'), isFalse);
  });
}
