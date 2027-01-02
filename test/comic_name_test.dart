import 'package:image/image.dart' as img;

import 'dart:convert';
import 'dart:async';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/comic_name.dart';
import 'package:notty/data/manga.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/phone_folder.dart';
import 'package:notty/ui/manga/comic_about.dart';

import 'fakes.dart';

import 'helpers.dart';

void main() {
  test('who made it, the two titles, the language and who translated', () {
    final a = comicName(
      'Blue Pond (kano) Mizu no Oto - Sound of Water [English]',
    );
    expect(a.author, 'Blue Pond');
    expect(a.artists, ['kano']);
    expect(a.title, 'Mizu no Oto');
    expect(a.other, 'Sound of Water');
    expect(a.language, 'Английский');

    final b = comicName(
      '(C99) [Blue Pond (kano, tori)] Mizu no Oto [Chinese] [某某个人翻译] [Digital]',
    );
    expect(b.author, 'Blue Pond');
    expect(b.artists, ['kano', 'tori']);
    expect(b.language, 'Китайский');
    expect(b.translators, ['某某个人翻译']);
    // What is not understood is not lost.
    expect(b.title, 'Mizu no Oto (C99) [Digital]');

    expect(comicName('［kano］石の歌').author, 'kano');
    expect(comicName('［kano］石の歌').title, '石の歌');
    final c = comicName('[(Tori, Kano)] Blue Pond 2 [English]');
    expect(c.author, 'Tori');
    expect(c.artists, ['Kano']);
    expect(comicName('river stone').title, 'river stone');
    expect(comicName('river stone').tells, isFalse);
    expect(comicName('Дом - Сад').title, 'Дом - Сад');
    expect(comicName('Дом [abc]').title, 'Дом [abc]');
  });

  test('an author there is already is known without brackets', () {
    const file = 'Kano collection 2024-2025.9';
    expect(comicName(file).author, '');
    final c = comicName(file, authors: ['Ka', 'kano']);
    expect(c.author, 'kano');
    expect(c.title, 'collection 2024-2025.9');
    expect(comicName('Kanoko', authors: ['Kano']).author, '');
  });

  test('years are no chapter', () {
    expect(parseChapterName('Kano collection 2024-2025.9'), isNull);
    expect(splitSeries('Kano collection 2024-2025.9'), isNull);
    expect(parseChapterName('Кит 2019–21'), isNull);
    expect(parseChapterName('Кит 12-13')?.number, isNotNull);
    expect(parseChapterName('Кит 79')?.number, '79');
  });

  Future<FoundFolder> scan(String folder, List<String> names) async {
    final top = await Directory.systemTemp.createTemp('names');
    addTearDown(() => top.delete(recursive: true));
    final d = await Directory('${top.path}/$folder').create();
    for (final n in names) {
      final a = Archive();
      for (var i = 1; i < 6; i++) {
        a.addFile(ArchiveFile.bytes('00$i.jpg', List.filled(3000 + i, i)));
      }
      await File('${d.path}/$n').writeAsBytes(ZipEncoder().encode(a));
    }
    return (await scanFolder(d))!;
  }

  test('in the downloads each is a comic of its own', () async {
    final f = await scan('Download', [
      'Kano collection 2024-2025.9.zip',
      'Blue Pond (kano) Mizu no Oto - Sound of Water [English].zip',
      '[Blue Pond (kano)] Mizu no Ne [Chinese] [某].zip',
      'river stone.cbz',
      'STONES.cbz',
    ]);
    expect(
      {for (final g in f.groups) g.title},
      {
        'Kano collection 2024-2025.9',
        'Mizu no Oto',
        'Mizu no Ne',
        'river stone',
        'STONES',
      },
    );
    final en = f.groups.firstWhere((g) => g.title == 'Mizu no Oto');
    final cn = f.groups.firstWhere((g) => g.title == 'Mizu no Ne');
    expect(en.about['artists'], ['kano']);
    expect(sameInOtherWords(en.about, 5, cn.about, 5), isTrue);
    expect(sameInOtherWords(en.about, 5, cn.about, 40), isFalse);
    en.joinLanguage(cn);
    expect(
      [for (final i in en.items) i.chapter!.name],
      ['Английский', 'Китайский'],
    );
    expect(en.about['aliases'], ['Sound of Water', 'Mizu no Ne']);
    expect(en.about['langs'], ['Английский', 'Китайский']);
  });

  test('in a folder of its own they are chapters, as before', () async {
    final f = await scan('Кит', ['Начало.cbz', 'Конец.cbz']);
    expect(f.groups.single.title, 'Кит');
    expect(f.groups.single.items, hasLength(2));
  });

  testWidgets('a comic that is here already: taken apart, then by hand', (
    t,
  ) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    late Node n, other;
    await io(t, () async {
      final home = await v.createFolder(null, 'Аист');
      other = await v.createNode(NodeType.note, null, title: 'Другой');
      other.data.addAll({
        'template': 'title',
        'translators': ['Ветер'],
        'author': 'Кто-то ещё',
      });
      await v.save(other);
      n = await v.createNode(
        NodeType.note,
        home.id,
        title: 'Blue Pond (kano) Mizu no Oto - Sound of Water [English]',
      );
      n.data.addAll({'template': 'title', 'author': 'Мой автор'});
      await v.save(n);
    });
    await t.pumpAndSettle();
    unawaited(editAboutOf(t.element(find.byType(Scaffold).first), n));
    await t.pumpAndSettle();
    String at(String k) =>
        t.widget<TextField>(find.byKey(Key('about_$k'))).controller!.text;
    expect(at('title'), 'Mizu no Oto');
    expect(at('artists'), 'kano');
    expect(at('langs'), 'Английский');
    // What was written by hand is not replaced.
    expect(at('author'), 'Мой автор');
    // Nothing is changed before it is saved.
    expect(n.title, startsWith('Blue Pond'));
    // The folder's name is offered first, and stands for a wrong one.
    final folder = find.byKey(const Key('about_author_Аист'));
    expect(
      t.getTopLeft(folder).dx,
      lessThan(
        t.getTopLeft(find.byKey(const Key('about_author_Кто-то ещё'))).dx,
      ),
    );
    await t.ensureVisible(folder);
    await t.tap(folder);
    await t.pumpAndSettle();
    expect(at('author'), 'Аист');
    expect(folder, findsNothing);
    await t.enterText(find.byKey(const Key('about_translators')), 'Вет');
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const Key('about_translators_Ветер')));
    await t.tap(find.byKey(const Key('about_translators_Ветер')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('about_artists')), 'kano, tori');
    await t.ensureVisible(find.byKey(const Key('aboutSave')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('aboutSave')));
    await pumpIo(t);
    await t.pumpAndSettle();
    expect(n.title, 'Mizu no Oto');
    expect(n.data['author'], 'Аист');
    expect(n.data['artists'], ['kano', 'tori']);
    expect(n.data['translators'], ['Ветер']);
    expect(n.data['aliases'], ['Sound of Water']);
    await t.pump(const Duration(seconds: 12));
  });

  test('the number of a gallery in front is no part of the name', () {
    final a = comicName(
      'somesite-426570 - [Pond (Kano)] Sketches 55 [English]',
    );
    expect(a.title, 'Sketches 55');
    expect((a.author, a.language), ('Pond', 'Английский'));
    expect(a.artists, ['Kano']);
    expect(comicName('426570 - [Kano] Shore 1-4').author, 'Kano');
    // A title that begins with a year, and a series with numbers.
    expect(comicName('2024 - Blue Pond').title, '2024 - Blue Pond');
    expect(isGalleryName('Ливень-1024 - 5'), isFalse);
    expect(isGalleryName('site-1024 - Blue Pond 5'), isFalse);
  });

  test('comics of one name by different people stay apart', () async {
    final root = await tempDir();
    var no = 0;
    void zip(String name, [Map<String, Object>? meta]) {
      final a = Archive();
      no++;
      for (var i = 0; i < 4; i++) {
        final b = img.encodePng(
          img.fill(
            img.Image(width: 60, height: 90),
            color: img.ColorRgb8(no * 30, i * 40, 90),
          ),
        );
        a.addFile(ArchiveFile('$i.png', b.length, b));
      }
      if (meta != null) {
        final b = utf8.encode(jsonEncode(meta));
        a.addFile(ArchiveFile('meta.json', b.length, b));
      }
      File('${root.path}/$name.zip').writeAsBytesSync(ZipEncoder().encode(a));
    }

    // Told by the file inside, whatever the name is, or by the name.
    zip('111', {
      'title': 'Blue Pond',
      'artists': ['Kano'],
    });
    zip('222', {
      'title': 'Blue Pond',
      'artists': [
        {'artist': 'tori', 'url': 'x'},
      ],
    });
    zip('[Kano] Green Way');
    zip('[Tori] Green Way');
    zip('[Tori] Old Ship');
    final (_, v) = await newVault();
    await takeIn(v, (await scanFolder(root))!, null, await tempDir());
    expect(
      {
        for (final n in v.everyNote)
          '${n.title}, ${n.str('author')}: ${chaptersOf(n).length}',
      },
      {
        'Blue Pond, Kano: 1',
        'Blue Pond, Tori: 1',
        'Green Way, Kano: 1',
        'Green Way, Tori: 1',
        'Old Ship, Tori: 1',
      },
    );
  });

  test('two comics of an author go into a folder of that author', () async {
    final (_, v) = await newVault();
    Future<void> take(
      List<String> names, {
      String? into,
      bool by = true,
    }) async {
      final root = await tempDir();
      for (final (no, name) in names.indexed) {
        final a = Archive();
        for (var i = 0; i < 4; i++) {
          final b = img.encodePng(
            img.fill(
              img.Image(width: 60, height: 90),
              color: img.ColorRgb8(no * 30, i * 40, name.hashCode % 255),
            ),
          );
          a.addFile(ArchiveFile('$i.png', b.length, b));
        }
        File('${root.path}/$name.zip').writeAsBytesSync(ZipEncoder().encode(a));
      }
      final r = await takeIn(
        v,
        (await scanFolder(root))!,
        into,
        await tempDir(),
        byAuthor: by,
      );
      expect(r.failed, isEmpty);
    }

    String at(String title) => v
        .path(v.everyNote.firstWhere((n) => n.title == title).parentId)
        .map((n) => n.title)
        .join('/');
    int folders(String name) =>
        v.all.where((n) => n.isFolder && n.title == name).length;

    final shelf = await v.createNode(NodeType.folder, null, title: 'Полка');
    await take([
      '[Kano] Red Hill',
      '[Kano] Blue Pond',
      '[Tori] Old Ship',
    ], into: shelf.id);
    expect(at('Red Hill'), 'Полка/Kano');
    expect(at('Blue Pond'), 'Полка/Kano');
    expect(at('Old Ship'), 'Полка', reason: 'one of an author lies as it did');

    // The folder is there: one goes in too, and no second is made.
    await take(['[kano] Green Way'], into: shelf.id);
    expect(at('Green Way'), 'Полка/Kano');
    // Into the author's folder itself: none inside it.
    final kano = v.all.firstWhere((n) => n.isFolder && n.title == 'Kano');
    await take(['[Kano] Long Road', '[Kano] White Sea'], into: kano.id);
    expect(at('Long Road'), 'Полка/Kano');
    // From another place too: it may have been forgotten.
    final far = await v.createNode(NodeType.folder, null, title: 'Дальняя');
    await take(['[Kano] Night Rain', '[Kano] Dry Leaf'], into: far.id);
    expect(at('Dry Leaf'), 'Полка/Kano');
    expect(at('Night Rain'), 'Полка/Kano');
    expect(folders('Kano'), 1);
    // As before when it is switched off.
    await take(['[Moss] First Snow', '[Moss] Last Snow'], by: false);
    expect(at('First Snow'), '');

    // From behind a password nothing goes out into an open folder.
    final lock = await v.createNode(NodeType.folder, null, title: 'Замок');
    await v.setFolderPassword(lock.id, 'secret');
    await take(['[Kano] Deep Well'], into: lock.id);
    expect(at('Deep Well'), 'Замок');
  });

  test(
    'a comic of a name that is here, with other pages, is not lost',
    () async {
      final (_, v) = await newVault();
      Future<TakenIn> take(String file, int pages) async {
        final root = await tempDir();
        final a = Archive();
        for (var i = 0; i < pages; i++) {
          final b = img.encodePng(
            img.fill(
              img.Image(width: 60, height: 90),
              color: img.ColorRgb8(i * 20, 90, 40),
            ),
          );
          // The time in it is one: packed twice, it is the same file.
          a.addFile(
            ArchiveFile('$i.png', b.length, b)..lastModTime = 1700000000,
          );
        }
        File('${root.path}/$file.zip').writeAsBytesSync(ZipEncoder().encode(a));
        return takeIn(v, (await scanFolder(root))!, null, await tempDir());
      }

      expect((await take('[Kano] Red Hill', 4)).chapters, 1);
      final more = await take('[Kano] Red Hill', 9);
      expect((more.chapters, more.repeats), (1, 0));
      final n = v.everyNote.single;
      expect(chaptersOf(n).map((c) => c.pages).toSet(), {4, 9});
      // The very same once more: known, and said where it is.
      final again = await take('[Kano] Red Hill', 9);
      expect((again.chapters, again.repeats), (0, 1));
      expect(again.repeatsIn, {n.id});
    },
  );
}
