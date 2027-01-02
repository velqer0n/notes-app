import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/ages.dart';
import 'package:notty/data/common_data.dart';
import 'package:notty/data/folder_pack.dart';
import 'package:notty/data/manga.dart';
import 'package:notty/data/manga_archive.dart';
import 'package:notty/data/media_library.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/pack_marks.dart';
import 'package:notty/data/phone_folder.dart';
import 'package:notty/data/vault.dart';
import 'package:notty/data/vault_store.dart';

import 'helpers.dart';
import 'manga_test.dart' show pages, zipOf;

Node _named(Vault v, String title) => v.all.firstWhere((n) => n.title == title);

void main() {
  setUp(() => packIterations = 1000);
  tearDown(() => packIterations = 150000);

  test('a folder out and in: what it gives, its password, all marks', () async {
    final (_, v) = await newVault();
    final tmp = await tempDir();
    final top = await v.createNode(NodeType.folder, null, title: 'Полка');
    await setGiven(v, top, {
      'author': ['kano'],
      'langs': ['Русский'],
    });
    final f = await v.createNode(NodeType.folder, top.id, title: 'Кит');
    await setGiven(v, f, {
      'tags': ['море'],
    });
    final shut = await v.createNode(NodeType.folder, f.id, title: 'Тайное');
    await v.setFolderPassword(shut.id, 'ключ');
    await setGiven(v, shut, {
      'author': ['tori'],
    });
    await v.createNode(NodeType.note, shut.id, title: 'Внутри');
    final n = await v.createNode(NodeType.note, f.id, title: 'Фото');
    final who = await v.createNode(NodeType.note, f.id, title: 'Кано');
    final a = await v.addFileAttachment(
      n,
      File('${tmp.path}/a.jpg')..writeAsBytesSync([1, 2, 3]),
      kind: AttachmentKind.image,
    );
    v.media
      ..favorites.add(a.id)
      ..who[a.id] = {who.id, 'only-a-name'}
      ..whoNames.addAll({who.id: 'Кано', 'only-a-name': 'Тори'})
      ..marks[a.id] = [5, 9]
      ..resume[a.id] = 7
      ..ages[a.id] = const AgeMark(Age.teen, AgeBy.own, sum: 's')
      ..ageNotes[n.id] = Age.adult
      ..albums.addAll([
        MediaAlbum(id: 'al', name: 'Лучшее', items: [MediaRef(n.id, a.id)]),
        MediaAlbum(
          id: 'no',
          name: 'Закрытый',
          items: [MediaRef(n.id, a.id)],
          lock: {'x': 1},
        ),
      ]);
    await v.saveMedia();

    // Closed, it would be missed: that is known beforehand.
    v.unlockedFolders.remove(shut.id);
    expect(packShut(v, f).map((n) => n.id), [shut.id]);
    await v.unlockFolder(shut.id, 'ключ');
    expect(packShut(v, f), isEmpty);

    final pack = File('${tmp.path}/a.$packExtension');
    await exportFolder(v, f, 'п', pack, tmp, marks: true);
    // The folder here is as it was.
    expect(givenBy(f).keys, ['tags']);

    final (_, w) = await newVault();
    final got = await importFolder(w, pack, 'п', null, tmp);
    expect(givenBy(got), {
      'author': ['kano'],
      'langs': ['Русский'],
      'tags': ['море'],
    });
    final inner = _named(w, 'Тайное');
    expect(inner.isLocked, isTrue);
    expect(givenBy(inner)['author'], ['tori']);
    expect(await w.unlockFolder(inner.id, 'ключ'), isTrue);
    expect(w.all.any((n) => n.title == 'Внутри'), isTrue);
    final m = w.media, n2 = _named(w, 'Фото');
    final b = n2.attachments.single.id;
    expect(m.favorites, {b});
    expect(m.who[b], {_named(w, 'Кано').id, 'only-a-name'});
    expect(m.whoNames['only-a-name'], 'Тори');
    expect(m.marks[b], [5, 9]);
    expect(m.resume[b], 7);
    expect((m.ages[b]!.age, m.ages[b]!.by), (Age.teen, AgeBy.own));
    expect(m.ageNotes[n2.id], Age.adult);
    expect(m.albums.map((a) => a.name), ['Лучшее']);
    expect(m.albums.single.items, [MediaRef(n2.id, b)]);

    // For somebody else: without them.
    await exportFolder(v, f, 'п', pack, tmp);
    final (_, x) = await newVault();
    await importFolder(x, pack, 'п', null, tmp);
    expect(x.media.favorites, isEmpty);
    expect(x.media.albums, isEmpty);
    expect(marksToSend(x, x.all), isNull);
  });

  test('a copy has what was read, kept searches and translations', () async {
    final (store, v) = await newVault();
    await v.createNode(NodeType.note, null, title: 'Запись');
    v.log
      ..read = {
        '2026-01-02': {'a': 60},
      }
      ..searches = ['кит'];
    await v.saveLog();
    await v.flush();
    final zip = File('${(await tempDir()).path}/c.zip');
    await store.exportBackup(zip);
    final other = VaultStore(Directory('${(await tempDir()).path}/v'));
    await other.importBackup(zip, 'master');
    final log = await other.readLog(v.cipher);
    expect(log['read'], {
      '2026-01-02': {'a': 60},
    });
    expect(log['searches'], ['кит']);
  });

  test('a comic put into a folder that gives an author gets it', () async {
    final (_, v) = await newVault();
    final root = await tempDir();
    for (var i = 1; i < 3; i++) {
      File('${root.path}/Кит $i.cbz')
          .writeAsBytesSync(zipOf(pages(3, seed: i)));
    }
    final f = await v.createNode(NodeType.folder, null, title: 'Папка');
    await setGiven(v, f, {
      'author': ['kano'],
      'kind': ['Комикс'],
    });
    // Put in by itself.
    await takeIn(v, (await scanFolder(root))!, f.id, await tempDir());
    final a = v.allNotes().single;
    expect((a.str('author'), a.str('kind')), ('kano', 'Комикс'));
    await v.purge(a.id);

    // Into a note opened there.
    final n = await v.createNode(
      NodeType.note,
      f.id,
      title: 'Мой',
      template: 'title',
    );
    await takeIn(v, (await scanFolder(root))!, f.id, await tempDir(), title: n);
    expect(chaptersOf(n), hasLength(2));
    expect((n.str('author'), n.str('kind')), ('kano', 'Комикс'));

    // Moved there, alone and within a folder; its own author stays.
    Future<Node> comic(String? at, String author) async {
      final c = await v.createNode(
        NodeType.note,
        at,
        title: 'К',
        template: 'title',
      );
      c.data.addAll({'kind': 'Манга', if (author.isNotEmpty) 'author': author});
      await v.save(c);
      return c;
    }

    final sub = await v.createNode(NodeType.folder, null, title: 'Под');
    final one = await comic(null, ''), two = await comic(sub.id, '');
    final own = await comic(null, 'tori');
    final plain = await v.createNode(NodeType.note, null, title: 'Запись');
    final ids = [one.id, sub.id, own.id, plain.id];
    final saved = v.remember(ids);
    await v.move(ids, f.id);
    expect(await giveMoved(v, ids, saved), 2);
    expect([one, two, own, plain].map((n) => n.str('author')), [
      'kano',
      'kano',
      'tori',
      '',
    ]);
    await v.putBack(saved);
    expect(v.get(one.id)!.str('author'), '');
    expect(v.get(two.id)!.str('author'), '');
    expect(v.get(one.id)!.parentId, isNull);
  });

  test('chapters kept in a file know whose they are', () async {
    final (_, v) = await newVault();
    final root = await tempDir();
    File('${root.path}/Кит 1.cbz').writeAsBytesSync(zipOf(pages(3)));
    await takeIn(v, (await scanFolder(root))!, null, await tempDir());
    final n = v.allNotes().single;
    n.data.addAll({'author': 'kano', 'notes': 'моё'});
    n.tags = ['море'];
    await v.save(n);
    for (final pw in ['тайна', '']) {
      final files = await archiveChapters(
        v,
        n,
        {for (final c in chaptersOf(n)) c.id},
        await tempDir(),
        await tempDir(),
        password: pw,
      );
      final (_, w) = await newVault();
      final r = await takeBack(
        w,
        (await readArchive(files.single.$1))!,
        await tempDir(),
        password: pw,
      );
      expect(chaptersOf(r.title), hasLength(1));
      expect(r.title.str('author'), 'kano');
      expect(r.title.tags, ['море']);
      // What is open to anyone does not tell the user's own words.
      expect(r.title.str('notes'), pw.isEmpty ? '' : 'моё');
    }
  });
}
