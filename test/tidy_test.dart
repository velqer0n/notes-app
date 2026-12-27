import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/day_log.dart';
import 'package:notty/data/manga.dart';
import 'package:notty/data/manga_split.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/phone_folder.dart';
import 'package:notty/data/tidy.dart';
import 'package:notty/data/vault.dart';

import 'fakes.dart';
import 'helpers.dart';

Future<Node> _note(Vault v, String t, [String? parent, String? template]) =>
    v.createNode(NodeType.note, parent, title: t, template: template);

void main() {
  test(
    'moves, names and mass changes are taken back, later edits kept',
    () async {
      final (store, v) = await newVault();
      final a = await v.createFolder(null, 'Аниме');
      final n = await _note(v, 'Кит');
      final m = await _note(v, 'Лис');
      var saved = v.remember([n.id, m.id]);
      await v.move([n.id, m.id], a.id);
      logChange(v, movedWords(v, [n.id, m.id], a.id), saved);
      await v.rename(n.id, 'Кашалот');
      saved = v.remember([n.id, m.id]);
      for (final x in [n, m]) {
        x.tags = ['море'];
        x.data['year'] = 2020;
        await v.save(x);
      }
      logChange(v, 'Правка', saved);
      // Changed again after that: this one stays.
      m.data['year'] = 1999;
      n.text = 'написано потом';
      await v.save(m);
      await v.save(n);
      await v.flush();

      final w = await reopen(store);
      expect(
        [for (final e in shownLog(w)) e.title],
        [
          'Правка',
          'Название: «Кит» → «Кашалот»',
          'Перенос в «Аниме»: Кит, Лис',
        ],
      );
      final (k, l) = (w.get(n.id)!, w.get(m.id)!);
      expect(await undoChange(w, shownLog(w)[0]), 1);
      expect(k.tags, isEmpty);
      expect((k.data['year'], k.text), (null, 'написано потом'));
      expect(l.tags, isEmpty);
      expect(l.data['year'], 1999);
      expect(await undoChange(w, shownLog(w)[1]), 0);
      expect(k.title, 'Кит');
      expect(await undoChange(w, shownLog(w)[2]), 0);
      expect((k.parentId, l.parentId), (null, null));
      expect(shownLog(w).every((e) => e.undone), isTrue);
    },
  );

  test('nothing of a folder with a password is written down', () async {
    final (store, v) = await newVault();
    final s = await v.createFolder(null, 'Сейф', password: '1234');
    await v.unlockFolder(s.id, '1234');
    final n = await _note(v, 'Тайна', s.id);
    addRecent(v, n);
    await v.rename(n.id, 'Другая тайна');
    final o = await _note(v, 'Кит');
    addRecent(v, o);
    var saved = v.remember([o.id]);
    await v.move([o.id], s.id);
    logChange(v, 'Перенос', saved);
    expect(v.log.entries, isEmpty);
    expect(v.log.recent.map((r) => r.note), [o.id]);
    expect(recentOf(v), isEmpty);
    expect(tidyUp(v).values.expand((l) => l), isEmpty);
    // On the disk it is not to be read.
    await v.flush();
    expect(
      latin1.decode(store.logFile.readAsBytesSync()).contains(o.id),
      isFalse,
    );
  });

  test(
    'recent: newest first, one line for a comic, what is gone is not there',
    () async {
      final (_, v) = await newVault();
      final n = await _note(v, 'Кит', null, 'title');
      final m = await _note(v, 'Лис');
      setChapters(n, [
        Chapter(id: '1', number: '1', att: 'x'),
        Chapter(id: '2', number: '2', att: 'y'),
      ]);
      addRecent(v, n);
      addRecent(v, m);
      addRecent(v, n, chapter: '1');
      addRecent(v, n, chapter: '2');
      addRecent(v, n);
      expect(
        [for (final r in recentOf(v)) (r.note.title, r.chapter?.number)],
        [('Кит', null), ('Кит', '2'), ('Лис', null)],
      );
      await v.trash(m.id);
      expect(recentOf(v), hasLength(2));
    },
  );

  test(
    'what is to be sorted: loose, empty, no poster, no status, gaps',
    () async {
      final (_, v) = await newVault();
      final f = await v.createFolder(null, 'Папка');
      final loose = await _note(v, 'Лежит', null);
      loose.text = 'слова';
      await v.save(loose);
      final empty = await _note(v, 'Пусто', f.id);
      final clan = await _note(v, 'Клан', f.id, 'group');
      final who = await _note(v, 'Ёж', f.id, 'character');
      await v.addRelation(who, 'member', clan);
      final t = await _note(v, 'Манга', f.id, 'title');
      t.data['status'] = 'В процессе';
      setChapters(t, [
        for (final no in ['1', '2', '2.5', '5', '9'])
          Chapter(id: 'c$no', number: no, att: 'a$no'),
      ]);
      await v.save(t);
      final all = tidyUp(v);
      List<String> names(TidyKind k) => [for (final i in all[k]!) i.note.title];
      expect(names(TidyKind.loose), ['Лежит']);
      expect(names(TidyKind.empty), [empty.title]);
      expect(names(TidyKind.poster), ['Манга']);
      expect(names(TidyKind.status), isEmpty);
      expect(all[TidyKind.gaps]!.single.about, '3–4, 6–8');
      // Fine as it is, until something else is missing.
      await tidyFine(v, TidyKind.gaps, all[TidyKind.gaps]!.single);
      expect(tidyUp(v)[TidyKind.gaps], isEmpty);
      setChapters(t, [
        ...chaptersOf(t),
        Chapter(id: 'z', number: '12', att: 'z'),
      ]);
      expect(tidyUp(v)[TidyKind.gaps]!.single.about, '3–4, 6–8, 10–11');
    },
  );

  test('numbers that start anew in a volume are no gap', () async {
    final (_, v) = await newVault();
    final t = await _note(v, 'М', null, 'title');
    setChapters(t, [
      for (final (vol, no) in [('1', '1'), ('1', '2'), ('2', '1'), ('2', '3')])
        Chapter(id: '$vol$no', volume: vol, number: no, att: '$vol$no'),
    ]);
    expect(chapterGaps(t), 'том 2: 2');
  });

  test('the kept file stands for the others, everywhere', () async {
    final (store, v) = await newVault();
    final d = await tempDir();
    Future<File> f(String n, List<int> b) async =>
        File('${d.path}/$n')..writeAsBytesSync(b);
    final a = await _note(v, 'А'), b = await _note(v, 'Б');
    final x = await v.addFileAttachment(
      a,
      await f('x.jpg', [1, 2, 3, 4]),
      kind: AttachmentKind.image,
    );
    final y = await v.addFileAttachment(
      b,
      await f('y.jpg', [1, 2, 3]),
      kind: AttachmentKind.image,
    );
    final z = await v.addFileAttachment(
      b,
      await f('z.jpg', [1, 2, 3, 4]),
      kind: AttachmentKind.image,
    );
    b.gallery = [z.id, y.id];
    await v.toggleFavorite(y.id);
    await v.putBestInstead(z, (a, x), exact: true);
    expect(store.attachmentFile(z.id).existsSync(), isFalse);
    expect(v.media.trash, isEmpty);
    await v.putBestInstead(y, (a, x), exact: false);
    expect(b.attachments.map((t) => t.id), [x.id]);
    expect(b.gallery, [x.id]);
    expect(v.media.favorites, {x.id});
    // Only alike: may be brought back.
    expect(v.media.trash.single.attachment.id, y.id);
    expect(store.attachmentFile(y.id).existsSync(), isTrue);
    await v.removeAttachment(a, x.id);
    expect(store.attachmentFile(x.id).existsSync(), isTrue);
  });

  test(
    'chapters of several comics are told apart before they are taken',
    () async {
      final (_, v) = await newVault();
      final d = await tempDir();
      final page = (await writeImage(
        '${d.path}/p.bmp',
        0x204060,
      )).readAsBytesSync();
      final root = Directory('${d.path}/Файлы')..createSync();
      void put(String file, String series) {
        final a = Archive();
        final info = utf8.encode('<Series>$series</Series>');
        a.addFile(ArchiveFile('ComicInfo.xml', info.length, info));
        for (final p in ['1.bmp', '2.bmp']) {
          a.addFile(
            ArchiveFile(p, page.length, [...page]..last = file.hashCode & 255),
          );
        }
        File('${root.path}/$file').writeAsBytesSync(ZipEncoder().encode(a));
      }

      put('Глава 1.cbz', 'Кит');
      put('Глава 2.cbz', 'Лис');
      put('Глава 3.cbz', 'Кит');
      final t = await _note(v, 'Кит', null, 'title');
      final f = (await scanFolder(root))!;
      final l = (await comicsApart(f, into: t))!;
      expect(
        {for (final g in l) g.title: g.items.length},
        {'Кит': 2, 'Лис': 1},
      );
      f.groups
        ..clear()
        ..addAll(l);
      await takeIn(v, f, null, d);
      expect(chaptersOf(t).map((c) => c.number), ['1', '3']);
      final o = v.allNotes().firstWhere((n) => n.title == 'Лис');
      expect(chaptersOf(o).single.number, '2');
      // Of one comic there is nothing to ask.
      File('${root.path}/Глава 2.cbz').deleteSync();
      expect(await comicsApart((await scanFolder(root))!, into: t), isNull);
    },
  );
}
