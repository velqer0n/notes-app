import 'dart:io';

import 'package:archive/archive.dart';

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

  test('a big video is unpacked from disk, intact', () async {
    // Several chunks and not a multiple of the zip buffer: the pack is
    // read entry by entry from the file, not whole into memory.
    final (_, v) = await newVault();
    final tmp = await tempDir();
    final world = await v.createNode(NodeType.folder, null, title: 'Мир');
    final fight = await v.createNode(
      NodeType.note,
      world.id,
      title: 'Бой',
      template: 'event',
    );
    final bytes = List<int>.generate(3 * 1024 * 1024 + 17, (i) => i * 7 % 251);
    final clip = File('${tmp.path}/c.mp4')..writeAsBytesSync(bytes);
    await v.addFileAttachment(fight, clip, kind: AttachmentKind.video);
    final pack = File('${tmp.path}/w.$packExtension');
    await exportFolder(v, world, '1', pack, tmp, iterations: 1000);
    expect((await readPackInfo(pack, tmp)).files, 1);
    final (_, w) = await newVault();
    await importFolder(w, pack, '1', null, tmp);
    final f = w.all.firstWhere((n) => n.title == 'Бой');
    final a = f.attachments.single;
    expect(a.kind, AttachmentKind.video);
    expect(await w.readAttachment(a.id), bytes);
    // Nothing left behind in the temp folder but the pack and the clip.
    final left = tmp.listSync().map((e) => e.path.split('/').last).toSet();
    expect(left.where((n) => n.startsWith('unpack_')), isEmpty);
  });

  test('a photo two notes share is packed once and kept once', () async {
    final (_, v) = await newVault();
    final tmp = await tempDir();
    final dir = await v.createNode(NodeType.folder, null, title: 'Папка');
    final img = File('${tmp.path}/a.bin')..writeAsBytesSync([7, 8, 9]);
    for (final name in ['Первый', 'Второй']) {
      final n = await v.createNode(NodeType.note, dir.id, title: name);
      final a = await v.addFileAttachment(n, img, kind: AttachmentKind.image);
      n.gallery = [a.id];
      await v.save(n);
    }
    final pack = File('${tmp.path}/p.$packExtension');
    await exportFolder(v, dir, '1', pack, tmp, iterations: 1000);
    expect((await readPackInfo(pack, tmp)).files, 2);
    final zip = ZipDecoder().decodeBytes(pack.readAsBytesSync());
    expect(zip.files.where((f) => f.name.startsWith('files/')), hasLength(1));

    final (_, w) = await newVault();
    await importFolder(w, pack, '1', null, tmp);
    final ids = [
      for (final name in ['Первый', 'Второй'])
        w.all.firstWhere((n) => n.title == name).gallery.single,
    ];
    expect(ids.toSet(), hasLength(1));
    expect(w.store.filesDir.listSync(), hasLength(1));
    // Gone from one note, whole in the other; gone with the last.
    final (one, two) = (
      w.all.firstWhere((n) => n.title == 'Первый'),
      w.all.firstWhere((n) => n.title == 'Второй'),
    );
    await w.removeAttachment(one, ids.first);
    expect(await w.readAttachment(ids.first), [7, 8, 9]);
    await w.purge(two.id);
    expect(w.store.filesDir.listSync(), isEmpty);
  });

  test(
    'a big pack: one file at a time, «Стоп» leaves nothing behind',
    () async {
      final (_, v) = await newVault();
      final tmp = await tempDir();
      final world = await v.createNode(NodeType.folder, null, title: 'Мир');
      for (var i = 0; i < 3; i++) {
        final n = await v.createNode(NodeType.note, world.id, title: 'Бой $i');
        final clip = File('${tmp.path}/c$i.mp4')
          ..writeAsBytesSync(List.filled(1000 + i, i));
        await v.addFileAttachment(n, clip, kind: AttachmentKind.video);
      }
      final pack = File('${tmp.path}/w.$packExtension');
      await exportFolder(v, world, '1', pack, tmp, iterations: 1000);
      final info = await readPackInfo(pack, tmp);
      expect(info.files, 3);
      expect(info.bytes, greaterThan(3000));
      expect(info.largest, lessThan(info.bytes));

      final (_, w) = await newVault();
      List<String> blobs() => w.store.filesDir.existsSync()
          ? w.store.filesDir.listSync().map((e) => e.path).toList()
          : [];
      final before = blobs().length;
      final steps = <int>[];
      await expectLater(
        importFolder(
          w,
          pack,
          '1',
          null,
          tmp,
          progress: (n, all) => steps.add(n),
          stopped: () => steps.length > 2,
        ),
        throwsA(isA<PackStoppedException>()),
      );
      expect(w.all.where((n) => n.title.startsWith('Бой')), isEmpty);
      expect(blobs(), hasLength(before));
      expect(tmp.listSync().where((e) => e.path.contains('unpack_')), isEmpty);

      final all = <(int, int)>[];
      await importFolder(
        w,
        pack,
        '1',
        null,
        tmp,
        progress: (n, a) => all.add((n, a)),
      );
      expect(all.last, (3, 3));
      expect(w.all.where((n) => n.title.startsWith('Бой')), hasLength(3));
    },
  );
}
