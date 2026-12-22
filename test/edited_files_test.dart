import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/folder_pack.dart';
import 'package:notty/data/media_library.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/vault.dart';
import 'package:notty/data/vault_store.dart';

import 'helpers.dart';

void main() {
  late Directory tmp;
  setUp(() async => tmp = await tempDir());

  Future<File> file(String text) =>
      File('${tmp.path}/f${text.hashCode}').writeAsString(text);
  Future<String> read(Vault v, String id) async =>
      String.fromCharCodes(await v.readAttachment(id));
  bool there(Vault v, String id) => v.store.attachmentFile(id).existsSync();

  /// Two notes that show the same photo.
  Future<(VaultStore, Vault, Node, Node, Attachment)> two() async {
    final (s, v) = await newVault();
    final a = await v.createNode(NodeType.note, null, title: 'А');
    final b = await v.createNode(NodeType.note, null, title: 'Б');
    final p = await v.addFileAttachment(
      a,
      await file('old'),
      kind: AttachmentKind.image,
      name: 'Фото.jpg',
    );
    final second = await v.addFileAttachment(
      a,
      await file('second'),
      kind: AttachmentKind.image,
    );
    a.gallery = [p.id, second.id];
    a.sections = [
      Section(title: 'Кадр', text: '', images: [p.id]),
    ];
    await v.save(a);
    await v.shareAttachmentTo(b, p);
    return (s, v, a, b, p);
  }

  test('a new file stands next to the old one', () async {
    final (_, v, a, _, p) = await two();
    final n = await v.addEdited(a, p, await file('new'), 'Фото (2)');
    expect(a.gallery.take(2), [p.id, n.id]);
    expect(await read(v, p.id), 'old');
    expect(await read(v, n.id), 'new');
  });

  test('replaced everywhere, and the original comes back', () async {
    final (s, v, a, b, p) = await two();
    final n = await v.replaceEdited(a, p, await file('new'), name: 'Фото.webp');
    expect(n.id, p.id);
    expect(a.gallery.first, p.id);
    expect(await read(v, p.id), 'new');
    expect(b.attachments.single.orig, n.orig);
    await v.writeEdit(p.id, {'x': 1});
    // Edited again: the first original stays.
    final m = await v.replaceEdited(a, n, await file('newer'), name: 'Ф.webp');
    expect(m.orig, n.orig);

    // It outlives closing the app.
    await v.flush();
    final v2 = await reopen(s);
    final a2 = v2.get(a.id)!;
    expect(await v2.readEdit(p.id), {'x': 1});
    final was = (await v2.revertEdited(a2.attachments.first))!;
    expect(was.name, 'Фото.jpg');
    expect(was.edited, isFalse);
    expect(await read(v2, p.id), 'old');
    expect(v2.get(b.id)!.attachments.single.edited, isFalse);
    expect(there(v2, m.orig!), isFalse);
    expect(await v2.readEdit(p.id), isNull);
  });

  test('only here: the other note keeps the old one', () async {
    final (_, v, a, b, p) = await two();
    v.media.favorites.add(p.id);
    v.media.albums.add(
      MediaAlbum(id: 'al', name: 'Мои', items: [MediaRef(a.id, p.id)]),
    );
    final n = await v.replaceEdited(
      a,
      p,
      await file('new'),
      name: 'Фото',
      everywhere: false,
    );
    expect(n.id, isNot(p.id));
    expect(a.gallery.first, n.id);
    expect(a.sections.first.images, [n.id]);
    expect(v.media.albums.single.items.single.att, n.id);
    expect(v.media.favorites, contains(n.id));
    expect(b.attachments.single.id, p.id);
    expect(await read(v, p.id), 'old');
    expect(await read(v, n.id), 'new');

    // The other note lets go of it: the original is still wanted here.
    await v.removeAttachment(b, p.id);
    expect(there(v, p.id), isTrue);
    await v.revertEdited(n);
    expect(await read(v, a.gallery.first), 'old');
  });

  test('only here and back while the other note has it: one file', () async {
    final (_, v, a, b, p) = await two();
    final n = await v.replaceEdited(
      a,
      p,
      await file('new'),
      name: 'Фото',
      everywhere: false,
    );
    await v.revertEdited(n);
    expect(a.gallery.first, p.id);
    expect(b.attachments.single.id, p.id);
    expect(there(v, n.id), isFalse);
  });

  test('the original into the trash, and out of it again', () async {
    final (_, v, a, _, p) = await two();
    final n = await v.replaceEdited(
      a,
      p,
      await file('new'),
      name: 'Фото',
      keep: false,
    );
    expect(n.orig, isNull);
    final t = v.media.trash.single;
    expect(await read(v, t.attachment.id), 'old');
    await v.restoreMedia(t);
    expect(a.gallery.take(2), [t.attachment.id, p.id]);
    expect(await read(v, p.id), 'new');
  });

  test('nothing is left behind when the photo is deleted', () async {
    final (_, v, a, b, p) = await two();
    final n = await v.replaceEdited(a, p, await file('new'), name: 'Фото');
    await v.writeEdit(p.id, {'x': 1});
    final pic = v.editPictureId(p.id);
    await v.storePlainAttachment(await file('sticker'), pic);
    await v.trashAttachment(a, p.id);
    await v.trashAttachment(b, p.id);
    expect(there(v, n.orig!), isTrue);
    await v.purgeMedia([...v.media.trash]);
    for (final id in [p.id, n.orig!, pic, 'edit_${p.id}']) {
      expect(there(v, id), isFalse, reason: id);
    }
  });

  group('a newer pack', () {
    Future<File> pack(String text, {String extra = ''}) async {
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
      final n = await v.createNode(
        NodeType.note,
        root.id,
        title: 'Ренджи',
        template: 'character',
      );
      n.data.addAll({'lid': 'ch:renji', 'sourceId': t.id, 'text': text});
      final ids = <String>[];
      for (final x in ['one', 'two', if (extra.isNotEmpty) extra]) {
        ids.add(
          (await v.addFileAttachment(
            n,
            await file(x),
            kind: AttachmentKind.image,
            name: '$x.jpg',
          )).id,
        );
      }
      n.gallery = ids;
      n.sections = [
        Section(title: 'Кадр', text: '', images: [ids.first]),
      ];
      await v.save(n);
      final out = File('${tmp.path}/p${text.hashCode}.notty');
      await exportFolder(v, root, '1', out, tmp, iterations: 1000);
      return out;
    }

    for (final keep in [true, false]) {
      test('leaves an edited photo alone (original kept: $keep)', () async {
        final (_, v) = await newVault();
        await importFolder(v, await pack('Было'), '1', null, tmp);
        Node renji() => v.all.firstWhere((n) => n.title == 'Ренджи');
        final a = renji().attachments.first;
        await v.replaceEdited(
          renji(),
          a,
          await file('mine'),
          name: 'one.webp',
          keep: keep,
        );
        await importFolder(
          v,
          await pack('Стало', extra: 'three'),
          '1',
          null,
          tmp,
        );
        final n = renji();
        expect(n.data['text'], 'Стало');
        expect(n.gallery, hasLength(3));
        expect(
          [for (final id in n.gallery) await read(v, id)],
          ['mine', 'two', 'three'],
        );
        expect(await read(v, n.sections.first.images.first), 'mine');
        expect(n.attachments, hasLength(3));
      });
    }
  });
}
