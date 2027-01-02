import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notty/core/crypto.dart';
import 'package:notty/data/copy_parts.dart';
import 'package:notty/data/folder_pack.dart' show packIterations;
import 'package:notty/data/episodes.dart';
import 'package:notty/data/manga.dart';
import 'package:notty/data/manga_split.dart';
import 'package:notty/data/manga_archive.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/page_zip.dart';
import 'package:notty/data/phone_folder.dart';

import 'helpers.dart';

/// A PNG header of this size (enough to be measured), [fill] bytes long.
Uint8List page(int w, int h, {int fill = 200, int seed = 1}) {
  final b = Uint8List(fill);
  for (var i = 26; i < fill; i++) {
    b[i] = (i * 31 * seed + i ~/ 7) & 255;
  }
  b.setAll(0, [0x89, 0x50, 0x4E, 0x47, 13, 10, 26, 10, 0, 0, 0, 13]);
  b.setAll(12, ascii.encode('IHDR'));
  ByteData.sublistView(b)
    ..setUint32(16, w)
    ..setUint32(20, h);
  return b;
}

/// An archive as other programs make them (deflated).
List<int> zipOf(Map<String, Uint8List> files) {
  final a = Archive();
  files.forEach((k, v) => a.addFile(ArchiveFile(k, v.length, v)));
  return ZipEncoder().encode(a);
}

Map<String, Uint8List> pages(
  int n, {
  int w = 800,
  int h = 1200,
  int seed = 1,
}) => {for (var i = 1; i <= n; i++) '$i.png': page(w, h, seed: seed * 10 + i)};

void main() {
  test('chapter names', () {
    (String, String, String, String)? of(String s) {
      final n = parseChapterName(s);
      return n == null ? null : (n.title, n.volume, n.number, n.name);
    }

    expect(of('Синий кит 79'), ('Синий кит', '', '79', ''));
    expect(of('Синий кит 79 (1)'), ('Синий кит', '', '79', ''));
    expect(of('79'), ('', '', '79', ''));
    expect(of('Глава 007'), ('', '', '7', ''));
    expect(of('Синий_кит_-_Том_3_Глава_12.5_-_Берег'), (
      'Синий кит',
      '3',
      '12.5',
      'Берег',
    ));
    expect(of('[Team] Blue Whale Vol.2 Ch.14'), ('Blue Whale', '2', '14', ''));
    expect(of('Blue Whale v02c014'), ('Blue Whale', '2', '14', ''));
    expect(of('Том 1 Глава 1'), ('', '1', '1', ''));
    expect(of('Синий кит том 4'), ('Синий кит', '', '4', ''));
    expect(of('12 глава'), ('', '', '12', ''));
    expect(of('Blue Whale - 7 - The Shore'), (
      'Blue Whale',
      '',
      '7',
      'The Shore',
    ));
    // A number inside the name is not one of a chapter.
    expect(of('Отель 5 звёзд 12'), ('Отель 5 звёзд', '', '12', ''));
    expect(of('Просто слова'), null);
  });

  test('pages come out of an encrypted archive, across its pieces', () async {
    final (store, v) = await newVault();
    final dir = await tempDir();
    final big = {
      '10.png': page(800, 1200, fill: 900000, seed: 3),
      '2.png': page(700, 9000, fill: 700000, seed: 5),
      'a/x.txt': Uint8List.fromList([1, 2, 3]),
      '__MACOSX/2.png': page(1, 1),
      '1.png': page(800, 1100, fill: 800000, seed: 7),
    };
    final z = File('${dir.path}/a.zip');
    final out = await ZipOut.create(z);
    for (final e in big.entries) {
      await out.addBytes(e.key, e.value);
    }
    await out.close();
    // Other programs read it too.
    expect(
      ZipDecoder().decodeBytes(z.readAsBytesSync()).files.map((f) => f.name),
      big.keys,
    );
    final id = (await v.importFile(z)).id;
    final s = SealedSource(v.cipher, store.attachmentFile(id));
    expect(await s.length(), z.lengthSync());
    final r = await PageZip.open(s);
    expect(r.pages().map((e) => e.name), ['1.png', '2.png', '10.png']);
    for (final e in r.pages()) {
      expect(await r.read(e), big[e.name]);
    }
    expect(await r.sizeOf(r.pages()[1]), (700, 9000));
    await expectLater(
      PageZip.open(FileSource(File('${dir.path}/b')..writeAsBytesSync([1]))),
      throwsA(isA<NotAZipException>()),
    );
  });

  test('a folder of the phone: sorted, copied, looked at again', () async {
    final (_, v) = await newVault();
    final root = Directory('${(await tempDir()).path}/Download')..createSync();
    final temp = await tempDir();
    void put(String path, List<int> b) => File('${root.path}/$path')
      ..createSync(recursive: true)
      ..writeAsBytesSync(b);
    for (final i in [79, 80, 81]) {
      put('Синий кит $i.zip', zipOf(pages(6, h: 9000, seed: i)));
    }
    put('Синий кит 80 (1).zip', zipOf(pages(6, h: 9000, seed: 80)));
    put('Синий кит обложка.webp', page(600, 900, seed: 77));
    put('кот.png', page(10, 10, seed: 78));
    put('правила.pdf', [1, 2, 3, 4]);
    put('документы.zip', zipOf({'a.txt': Uint8List(9), 'b.txt': Uint8List(9)}));
    put('старое.rar', [1, 2, 3]);
    // Pages in folders; and a whole title in one archive.
    for (final i in [1, 2]) {
      pages(
        3,
        seed: 200 + i,
      ).forEach((k, b) => put('Манга/Рыжий лис/$i/$k', b));
    }
    put(
      'Манга/Белая ночь.cbz',
      zipOf({
        for (final c in [1, 2])
          for (final MapEntry(:key, :value) in pages(2, seed: 300 + c).entries)
            'Глава $c/$key': value,
      }),
    );
    // Years are not chapters.
    pages(2, seed: 401).forEach((k, b) => put('Фото/2023/$k', b));
    pages(2, seed: 402).forEach((k, b) => put('Фото/2024/$k', b));

    final f = (await scanFolder(root))!;
    String say(FoundGroup g) =>
        '${g.folder}|${g.kind.name}|${g.title}|${g.items.length}'
        '${g.strip ? '|strip' : ''}${g.on ? '' : '|off'}';
    expect(f.groups.map(say), [
      '|chapters|Синий кит|4|strip',
      '|pictures|Загрузки|1',
      '|files|Загрузки|1',
      '|other|Загрузки|2|off',
      'Манга|chapters|Белая ночь|2',
      'Манга/Рыжий лис|chapters|Рыжий лис|2',
      'Фото/2023|pictures|2023|2',
      'Фото/2024|pictures|2024|2',
    ]);
    expect(f.foreign, 1);
    expect(f.groups.first.covers.single.name, 'Синий кит обложка.webp');

    final into = await v.createNode(NodeType.folder, null, title: 'Загрузки');
    final r = await takeIn(v, f, into.id, temp);
    expect(r.failed, isEmpty);
    expect((r.chapters, r.files, r.repeats), (7, 7, 1));
    Node at(String path) {
      Node? n = into;
      for (final s in path.split('/')) {
        n = v.all.firstWhere((x) => x.parentId == n!.id && x.title == s);
      }
      return n!;
    }

    final kit = at('Синий кит');
    expect(kit.data['kind'], 'Манхва');
    expect(chaptersOf(kit).map((c) => (c.number, c.pages, c.strip)), [
      ('79', 6, true),
      ('80', 6, true),
      ('81', 6, true),
    ]);
    expect(
      kit.attachments.where((a) => a.name.endsWith('.webp')),
      hasLength(1),
    );
    expect(kit.gallery, hasLength(1));
    // The title's own folder is the title, not a folder around it.
    expect(chaptersOf(at('Манга/Рыжий лис')), hasLength(2));
    expect(chaptersOf(at('Манга/Белая ночь')).map((c) => c.pages), [2, 2]);
    expect(at('Манга/Белая ночь').gallery, hasLength(1));
    expect(at('Фото/2023').gallery, hasLength(2));
    expect(at('Загрузки').attachments.map((a) => a.kind), [
      AttachmentKind.image,
      AttachmentKind.file,
    ]);
    // Everything taken may go from the phone; what was left may not.
    expect(r.sources.map((s) => s.name), isNot(contains('старое.rar')));
    expect(r.sources, hasLength(4 + 1 + 1 + 1 + 6 + 1 + 4));

    rememberPhoneFolder(into, root.path, r.sources);
    put('Синий кит 82.zip', zipOf(pages(6, h: 9000, seed: 82)));
    final again = (await scanFolder(
      root,
      seen: phoneFoldersOf(into)[root.path]!,
    ))!;
    final g = again.groups.where((g) => g.on).single;
    expect(say(g), '|chapters|Синий кит|1|strip');
    final r2 = await takeIn(v, again, into.id, temp);
    expect(r2.chapters, 1);
    expect(chaptersOf(at('Синий кит')).map((c) => c.number), [
      '79',
      '80',
      '81',
      '82',
    ]);
    expect(temp.listSync(), isEmpty);
    // The originals go only as they were copied.
    put('Синий кит 82.zip', [1, 2, 3]);
    expect(await deleteOriginals(r2.sources), (0, 1));
    expect(await deleteOriginals(r.sources.take(3)), (3, 0));
    // Left out of light copies, like videos.
    expect(
      v.filesOf({CopyPart.chapters}),
      containsAll([for (final c in chaptersOf(at('Синий кит'))) c.att]),
    );
  });

  test('stopped half-way: what came stays, nothing is lost', () async {
    final (_, v) = await newVault();
    final root = await tempDir();
    for (var i = 1; i < 5; i++) {
      File('${root.path}/Кит $i.zip')
          .writeAsBytesSync(zipOf(pages(3, seed: i)));
    }
    final f = (await scanFolder(root))!;
    var asked = 0;
    final r = await takeIn(
      v,
      f,
      null,
      await tempDir(),
      stopped: () => ++asked > 5,
    );
    expect(r.stopped, isTrue);
    expect(r.chapters, inInclusiveRange(1, 3));
    expect(r.sources, hasLength(r.chapters));
    expect(chaptersOf(v.allNotes().single), hasLength(r.chapters));
  });

  test('labels lose stray marks and a number said twice', () {
    String of(String name) =>
        Chapter(id: 'a', volume: '1', number: '1', name: name).label;
    expect(of('· 1'), 'Том 1, глава 1');
    expect(of('1'), 'Том 1, глава 1');
    expect(of('· Встреча'), 'Том 1, глава 1 · Встреча');
    expect(parseChapterName('Кит Том 1 Глава 2 · Встреча')!.name, 'Встреча');
  });

  test('renamed: sorted anew, never two of the same', () async {
    final n = Node(id: 'n', type: NodeType.note);
    setChapters(n, [
      for (var i = 1; i < 4; i++)
        Chapter(id: 'c$i', number: '$i', read: i == 1),
    ]);
    final c = chaptersOf(n).first;
    expect(renameChapters(n, [c.renamed(number: '3')]), isFalse);
    expect(chaptersOf(n).first.number, '1');
    expect(renameChapters(n, [c.renamed(number: '7', name: 'Дом')]), isTrue);
    expect(chaptersOf(n).last.label, 'Глава 7 · Дом');
    expect(chaptersOf(n).last.read, isTrue);
    expect(chapterNumber('12,5'), '12.5');
    expect(chapterNumber('три'), isNull);
  });

  test('a chapter in colour stands beside the plain one', () async {
    for (final s in ['цветная', 'Встреча (в цвете)', 'Full Color', 'colored']) {
      expect(isColoured(s), isTrue, reason: s);
    }
    for (final s in ['', 'Цветные сны', 'Цветок', 'Colors of wind']) {
      expect(isColoured(s), isFalse, reason: s);
    }
    final n = Node(id: 'n', type: NodeType.note)..data['kind'] = 'Манга';
    setChapters(n, [
      Chapter(id: 'a', number: '1'),
      Chapter(id: 'b', number: '2'),
      Chapter(id: 'c', number: '3'),
    ]);
    final c = chaptersOf(n)[1];
    expect(renameChapters(n, [c.renamed(number: '1')]), isFalse);
    expect(
      renameChapters(n, [c.renamed(number: '1', name: 'цветная')]),
      isTrue,
    );
    expect([for (final c in chaptersOf(n)) c.id], ['a', 'b', 'c']);
    // Both count as the one chapter of the title.
    markChapters(n, {'a', 'b'}, true);
    expect(isWatched(n, 1), isTrue);
    markChapters(n, {'b'}, false);
    expect(isWatched(n, 1), isTrue);
    markChapters(n, {'a'}, false);
    expect(isWatched(n, 1), isFalse);

    // From files too: neither is taken for a repeat of the other.
    final (_, v) = await newVault();
    Future<TakenIn> take(String name, int seed) async {
      final root = await tempDir();
      File('${root.path}/$name.zip')
          .writeAsBytesSync(zipOf(pages(3, seed: seed)));
      return takeIn(v, (await scanFolder(root))!, null, await tempDir());
    }

    await take('Кит Глава 1', 1);
    await take('Кит Глава 1 цветная', 2);
    final r = await take('Кит Глава 1 (цветная)', 2);
    expect(
      [for (final c in chaptersOf(v.allNotes().single)) c.label],
      ['Глава 1', 'Глава 1 · цветная'],
    );
    expect(r.repeats, 1);
  });

  test('more chapters later, right into the title', () async {
    final (_, v) = await newVault();
    // The same file each time: an archive made anew has another time in it.
    final made = <int, List<int>>{};
    Future<TakenIn> take(Map<String, int> files, {Node? into}) async {
      final root = await tempDir();
      files.forEach(
        (name, seed) => File('${root.path}/$name.zip').writeAsBytesSync(
          made[seed] ??= zipOf(pages(3 + seed % 2, seed: seed)),
        ),
      );
      return takeIn(
        v,
        (await scanFolder(root))!,
        null,
        await tempDir(),
        title: into,
      );
    }

    await take({for (var i = 1; i < 4; i++) 'Кит $i': i});
    final n = v.allNotes().single..title = 'Совсем другое имя';
    await v.save(n);
    markChapters(n, {chaptersOf(n).first.id}, true);
    renameChapters(n, [chaptersOf(n)[1].renamed(number: '20')]);

    // Two of them were here, one of these under another number by now.
    final r = await take({
      for (var i = 1; i < 6; i++)
        if (i != 3) 'Кит $i': i,
    }, into: n);
    expect(r.chapters, 2);
    expect(r.repeats, 2);
    expect(v.allNotes(), hasLength(1));
    expect(
      [for (final c in chaptersOf(n)) c.number],
      ['1', '3', '4', '5', '20'],
    );
    expect(chaptersOf(n).first.read, isTrue);

    // Without a number: not chapter 1, and not lost.
    final s = await take({'Спецвыпуск': 7}, into: n);
    expect(s.chapters, 1);
    expect(chaptersOf(n).last.label, 'Спецвыпуск');
    expect(v.allNotes(), hasLength(1));
  });

  test('comics mixed in one note are told apart and taken out', () async {
    final (_, v) = await newVault();
    final n = await v.createNode(
      NodeType.note,
      null,
      title: 'Смесь',
      template: 'title',
    );
    n.data['kind'] = 'Манга';
    final dir = await tempDir();
    Future<Chapter> add(Node to, String no, int seed, String? series) async {
      final a = Archive();
      for (final (i, b) in pages(2, seed: seed).values.indexed) {
        a.addFile(ArchiveFile('$i.png', b.length, b));
      }
      if (series != null) {
        final x = utf8.encode(
          '<ComicInfo><Series>$series</Series></ComicInfo>',
        );
        a.addFile(ArchiveFile('ComicInfo.xml', x.length, x));
      }
      final f = File('${dir.path}/${newId()}.cbz')
        ..writeAsBytesSync(ZipEncoder().encode(a));
      final c = Chapter(id: newId(), number: no);
      await putChapter(v, to, c, await v.importFile(f));
      return c;
    }

    final a3 = await add(n, '3', 1, 'Кит &amp; кот');
    final b4 = await add(n, '4', 2, 'Лис');
    final a5 = await add(n, '5', 3, 'Кит &amp; кот');
    await add(n, '6', 4, null);
    final groups = await comicsIn(v, n);
    expect(groups.map((g) => g.title), ['Кит & кот', 'Лис']);
    expect(groups.first.ids, {a3.id, a5.id});

    markChapters(n, {a3.id}, true);
    setMangaPlace(n, (chapter: a5.id, page: 1, into: 0));
    await v.save(n);
    expect(isWatched(n, 3), isTrue);
    final was = jsonEncode(n.data);
    // The note they go to has a chapter 5 of its own.
    final to = await v.createNode(
      NodeType.note,
      null,
      title: 'Кит',
      template: 'title',
    );
    to.data['kind'] = 'Манга';
    final own = await add(to, '5', 9, null);
    final undo = await moveChapters(v, n, to, groups.first.ids);
    expect(chaptersOf(n).map((c) => c.label), ['Глава 4', 'Глава 6']);
    expect(mangaPlace(n), isNull);
    expect(isWatched(n, 3), isFalse);
    final there = chaptersOf(to);
    expect(there.map((c) => c.label), [
      'Глава 3',
      'Глава 5',
      'Глава 5 · Смесь',
    ]);
    expect(there.first.read, isTrue);
    expect(isWatched(to, 3), isTrue);
    expect(there[1].id, own.id);
    expect(mangaPlace(to)?.chapter, a5.id);
    expect(chapterFiles(to), {for (final x in to.attachments) x.id});
    expect(chapterFiles(n), {for (final x in n.attachments) x.id});
    for (final c in there) {
      expect((await PageZip.open(sealed(v, c.att))).pages(), hasLength(2));
    }

    expect(await undo(), isTrue);
    expect(jsonEncode(n.data), was);
    expect(chaptersOf(to).single.id, own.id);
    expect(chapterFiles(n), {for (final x in n.attachments) x.id});
    // Something changed since: it is not undone over it.
    final late = await moveChapters(v, n, to, {b4.id});
    await deleteChapters(v, n, {a3.id});
    expect(await late(), isFalse);
    expect(chaptersOf(to).map((c) => c.id), contains(b4.id));
  });

  test('to the archive and back', () async {
    final (_, v) = await newVault();
    packIterations = 1000;
    addTearDown(() => packIterations = 150000);
    final root = await tempDir();
    for (var i = 1; i < 6; i++) {
      File('${root.path}/Кит $i.cbz')
          .writeAsBytesSync(zipOf(pages(3, seed: i)));
    }
    await takeIn(v, (await scanFolder(root))!, null, await tempDir());
    final n = v.allNotes().single;
    markChapters(n, {chaptersOf(n).first.id}, true);
    n.data['notes'] = 'моё';
    final before = [
      for (final c in chaptersOf(n))
        await (await PageZip.open(sealed(v, c.att)))
            .read((await PageZip.open(sealed(v, c.att))).pages().first),
    ];
    final all = {for (final c in chaptersOf(n)) c.id};
    final size = chaptersOf(n).first.size;
    for (final pw in ['тайна', '']) {
      // Two chapters a file.
      archiveFileLimit = (size + 4096) * 2 + 100;
      addTearDown(() => archiveFileLimit = 1900 << 20);
      final out = await tempDir();
      final temp = await tempDir();
      final files = await archiveChapters(v, n, all, out, temp, password: pw);
      expect(files.map((f) => f.$2.length), [2, 2, 1]);
      expect(files.map((f) => f.$1.uri.pathSegments.last), [
        'Кит 1–2${pw.isEmpty ? '.zip' : '.notty'}',
        'Кит 3–4${pw.isEmpty ? '.zip' : '.notty'}',
        'Кит 5${pw.isEmpty ? '.zip' : '.notty'}',
      ]);
      final inside = ZipDecoder().decodeBytes(files.first.$1.readAsBytesSync());
      if (pw.isEmpty) {
        // Any reader opens it.
        expect(inside.files.map((f) => f.name), contains('Глава 1.cbz'));
      } else {
        expect(
          utf8.decode(inside.files.first.content as List<int>),
          isNot(contains('Кит')),
        );
      }
      // Nothing goes before it was sent.
      expect(await freeChapters(v, n, all), pw.isEmpty ? greaterThan(0) : 0);
      await markSent(v, n, all, DateTime(2026));
      await freeChapters(v, n, all);
      expect(chaptersOf(n).every((c) => c.away), isTrue);
      expect(chaptersOf(n).first.read, isTrue);
      expect(n.attachments.where((a) => a.name.endsWith('.cbz')), isEmpty);
      for (final (f, _) in files.reversed) {
        final a = (await readArchive(f))!;
        expect(a.locked, pw.isNotEmpty);
        if (pw.isNotEmpty) {
          await expectLater(
            takeBack(v, a, temp, password: 'не то'),
            throwsA(isA<WrongPasswordException>()),
          );
        }
        final r = await takeBack(v, a, temp, password: pw);
        expect((r.title.id, r.fresh), (n.id, 0));
      }
      final now = chaptersOf(n);
      expect(now.map((c) => c.number), ['1', '2', '3', '4', '5']);
      expect(now.map((c) => c.away), everyElement(isFalse));
      expect(now.first.read, isTrue);
      for (final (i, c) in now.indexed) {
        final z = await PageZip.open(sealed(v, c.att));
        expect(await z.read(z.pages().first), before[i]);
      }
      expect(temp.listSync(), isEmpty);
      // Twice the same: nothing doubles.
      final again = await takeBack(
        v,
        (await readArchive(files.first.$1))!,
        temp,
        password: pw,
      );
      expect((again.back, again.had), (0, 2));
    }
    expect(await readArchive(File('${root.path}/Кит 1.cbz')), isNull);
  });

  test('a chapter ticked in the title before its file came is read', () async {
    final (_, v) = await newVault();
    final n = await v.createNode(
      NodeType.note,
      null,
      title: 'Кит',
      template: 'title',
    );
    n.data['kind'] = 'Манга';
    markWatched(n, 1, 2);
    final root = await tempDir();
    for (final i in [2, 3]) {
      final z = await ZipOut.create(File('${root.path}/Кит $i.zip'));
      await z.addBytes('1.jpg', Uint8List(3));
      await z.close(whole: true);
    }
    await takeIn(v, (await scanFolder(root))!, null, await tempDir());
    expect(chaptersOf(v.get(n.id)!).map((c) => c.read), [true, false]);
    expect(chaptersBefore(v.get(n.id)!), 0);
  });

  test('reading moves the count of the title and the next chapter', () async {
    final (_, v) = await newVault();
    final n = await v.createNode(
      NodeType.note,
      null,
      title: 'Кит',
      template: 'title',
    );
    n.data['kind'] = 'Манга';
    setChapters(n, [
      for (final no in ['10', '2', '1', '2.5'])
        Chapter(id: 'c$no', att: 'a$no', number: no),
    ]);
    expect(chaptersOf(n).map((c) => c.number), ['1', '2', '2.5', '10']);
    expect(nextChapter(n)!.number, '1');
    // Looked into the last one and closed it: the reading is not begun.
    setMangaPlace(n, (chapter: 'c10', page: 0, into: 0));
    expect(nextChapter(n)!.number, '1');
    setMangaPlace(n, (chapter: 'c10', page: 1, into: 0));
    expect(nextChapter(n)!.number, '10');
    n.data.remove('mangaAt');
    markChapters(n, {'c1', 'c2', 'c2.5'}, true);
    expect(n.data['progress'], 2);
    expect(nextChapter(n)!.number, '10');
    setMangaPlace(n, (chapter: 'c10', page: 3, into: 0.5));
    expect(nextChapter(n)!.id, 'c10');
    expect(mangaPlace(n), (chapter: 'c10', page: 3, into: 0.5));
    markChapters(n, {'c2'}, false);
    expect(nextChapter(n)!.id, 'c10');
    expect(chaptersOf(n)[1].read, isFalse);
  });

  test('the count of the title and the chapters here agree', () async {
    final (_, v) = await newVault();
    final n = await v.createNode(
      NodeType.note,
      null,
      title: 'Кит',
      template: 'title',
    );
    n.data['kind'] = 'Манга';
    expect(lastChapterNumber(n), 0);
    setChapters(n, [
      for (final no in ['1', '2', '2.5', '10'])
        Chapter(id: 'c$no', att: 'a$no', number: no),
    ]);
    expect(lastChapterNumber(n), 10);
    // Read here without the count knowing: ticks elsewhere leave it alone.
    final l = chaptersOf(n)..last.read = true;
    setChapters(n, l);
    var was = tickedChapters(n);
    markWatched(n, 1, 2);
    followTicks(n, was);
    expect(chaptersOf(n).map((c) => c.read), [true, true, false, true]);
    was = tickedChapters(n);
    unmarkWatched(n, 2, 2);
    followTicks(n, was);
    expect(chaptersOf(n).map((c) => c.read), [true, false, false, true]);
  });
}
