import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/comic_info.dart';
import 'package:notty/data/manga.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/phone_folder.dart';
import 'package:notty/ui/manga/comic_about.dart';

import 'fakes.dart';

ComicInfo? _read(Object j, {List<String> authors = const []}) => readComicInfo(
  'meta.json',
  Uint8List.fromList(utf8.encode(jsonEncode(j))),
  authors: authors,
);

/// As a gallery writes it.
Map<String, Object?> _meta({int pages = 3, List<String> artists = const []}) =>
    {
      'id': 7,
      'title': {
        'english': '[(Tori, Kano)] Blue Pond 2: The Stones Sing [English]',
        'japanese': '[トリ] 青い池2: 石の歌',
      },
      'num_pages': pages,
      'scanlator': '',
      'tags': [
        {'id': 1, 'type': 'category', 'name': 'doujinshi'},
        {'id': 2, 'type': 'language', 'name': 'translated'},
        {'id': 3, 'type': 'parody', 'name': 'original'},
        {'id': 4, 'type': 'language', 'name': 'english'},
        {'id': 5, 'type': 'tag', 'name': 'rain'},
        {'id': 6, 'type': 'tag', 'name': 'full color'},
        {'id': 7, 'type': 'character', 'name': 'the heron'},
        for (final a in artists) {'id': 9, 'type': 'artist', 'name': a},
      ],
    };

void main() {
  test('a gallery: titles, who made it, the language, tags as written', () {
    final i = _read(_meta())!;
    expect(i.title, 'Blue Pond 2: The Stones Sing');
    expect(i.pages, 3);
    expect(i.whole, isTrue);
    expect(i.data, {
      'author': 'Tori',
      'artists': ['Kano'],
      'langs': ['Английский'],
      'aliases': ['青い池2: 石の歌'],
      'tags': ['rain', 'full color', 'the heron'],
    });
    // Said apart from the name, and one of them is here already.
    final a = _read(_meta(artists: ['kano', 'tori']), authors: ['Kano'])!.data;
    expect(a['author'], 'Kano');
    expect(a['artists'], ['Tori']);
  });

  test('other makers of such files', () {
    final reader = _read({
      'title': 'Blue Pond',
      'author': 'Tori',
      'artist': 'Kano',
      'description': '…',
      'genre': ['Drama', 'Rain'],
      'status': '1',
    })!;
    expect(reader.whole, isFalse);
    expect(reader.data, {
      'author': 'Tori',
      'artists': ['Kano'],
      'tags': ['Drama', 'Rain'],
    });
    final dl = _read({
      'gallery_id': 5,
      'title': 'Blue Pond',
      'title_jp': '青い池',
      'artist': ['kano'],
      'group': ['wet stones'],
      'language': 'Russian',
      'tags': ['rain', 'artist:kano', 'female:hat'],
      'count': 20,
    })!;
    expect(dl.pages, 20);
    expect(dl.data['author'], 'Wet Stones');
    expect(dl.data['artists'], ['Kano']);
    expect(dl.data['langs'], ['Русский']);
    expect(dl.data['tags'], ['rain', 'hat']);
    final eze = _read({
      'gallery_info': {
        'title': 'Blue Pond',
        'tags': {
          'artist': ['kano'],
          'language': ['korean'],
          'female': ['hat'],
        },
      },
    })!;
    expect(eze.data['langs'], ['Корейский']);
    expect(eze.data['tags'], ['hat']);
    final x = readComicInfo(
      'ComicInfo.xml',
      Uint8List.fromList(
        utf8.encode(
          '<?xml?><ComicInfo><Series>Blue Pond</Series><Writer>Tori</Writer>'
          '<Genre>Drama, Rain &amp; Wind</Genre>'
          '<LanguageISO>ru</LanguageISO></ComicInfo>',
        ),
      ),
    )!;
    expect(x.data, {
      'author': 'Tori',
      'langs': ['Русский'],
      'tags': ['Drama', 'Rain & Wind'],
    });
  });

  test('what is of no comic says nothing', () {
    expect(_read({'name': 'app', 'version': 1}), isNull);
    expect(_read({'title': 'Список дел'}), isNull);
    expect(_read([1, 2]), isNull);
    expect(_read({'title': 5, 'tags': 5}), isNotNull);
    expect(
      readComicInfo('a.json', Uint8List.fromList(utf8.encode('{"title":'))),
      isNull,
    );
  });

  testWidgets('taken in with its author, language and tags; what is written '
      'by hand stays', (t) async {
    final (app, services) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    late FoundFolder f;
    late List<Node> all;
    await io(t, () async {
      final d = Directory('${(await services.tempDir()).path}/in')
        ..createSync();
      Future<void> cbz(String name, int pages, Object? meta) async {
        final a = Archive();
        for (var i = 1; i <= pages; i++) {
          final im = File('${d.path}/x.png');
          await writeImage(im.path, 0x204060 + i * 900);
          final b = im.readAsBytesSync();
          a.addFile(ArchiveFile('$i.png', b.length, b));
          im.deleteSync();
        }
        if (meta != null) {
          final b = utf8.encode(jsonEncode(meta));
          a.addFile(ArchiveFile('meta.json', b.length, b));
        }
        File('${d.path}/$name').writeAsBytesSync(ZipEncoder().encode(a));
      }

      // A number for a name, and one page is missing.
      await cbz('698.zip', 2, _meta());
      // Pages in a folder, the file among them.
      final p = Directory('${d.path}/777')..createSync();
      for (var i = 1; i <= 3; i++) {
        await writeImage('${p.path}/$i.png', 0x604020 + i * 900);
      }
      File('${p.path}/info.json').writeAsStringSync(
        jsonEncode({
          'gallery_id': 1,
          'title': 'Dry Hill',
          'artist': ['kano'],
          'tags': ['sun'],
        }),
      );
      f = (await scanFolder(d))!;
      await takeIn(v, f, null, await services.tempDir());
      all = v.allNotes().where((n) => n.data['template'] == 'title').toList();
    });
    final pond = all.firstWhere((n) => n.title.startsWith('Blue Pond'));
    expect(pond.title, 'Blue Pond 2: The Stones Sing');
    expect(pond.str('author'), 'Tori');
    expect(pond.tags, ['rain', 'full color', 'the heron']);
    expect(pond.data.containsKey('tags'), isFalse);
    expect(chaptersOf(pond).single.pages, 2);
    final lines = [for (final g in f.groups) ...g.items];
    expect(lines.map((i) => i.missing).where((x) => x > 0), [1]);
    final hill = all.firstWhere((n) => n.title == 'Dry Hill');
    expect(hill.str('author'), 'Kano');
    expect(hill.tags, ['sun']);
    // The folder was only a wrapping.
    expect(hill.parentId, isNull);
    expect(chaptersOf(hill).single.pages, 3);
    // The file itself is offered, not ticked.
    expect(
      [
        for (final g in f.groups)
          if (g.kind == FoundKind.other)
            (g.on, g.items.single.files.single.name),
      ],
      [(false, 'info.json')],
    );

    // One that is here already: what is empty is filled in, the rest stays.
    await io(t, () async {
      pond
        ..tags = []
        ..data['author'] = 'Мой автор'
        ..data.remove('langs');
      await v.save(pond);
    });
    unawaited(editAboutOf(t.element(find.byType(Scaffold).first), pond));
    await pumpUntil(t, find.byKey(const Key('aboutNote')));
    await t.pumpAndSettle();
    String at(String k) =>
        t.widget<TextField>(find.byKey(Key('about_$k'))).controller!.text;
    expect(at('author'), 'Мой автор');
    expect(at('langs'), 'Английский');
    expect(at('tags'), 'rain, full color, the heron');
    await t.enterText(find.byKey(const Key('about_tags')), 'rain, дождь');
    await t.ensureVisible(find.byKey(const Key('aboutSave')));
    await t.tap(find.byKey(const Key('aboutSave')));
    await pumpIo(t);
    expect(pond.tags, ['rain', 'дождь']);
    expect(pond.str('author'), 'Мой автор');
    await t.pump(const Duration(seconds: 12));
  });

  test('a name the tags cut short is taken from the title', () {
    String author(String title, String type, String name) {
      final i = readComicInfo(
        'meta.json',
        utf8.encode(
          jsonEncode({
            'id': 1,
            'title': {'english': title},
            'num_pages': 46,
            'tags': [
              {'id': 2, 'type': type, 'name': name},
            ],
          }),
        ),
      );
      return '${i!.data['author']}';
    }

    expect(author('[Kanox5] Red Hill [English]', 'artist', 'kano'), 'Kanox5');
    expect(author('[Kanox5] Red Hill [English]', 'artist', 'kanox5'), 'Kanox5');
    expect(author('[KN-FC] Red Hill [English]', 'group', 'kn-fc'), 'KN-FC');
    // No author among the tags: the title tells.
    expect(author('[KN-FC] Red Hill [English]', 'tag', 'sea'), 'KN-FC');
    // Another person, not a cut name.
    expect(author('[Kanoko] Red Hill [English]', 'artist', 'kano'), 'Kano');
  });
}
