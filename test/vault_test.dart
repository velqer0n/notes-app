import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notty/core/crypto.dart';
import 'package:notty/data/media_library.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/templates.dart';
import 'package:notty/data/vault.dart';
import 'package:notty/data/vault_store.dart';

import 'helpers.dart';

void main() {
  group('VaultStore', () {
    test('create, unlock, wrong password', () async {
      final (store, _) = await newVault();
      expect(await store.exists(), isTrue);
      expect(await store.unlock('master'), hasLength(32));
      await expectLater(
        () => store.unlock('nope'),
        throwsA(isA<WrongPasswordException>()),
      );
      await expectLater(
        () => store.create('x', iterations: testIterations),
        throwsStateError,
      );
    });

    test('change password keeps data', () async {
      final (store, v) = await newVault();
      final n = await v.createNode(NodeType.note, null, title: 'Почта');
      n.text = 'секрет';
      await v.save(n);
      await v.flush();
      await store.changePassword('master', 'new pass');
      await expectLater(
        () => store.unlock('master'),
        throwsA(isA<WrongPasswordException>()),
      );
      final v2 = await reopen(store, password: 'new pass');
      expect(v2.get(n.id)!.text, 'секрет');
    });

    test('nothing is stored in plain text', () async {
      final (store, v) = await newVault();
      final n = await v.createNode(
        NodeType.account,
        null,
        title: 'SuperSiteName',
      );
      n.data['password'] = 'hunter2hunter2';
      await v.save(n);
      final f = File('${Directory.systemTemp.path}/att_plain.txt')
        ..writeAsStringSync('PLAINTEXT-ATTACHMENT-CONTENT');
      await v.addFileAttachment(n, f, kind: AttachmentKind.file);
      await v.flush();
      await for (final e in store.root.list(recursive: true)) {
        if (e is! File || e.path.endsWith('settings.json')) continue;
        final s = String.fromCharCodes(e.readAsBytesSync());
        expect(s.contains('SuperSiteName'), isFalse, reason: e.path);
        expect(s.contains('hunter2'), isFalse, reason: e.path);
        expect(s.contains('PLAINTEXT-ATTACHMENT'), isFalse, reason: e.path);
      }
    });

    test('a damaged note does not break the rest', () async {
      final (store, v) = await newVault();
      final a = await v.createNode(NodeType.note, null, title: 'A');
      await v.createNode(NodeType.note, null, title: 'B');
      await v.flush();
      File('${store.nodesDir.path}/${a.id}.bin').writeAsBytesSync([1, 2, 3, 4]);
      final v2 = await reopen(store);
      expect(v2.count, 1);
      expect(v2.broken, hasLength(1));
    });
  });

  group('tree', () {
    test('create, persist and reload nested folders', () async {
      final (store, v) = await newVault();
      final games = await v.createFolder(
        null,
        'Games',
        color: 0xFFFF0000,
        emblem: 'gem',
      );
      final rpg = await v.createFolder(games.id, 'RPG');
      final note = await v.createNode(NodeType.note, rpg.id, title: 'Divinity');
      await v.flush();
      final v2 = await reopen(store);
      expect(v2.get(note.id)!.parentId, rpg.id);
      expect(v2.path(note.id).map((n) => n.title), [
        'Games',
        'RPG',
        'Divinity',
      ]);
      expect(v2.get(games.id)!.color, 0xFFFF0000);
      expect(v2.get(games.id)!.emblem, 'gem');
    });

    test('cannot create inside a note or missing folder', () async {
      final (_, v) = await newVault();
      final n = await v.createNode(NodeType.note, null);
      await expectLater(
        () => v.createNode(NodeType.note, n.id),
        throwsA(isA<VaultException>()),
      );
      await expectLater(
        () => v.createFolder('missing', 'x'),
        throwsA(isA<VaultException>()),
      );
    });

    test('move, and no moving a folder into itself', () async {
      final (_, v) = await newVault();
      final a = await v.createFolder(null, 'A');
      final b = await v.createFolder(a.id, 'B');
      final n = await v.createNode(NodeType.note, null, title: 'n');
      await v.move([n.id], b.id);
      expect(v.get(n.id)!.parentId, b.id);
      expect(v.canMove(a.id, b.id), isFalse);
      expect(v.canMove(a.id, a.id), isFalse);
      await expectLater(
        () => v.move([a.id], b.id),
        throwsA(isA<VaultException>()),
      );
      await v.move([b.id], null);
      expect(v.children(null).map((x) => x.title), containsAll(['A', 'B']));
    });

    test('duplicate copies subtree and attachments', () async {
      final (store, v) = await newVault();
      final f = await v.createFolder(null, 'Аниме');
      final n = await v.createNode(NodeType.note, f.id, title: 'Наруто');
      final file = File('${(await tempDir()).path}/pic.jpg')
        ..writeAsBytesSync([9, 8, 7]);
      final att = await v.addFileAttachment(
        n,
        file,
        kind: AttachmentKind.image,
      );
      final copy = await v.duplicate(f.id);
      expect(copy.title, 'Аниме (копия)');
      final kids = v.children(copy.id);
      expect(kids.single.title, 'Наруто');
      final newAtt = kids.single.attachments.single;
      // The file stands once, shown by both notes.
      expect(newAtt.id, att.id);
      expect(await v.readAttachment(newAtt.id), [9, 8, 7]);
      // Deleting the original must not break the copy.
      await v.purge(f.id);
      expect(await v.readAttachment(newAtt.id), [9, 8, 7]);
      // With the copy gone too, nothing needs the file.
      await v.purge(copy.id);
      await v.flush();
      expect(store.attachmentFile(att.id).existsSync(), isFalse);
    });
  });

  group('sorting', () {
    test('pinned, then favourites, then folders, natural names', () async {
      final (_, v) = await newVault();
      await v.createNode(NodeType.note, null, title: 'a note');
      await v.createFolder(null, 'Hobby');
      await v.createFolder(null, '1 Games');
      await v.createFolder(null, '10 Later');
      await v.createFolder(null, '2 Self');
      final z = await v.createNode(NodeType.note, null, title: 'z pinned');
      await v.togglePin(z.id);
      final y = await v.createNode(NodeType.note, null, title: 'y starred');
      await v.toggleStar(y.id);
      final x = await v.createNode(NodeType.note, null, title: 'x starred');
      await v.toggleStar(x.id);
      expect(v.children(null).map((n) => n.title), [
        'z pinned',
        'x starred',
        'y starred',
        '1 Games',
        '2 Self',
        '10 Later',
        'Hobby',
        'a note',
      ]);
    });

    test('descending flips only names, folders stay first', () async {
      final (_, v) = await newVault();
      await v.createNode(NodeType.note, null, title: 'b');
      await v.createNode(NodeType.note, null, title: 'a');
      await v.createFolder(null, 'F');
      await v.setSort(null, const SortSpec(SortMode.name, descending: true));
      expect(v.children(null).map((n) => n.title), ['F', 'b', 'a']);
    });

    test('by created / updated with a controllable clock', () async {
      var now = DateTime(2026, 1, 1);
      final (store, v) = await newVault(clock: () => now);
      final first = await v.createNode(NodeType.note, null, title: 'first');
      now = now.add(const Duration(minutes: 1));
      final second = await v.createNode(NodeType.note, null, title: 'second');
      now = now.add(const Duration(minutes: 1));
      first.text = 'edited';
      await v.save(first);
      await v.setSort(null, const SortSpec(SortMode.created));
      expect(v.children(null).map((n) => n.id), [first.id, second.id]);
      await v.setSort(null, const SortSpec(SortMode.updated, descending: true));
      expect(v.children(null).map((n) => n.id), [first.id, second.id]);
      await v.setSort(null, const SortSpec(SortMode.updated));
      expect(v.children(null).map((n) => n.id), [second.id, first.id]);
      // per-folder sort is stored and survives restart
      final f = await v.createFolder(null, 'F');
      await v.setSort(f.id, const SortSpec(SortMode.created, descending: true));
      await v.flush();
      final v2 = await reopen(store);
      expect(
        v2.sortFor(f.id),
        const SortSpec(SortMode.created, descending: true),
      );
      expect(v2.sortFor(null), const SortSpec(SortMode.updated));
    });

    test('by type groups accounts, people, lists, notes', () async {
      final (_, v) = await newVault();
      await v.createNode(NodeType.note, null, title: 'a');
      await v.createNode(NodeType.person, null, title: 'b');
      await v.createNode(NodeType.account, null, title: 'c');
      await v.createNode(NodeType.checklist, null, title: 'd');
      await v.setSort(null, const SortSpec(SortMode.type));
      expect(v.children(null).map((n) => n.type), [
        NodeType.account,
        NodeType.person,
        NodeType.checklist,
        NodeType.note,
      ]);
    });
  });

  group('trash', () {
    test('trash hides subtree, restore brings it back', () async {
      final (_, v) = await newVault();
      final f = await v.createFolder(null, 'F');
      final n = await v.createNode(NodeType.note, f.id, title: 'inside');
      await v.trash(f.id);
      expect(v.children(null), isEmpty);
      expect(v.allNotes(), isEmpty);
      expect(v.search('inside'), isEmpty);
      expect(v.trashed().single.id, f.id);
      await v.restore(f.id);
      expect(v.allNotes().single.id, n.id);
    });

    test('restore goes to root when parent is gone', () async {
      final (_, v) = await newVault();
      final f = await v.createFolder(null, 'F');
      final n = await v.createNode(NodeType.note, f.id);
      await v.trash(n.id);
      await v.trash(f.id);
      await v.restore(n.id);
      expect(v.get(n.id)!.parentId, isNull);
    });

    test('purge removes files from disk', () async {
      final (store, v) = await newVault();
      final f = await v.createFolder(null, 'F');
      final n = await v.createNode(NodeType.note, f.id);
      final file = File('${(await tempDir()).path}/a.bin')
        ..writeAsBytesSync([1]);
      final a = await v.addFileAttachment(n, file, kind: AttachmentKind.file);
      await v.trash(f.id);
      await v.emptyTrash();
      await v.flush();
      expect(v.count, 0);
      expect(store.attachmentFile(a.id).existsSync(), isFalse);
      expect(store.nodesDir.listSync(), isEmpty);
    });

    test('items older than 30 days are purged on open', () async {
      var now = DateTime(2026, 1, 1);
      final (store, v) = await newVault(clock: () => now);
      final old = await v.createNode(NodeType.note, null);
      await v.trash(old.id);
      now = DateTime(2026, 1, 25);
      final recent = await v.createNode(NodeType.note, null);
      await v.trash(recent.id);
      await v.flush();
      final key = await store.unlock('master');
      final v2 = await Vault.open(
        store,
        key,
        clock: () => DateTime(2026, 2, 5),
      );
      expect(v2.get(old.id), isNull);
      expect(v2.get(recent.id), isNotNull);
    });
  });

  group('search', () {
    test('words anywhere, case and ё insensitive, title hits first', () async {
      final (_, v) = await newVault();
      final a = await v.createNode(NodeType.note, null, title: 'Рецепт');
      a.text = 'Ёлка и Аниме';
      await v.save(a);
      final b = await v.createNode(NodeType.note, null, title: 'Аниме список');
      expect(v.search('аниме').map((n) => n.id), [b.id, a.id]);
      expect(v.search('елка аниме').single.id, a.id);
      expect(v.search('елка нет'), isEmpty);
      expect(v.search('   '), isEmpty);
    });

    test('accounts: login found, password never', () async {
      final (_, v) = await newVault();
      final acc = await v.createNode(NodeType.account, null, title: 'Mail.ru');
      acc.data['login'] = 'zh.user';
      acc.data['password'] = 'TopSecret99';
      acc.extraFields = [
        ExtraField(label: 'PIN', value: '4321', secret: true),
        ExtraField(label: 'Кодовое слово', value: 'котик'),
      ];
      await v.save(acc);
      expect(v.search('zh.user'), hasLength(1));
      expect(v.search('TopSecret'), isEmpty);
      expect(v.search('4321'), isEmpty);
      expect(v.search('котик'), hasLength(1));
    });

    test('people: timeline entries are searchable', () async {
      final (_, v) = await newVault();
      final p = await v.createNode(NodeType.person, null, title: 'Асхат');
      p.entries = [TimelineEntry(date: DateTime(2026), text: 'одолжил 5000')];
      await v.save(p);
      expect(v.search('одолжил').single.id, p.id);
    });

    test('locked folders hide their contents until unlocked', () async {
      final (_, v) = await newVault();
      final f = await v.createFolder(null, 'Money', password: '1111');
      final sub = await v.createFolder(f.id, 'Cards');
      await v.createNode(NodeType.note, sub.id, title: 'visa');
      v.relockFolders();
      expect(v.needsUnlock(f), isTrue);
      expect(v.search('visa'), isEmpty);
      expect(v.allNotes(), isEmpty);
      expect(
        v.search('money'),
        hasLength(1),
        reason: 'the folder itself is visible',
      );
      expect(await v.unlockFolder(f.id, '0000'), isFalse);
      expect(await v.unlockFolder(f.id, '1111'), isTrue);
      expect(v.search('visa'), hasLength(1));
      await v.setFolderPassword(f.id, null);
      v.relockFolders();
      expect(v.search('visa'), hasLength(1));
    });
  });

  group('attachments and links', () {
    test('file round trip, remove deletes blob', () async {
      final (store, v) = await newVault();
      final n = await v.createNode(NodeType.note, null);
      final src = File('${(await tempDir()).path}/voice.m4a')
        ..writeAsBytesSync([1, 2, 3]);
      final a = await v.addFileAttachment(n, src, kind: AttachmentKind.audio);
      expect(a.name, 'voice.m4a');
      expect(a.size, 3);
      final out = File('${(await tempDir()).path}/out.m4a');
      await v.exportAttachment(a.id, out);
      expect(out.readAsBytesSync(), [1, 2, 3]);
      await v.removeAttachment(n, a.id);
      await v.flush();
      expect(store.attachmentFile(a.id).existsSync(), isFalse);
      expect(n.attachments, isEmpty);
    });

    test('links get a scheme, note links point to targets', () async {
      final (_, v) = await newVault();
      final n = await v.createNode(NodeType.note, null);
      final t = await v.createNode(NodeType.note, null, title: 'Target');
      final l = await v.addLink(n, 'example.com');
      expect(l.url, 'https://example.com');
      expect((await v.addLink(n, 'geo:43.2,76.9')).url, 'geo:43.2,76.9');
      final nl = await v.addNoteLink(n, t);
      expect(nl.targetId, t.id);
      expect(nl.name, 'Target');
    });
  });

  test('upcoming birthdays wrap around new year', () async {
    final (_, v) = await newVault(clock: () => DateTime(2026, 12, 20));
    final a = await v.createNode(NodeType.person, null, title: 'A');
    a.data['birthday'] = '1990-01-05';
    final b = await v.createNode(NodeType.person, null, title: 'B');
    b.data['birthday'] = '1995-12-25';
    final c = await v.createNode(NodeType.person, null, title: 'C');
    c.data['birthday'] = '1995-06-01';
    await v.save(a);
    await v.save(b);
    await v.save(c);
    final up = v.upcomingBirthdays();
    expect(up.map((e) => e.$1.title), ['B', 'A']);
    expect(up.first.$2, DateTime(2026, 12, 25));
    expect(up.last.$2, DateTime(2027, 1, 5));
  });

  group('backup', () {
    test('export then import into another vault', () async {
      final (store, v) = await newVault();
      final n = await v.createNode(NodeType.note, null, title: 'Важное');
      final src = File('${(await tempDir()).path}/p.jpg')
        ..writeAsBytesSync([5, 5, 5]);
      final a = await v.addFileAttachment(n, src, kind: AttachmentKind.image);
      await v.toggleFavorite(a.id);
      await v.createAlbum('Банкаи', items: [MediaRef(n.id, a.id)]);
      await v.flush();
      final zip = File('${(await tempDir()).path}/backup.zip');
      await store.exportBackup(zip);

      final (other, ov) = await newVault();
      await ov.createNode(NodeType.note, null, title: 'will be replaced');
      await ov.flush();
      await expectLater(
        () => other.importBackup(zip, 'wrong'),
        throwsA(isA<WrongPasswordException>()),
      );
      // a failed import keeps the existing data
      expect((await reopen(other)).allNotes().single.title, 'will be replaced');

      await other.importBackup(zip, 'master');
      final restored = await reopen(other);
      expect(restored.allNotes().single.title, 'Важное');
      expect(await restored.readAttachment(a.id), [5, 5, 5]);
      // Albums and favourites come back too.
      expect(restored.media.favorites, {a.id});
      expect(restored.media.albums.single.name, 'Банкаи');
    });

    test('random zip is rejected', () async {
      final (store, _) = await newVault();
      final dir = await tempDir();
      final junkStore = VaultStore(Directory('${dir.path}/junk'));
      await junkStore.root.create();
      File('${junkStore.root.path}/x.txt').writeAsStringSync('hi');
      final zip = File('${dir.path}/junk.zip');
      await junkStore.exportBackup(zip); // empty zip
      await expectLater(
        () => store.importBackup(zip, 'master'),
        throwsA(isA<CorruptDataException>()),
      );
      expect(await store.exists(), isTrue);
    });
  });

  group('links between notes', () {
    test('characters, backlinks and a top for a novel', () async {
      final (store, v) = await newVault();
      final novel = await v.createNode(
        NodeType.note,
        null,
        title: 'Реинкарнация безработного',
        template: 'title',
      );
      final sylphy = await v.createNode(
        NodeType.note,
        null,
        title: 'Сильфиетта',
        template: 'character',
      );
      expect(sylphy.sections.map((s) => s.title), [
        'История',
        'Характер',
        'Способности',
        'Внешность',
      ]);
      sylphy.data['sourceId'] = novel.id;
      sylphy.data['rating'] = 9;
      await v.save(sylphy);
      final rudy = await v.createNode(
        NodeType.note,
        null,
        title: 'Рудеус',
        template: 'character',
      );
      rudy.data['sourceId'] = novel.id;
      rudy.data['rating'] = 10;
      await v.save(rudy);
      final other = await v.createNode(
        NodeType.note,
        null,
        title: 'Леви',
        template: 'character',
      );

      expect(v.charactersOf(novel.id).map((n) => n.title), [
        'Рудеус',
        'Сильфиетта',
      ]);
      expect(v.backlinks(novel.id).map((n) => n.id).toSet(), {
        sylphy.id,
        rudy.id,
      });
      expect(v.backlinks(other.id), isEmpty);

      final top = await v.createNode(
        NodeType.note,
        null,
        title: 'Топ по силе',
        template: 'top',
      );
      top.data['ranking'] = [
        RankEntry(text: 'Рудеус', targetId: rudy.id).toJson(),
      ];
      await v.save(top);
      expect(v.backlinks(rudy.id).single.id, top.id);

      // the link field is offered as a filter, by title id
      final f = facets(v.children(null));
      final linkField = f.keys.firstWhere((k) => k.kind == FieldKind.link);
      expect(f[linkField], {novel.id: 2});
      expect(
        v
            .children(null)
            .where(FieldFilter('sourceId', 'Откуда', novel.id).matches),
        hasLength(2),
      );

      // trashed notes do not show up as links
      await v.trash(sylphy.id);
      expect(v.charactersOf(novel.id).single.id, rudy.id);

      await v.flush();
      final v2 = await reopen(store);
      expect(v2.charactersOf(novel.id).single.title, 'Рудеус');
    });

    test('sections are searchable; section photos are cleaned up', () async {
      final (store, v) = await newVault();
      final n = await v.createNode(
        NodeType.note,
        null,
        title: 'Сильфиетта',
        template: 'character',
      );
      final img = File('${(await tempDir()).path}/s.jpg')
        ..writeAsBytesSync([1, 2]);
      final a = await v.addFileAttachment(n, img, kind: AttachmentKind.image);
      final secs = n.sections;
      secs[2].text = 'Безмолвная магия ветра';
      secs[2].images.add(a.id);
      n.sections = secs;
      await v.save(n);
      expect(v.search('безмолвная').single.id, n.id);
      expect(v.search('способности').single.id, n.id);

      final copy = await v.duplicate(n.id);
      final copied = copy.sections[2].images.single;
      expect(copied, a.id);
      expect(copy.attachments.map((x) => x.id), contains(copied));

      await v.removeAttachment(n, a.id);
      expect(n.sections[2].images, isEmpty);
      expect(await v.readAttachment(copied), [1, 2]);
      await v.removeAttachment(copy, copied);
      await v.flush();
      expect(store.attachmentFile(a.id).existsSync(), isFalse);
    });

    test('old character fields become sections', () {
      final n = Node(
        id: 'x',
        type: NodeType.note,
        data: {
          'template': 'character',
          'source': 'Атака титанов',
          'abilities': 'УПМ',
          'personality': 'Холодный',
          'appearance': '',
        },
      );
      expect(migrateLegacy(n), isTrue);
      expect(n.sections.map((s) => '${s.title}:${s.text}'), [
        'Откуда:Атака титанов',
        'Характер:Холодный',
        'Способности:УПМ',
      ]);
      expect(n.data.containsKey('abilities'), isFalse);
      expect(migrateLegacy(n), isFalse);
    });
  });
}
