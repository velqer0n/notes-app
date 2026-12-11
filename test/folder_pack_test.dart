import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notty/core/crypto.dart';
import 'package:notty/data/folder_pack.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/relations.dart';

import 'helpers.dart';

void main() {
  test('a folder goes out and comes back with links and photos', () async {
    final (_, v) = await newVault();
    final tmp = await tempDir();
    final world = await v.createNode(NodeType.folder, null, title: 'Мир');
    final sub = await v.createNode(NodeType.folder, world.id, title: 'Кланы');
    final title = await v.createNode(
      NodeType.note,
      world.id,
      title: 'Сериал',
      template: 'title',
    );
    final hero = await v.createNode(
      NodeType.note,
      world.id,
      title: 'Герой',
      template: 'character',
    );
    final clan = await v.createNode(
      NodeType.note,
      sub.id,
      title: 'Клан',
      template: 'group',
    );
    final outside = await v.createNode(
      NodeType.note,
      null,
      title: 'Снаружи',
      template: 'character',
    );
    hero.data['sourceId'] = title.id;
    await v.save(hero);
    await v.addRelation(hero, 'member', clan);
    await v.addRelation(hero, 'friend', outside);
    final img = File('${tmp.path}/a.bin')..writeAsBytesSync([1, 2, 3, 4, 5]);
    final a = await v.addFileAttachment(hero, img, kind: AttachmentKind.image);
    hero.data['photoId'] = a.id;
    final sec = Section(title: 'История');
    sec.blocks = [
      Block(text: 'текст'),
      Block(kind: BlockKind.image, ref: a.id, width: 0.5),
    ];
    hero.sections = [sec];
    await v.save(hero);

    final pack = File('${tmp.path}/world.$packExtension');
    await exportFolder(v, world, 'секрет', pack, tmp, iterations: 1000);
    final info = await readPackInfo(pack, tmp);
    expect((info.title, info.notes, info.files), ('Мир', 4, 1));

    // Into another vault.
    final (_, w) = await newVault();
    await expectLater(
      importFolder(w, pack, 'не тот', null, tmp),
      throwsA(isA<WrongPasswordException>()),
    );
    final root = await importFolder(w, pack, 'секрет', null, tmp);
    expect(root.title, 'Мир');
    expect(root.parentId, isNull);
    final h = w.all.firstWhere((n) => n.title == 'Герой');
    expect(h.id, isNot(hero.id));
    final t = w.all.firstWhere((n) => n.title == 'Сериал');
    expect(h.data['sourceId'], t.id);
    final rels = w.relationsOf(h);
    expect(rels.map((r) => r.other.title), ['Клан']);
    final photo = h.data['photoId'] as String;
    expect(h.attachments.single.id, photo);
    expect(h.sections.single.blocks.last.ref, photo);
    expect(await w.readAttachment(photo), [1, 2, 3, 4, 5]);
    final k = w.all.firstWhere((n) => n.title == 'Клан');
    expect(w.get(k.parentId)!.title, 'Кланы');

    // Twice is fine: new ids each time.
    await importFolder(w, pack, 'секрет', null, tmp);
    expect(w.all.where((n) => n.title == 'Герой'), hasLength(2));
    expect(rels.single.kind.id, isNot(''));
    expect(relType('member').id, 'member');
  });
}
