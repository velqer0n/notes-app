import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/media_library.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/vault.dart';

import 'helpers.dart';

Future<Attachment> _photo(Vault v, Node n, String name) async {
  final f = File('${(await tempDir()).path}/$name.jpg')
    ..writeAsBytesSync([1, 2, 3]);
  final a = await v.addFileAttachment(n, f, kind: AttachmentKind.image);
  n.gallery = [...n.gallery, a.id];
  await v.save(n);
  return a;
}

void main() {
  test(
    'a deleted photo waits in the trash and goes back to its place',
    () async {
      final (store, v) = await newVault();
      final n = await v.createNode(NodeType.note, null, title: 'Бой');
      final a = await _photo(v, n, 'a');
      final b = await _photo(v, n, 'b');
      final c = await _photo(v, n, 'c');

      await v.trashAttachment(n, b.id);
      await v.flush();
      expect(n.gallery, [a.id, c.id]);
      // The file is kept for «Восстановить».
      expect(store.attachmentFile(b.id).existsSync(), isTrue);
      expect(v.media.trash.single.nodeId, n.id);

      // Kept after a restart too.
      final v2 = await reopen(store);
      final n2 = v2.get(n.id)!;
      expect((await v2.restoreMedia(v2.media.trash.single)).id, isNotEmpty);
      expect(n2.gallery, [a.id, b.id, c.id]);
      expect(v2.media.trash, isEmpty);
    },
  );

  test(
    'emptying the trash deletes the file and drops it from albums',
    () async {
      final (store, v) = await newVault();
      final n = await v.createNode(NodeType.note, null);
      final a = await _photo(v, n, 'a');
      final al = await v.createAlbum('Банкаи', items: [MediaRef(n.id, a.id)]);
      await v.toggleFavorite(a.id);
      await v.trashAttachment(n, a.id);
      await v.purgeMedia(v.media.trash.toList());
      await v.flush();
      expect(store.attachmentFile(a.id).existsSync(), isFalse);
      expect(al.items, isEmpty);
      expect(v.media.favorites, isEmpty);
    },
  );

  test('old trash runs out with the note trash days', () async {
    var now = DateTime(2026, 1, 1);
    final (store, v) = await newVault(clock: () => now);
    final n = await v.createNode(NodeType.note, null);
    final a = await _photo(v, n, 'a');
    await v.trashAttachment(n, a.id);
    now = now.add(Duration(days: v.settings.trashDays + 1));
    await v.purgeExpiredTrash();
    await v.flush();
    expect(v.media.trash, isEmpty);
    expect(store.attachmentFile(a.id).existsSync(), isFalse);
  });

  test('albums point at files: no copy, own order, kept encrypted', () async {
    final (store, v) = await newVault();
    final n = await v.createNode(NodeType.note, null, title: 'Ичиго');
    final a = await _photo(v, n, 'a');
    final b = await _photo(v, n, 'b');
    final al = await v.createAlbum('Любимое');
    expect(
      await v.addToAlbum(al, [MediaRef(n.id, b.id), MediaRef(n.id, a.id)]),
      2,
    );
    // Already there: not added twice.
    expect(await v.addToAlbum(al, [MediaRef(n.id, a.id)]), 0);
    await v.flush();
    // Nothing new on disk but the list, and the note's order is its own.
    expect(store.filesDir.listSync().length, 2);
    expect(n.gallery, [a.id, b.id]);
    expect(
      String.fromCharCodes(store.mediaFile.readAsBytesSync()),
      isNot(contains('Любимое')),
    );

    final v2 = await reopen(store);
    final al2 = v2.media.albums.single;
    expect(al2.name, 'Любимое');
    expect([for (final r in al2.items) r.att], [b.id, a.id]);
    expect(v2.resolveMedia(al2.items.first)!.$2.id, b.id);
  });

  test('a hidden album keeps its photos out until opened', () async {
    final (_, v) = await newVault();
    final n = await v.createNode(NodeType.note, null);
    final a = await _photo(v, n, 'a');
    final al = await v.createAlbum('Секрет', items: [MediaRef(n.id, a.id)]);
    await v.setAlbumPassword(al, '1234');
    v.relockFolders();
    expect(v.hiddenMedia, {a.id});
    expect(await v.unlockAlbum(al, 'nope'), isFalse);
    expect(await v.unlockAlbum(al, '1234'), isTrue);
    expect(v.hiddenMedia, isEmpty);
  });

  test('deleting a note for good takes its trashed media with it', () async {
    final (store, v) = await newVault();
    final n = await v.createNode(NodeType.note, null);
    final a = await _photo(v, n, 'a');
    await v.trashAttachment(n, a.id);
    await v.purge(n.id);
    await v.flush();
    expect(v.media.trash, isEmpty);
    expect(store.attachmentFile(a.id).existsSync(), isFalse);
  });

  test(
    'a photo of a note in the trash comes back into «Восстановленное»',
    () async {
      final (_, v) = await newVault();
      final n = await v.createNode(NodeType.note, null, title: 'Бой');
      final a = await _photo(v, n, 'a');
      final al = await v.createAlbum('Банкаи', items: [MediaRef(n.id, a.id)]);
      await v.trashAttachment(n, a.id);
      await v.trash(n.id);
      final to = await v.restoreMedia(v.media.trash.single);
      expect(to.title, Vault.restoredTitle);
      expect(to.gallery, [a.id]);
      // The album still shows it.
      expect(v.resolveMedia(al.items.single)?.$2.id, a.id);
      // A second one goes to the same note.
      final m = await v.createNode(NodeType.note, null);
      final b = await _photo(v, m, 'b');
      await v.trashAttachment(m, b.id);
      await v.trash(m.id);
      expect((await v.restoreMedia(v.media.trash.single)).id, to.id);
    },
  );

  test(
    'a pack put in again: albums and hearts move to its new files',
    () async {
      final (store, v) = await newVault();
      Future<(Node, Attachment)> pack() async {
        final n = await v.createNode(NodeType.note, null, title: 'Ичиго');
        final a = await _photo(v, n, 'x');
        a.name = 'Серия 8 · 05:55';
        await v.save(n);
        // Another photo of that name in another note is not it.
        final m = await v.createNode(NodeType.note, null, title: 'Ренджи');
        final b = await _photo(v, m, 'y');
        b.name = 'Серия 8 · 05:55';
        await v.save(m);
        return (n, a);
      }

      final (n, a) = await pack();
      final al = await v.createAlbum('Банкаи', items: [MediaRef(n.id, a.id)]);
      await v.toggleFavorite(a.id);
      v.media.marks[a.id] = [40000];
      await v.saveMedia();
      // The old pack deleted, the new one put in.
      for (final x in v.all.where((x) => !x.isFolder).toList()) {
        await v.purge(x.id);
      }
      final (n2, a2) = await pack();
      await v.flush();
      final v2 = await reopen(store);
      final al2 = v2.media.album(al.id)!;
      expect(al2.items.single, MediaRef(n2.id, a2.id));
      expect(v2.media.favorites, {a2.id});
      expect(v2.media.marks[a2.id], [40000]);
    },
  );
}
