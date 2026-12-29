import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/chapter_cuts.dart';
import 'package:notty/data/manga.dart';
import 'package:notty/data/page_text.dart';
import 'package:notty/data/page_words.dart';
import 'package:notty/data/page_zip.dart';
import 'package:notty/data/phone_folder.dart';
import 'package:notty/data/photo_look.dart' show Box;
import 'package:notty/services/chapter_finder.dart';
import 'package:notty/services/comic_words.dart';
import 'package:notty/ui/manga/chapters_screen.dart';
import 'package:notty/ui/manga/cuts_screen.dart';

import 'fakes.dart';
import 'helpers.dart';

TextLine _line(String s, double x, double y, double w, double h) =>
    TextLine(LineBox([x, y, x + w, y, x + w, y + h, x, y + h]), s, 0.95);

Heading _h(String no, [String name = '', bool ends = false]) =>
    (number: no, name: name, ends: ends, said: 'Глава $no');

String _say(Iterable<Cut> l) =>
    [for (final c in l) '${c.page}:${c.number}${c.on ? '' : '?'}'].join(' ');

Future<Uint8List> _png(int i) async {
  final rec = ui.PictureRecorder();
  Canvas(rec).drawColor(Color(0xFF102030 + i * 0x70503), BlendMode.src);
  final im = await rec.endRecording().toImage(40, 60);
  final d = await im.toByteData(format: ui.ImageByteFormat.png);
  return d!.buffer.asUint8List();
}

void main() {
  test('inscriptions of chapters in many ways', () {
    for (final (s, no, name) in const [
      ('CHAPTER 18: SHAME', '18', 'SHAME'),
      ('Chapter l8', '18', ''),
      ('Ch. 5 - The Pond', '5', 'The Pond'),
      ('Chapter Five', '5', ''),
      ('CHAPTER XII', '12', ''),
      ('Episode 3: Rain', '3', 'Rain'),
      ('Глава 5', '5', ''),
      ('ГЛАВА 12. Синий пруд', '12', 'Синий пруд'),
      ('Глава первая', '1', ''),
      ('Пятая глава', '5', ''),
      ('Глава 5.5', '5.5', ''),
      ('第5話', '5', ''),
      ('第十二話「雨」', '12', '雨'),
      ('第１２話 青い池', '12', '青い池'),
      ('第二十三章 雨', '23', '雨'),
      ('エピソード 4: 帽子', '4', '帽子'),
      ('Épisode 7 : La pluie', '7', 'La pluie'),
      ('Capítulo 9', '9', ''),
      // Read with a slip.
      ('pisode 18: La pluie', '18', 'La pluie'),
      ('CHAPIER 7', '7', ''),
      ('Глaва 5', '5', ''),
    ]) {
      final h = headingOf(s);
      expect((h?.number, h?.name, h?.ends), (no, name, false), reason: s);
    }
    for (final (s, no) in const [
      ('End of chapter 5', '5'),
      ('Конец главы 5', '5'),
      ('КОНЕЦ ПЕРВОЙ КНИГИ', null),
      ('第5話 完', '5'),
    ]) {
      final h = headingOf(s);
      expect(h?.ends == true ? h!.number : null, no, reason: s);
    }
    // Only spoken of.
    for (final s in const [
      'Chapter 5 was the best one',
      'Next chapter: 6',
      'Читайте в следующей главе',
      '次回 第6話',
      '第三章的雨',
      'Champion 5',
      'Главарь 5',
      'Серия ударов',
      'Epic 5',
      'Chapters 5-7',
      'Главы 5',
      'Slava 5',
      'I am 18',
    ]) {
      expect(headingOf(s), null, reason: s);
    }
  });

  test('a heading in pieces, a table of contents, a name under it', () {
    final big = pageHeading([
      _line('CHAPTER', 300, 100, 200, 30),
      _line('18', 360, 140, 80, 60),
      _line('SHAME', 320, 215, 160, 40),
      _line('What was that sound?', 100, 900, 200, 20),
    ]);
    expect((big?.number, big?.name), ('18', 'SHAME'));
    final names = <String, String>{};
    final list = pageHeading([
      for (var i = 1; i < 6; i++)
        _line('Глава $i. Пруд $i', 100, 100.0 * i, 300, 20),
    ], names: names);
    expect(list, null);
    expect(names['3'], 'Пруд 3');
  });

  test('numbers in order are chapters, others are doubtful', () {
    expect(
      _say(
        cutsBySaid({
          0: _h('1'),
          // The same line at the head of every page.
          1: _h('1'),
          20: _h('2'),
          // A look back at the first one, and a badly read number.
          25: _h('1'),
          41: _h('8'),
          60: _h('4'),
          80: _h('5'),
          99: _h('5', '', true),
        }),
      ),
      '0:1 20:2 41:8? 60:4 80:5 100:6?',
    );
    // A number met in a picture too early does not hide the real one.
    expect(
      _say(cutsBySaid({0: _h('1'), 5: _h('3'), 9: _h('2'), 20: _h('3')})),
      '0:1 9:2 20:3',
    );
    // The last sign of «第五話» was not read.
    expect(
      _say(
        cutsBySaid({
          0: headingOf('第四話')!,
          3: headingOf('第一')!,
          5: headingOf('第五–')!,
          9: headingOf('第六話')!,
          14: headingOf('第七')!,
        }),
      ),
      '0:4 5:5 9:6 14:7',
    );
    expect(cutsBySaid({3: headingOf('第一')!}), isEmpty);
    final cuts = cutsBySaid({0: _h('1'), 20: _h('2'), 60: _h('4')});
    expect(missing(cuts), [3]);
  });

  test('names of files', () {
    expect(
      _say(
        cutsByNames([
          for (var c = 5; c < 8; c++)
            for (var i = 1; i < 9; i++) 'kit_c0${c}_p0$i.jpg',
        ]),
      ),
      '0:5 8:6 16:7',
    );
    expect(
      _say(
        cutsByNames([
          for (final c in ['Глава 1', 'Глава 2', 'Глава 10'])
            for (var i = 1; i < 6; i++) '$c/$i.jpg',
        ]),
      ),
      '0:1 5:2 10:10',
    );
    expect(cutsByNames([for (var i = 1; i < 200; i++) '$i.jpg']), isEmpty);
    // Two numbers, one of them of the comic itself.
    expect(cutsByNames([for (var i = 1; i < 99; i++) '777_$i.jpg']), isEmpty);
  });

  test('lists beside the pages, and the same comic cut already', () {
    const xml =
        '<Pages><Page Image="0" Bookmark="Chapter 1"/><Page Image="1"/>'
        '<Page Image="12" Bookmark="Chapter 2: Rain"/></Pages>';
    final a = cutsByPaper('ComicInfo.xml', xml, 30);
    expect(_say(a), '0:1 12:2');
    expect(a.last.name, 'Rain');
    expect(
      _say(
        cutsByPaper(
          'a.json',
          jsonEncode({
            'comic': {
              'chapters': [
                {'title': 'Глава 1', 'page': 1},
                {'number': 2, 'title': 'Дождь', 'page': 13},
              ],
            },
          }),
          30,
        ),
      ),
      '0:1 12:2',
    );
    expect(cutsByPaper('a.json', '{"tags":["a"]}', 30), isEmpty);
    expect(
      _say(
        cutsByTwin(30, [
          Chapter(id: 'x', number: '1', pages: 9),
          Chapter(id: 'a', number: '2', pages: 12),
          Chapter(id: 'b', number: '3', pages: 18),
        ]),
      ),
      '0:2 12:3',
    );
  });

  test('put together; every part gets a number in the order of pages', () {
    final l = joinCuts([
      cutsBySaid({3: _h('5', 'Дождь'), 20: _h('6'), 60: _h('8')}),
      [Cut(19, why: CutWhy.names), Cut(40, why: CutWhy.names)],
    ]);
    // A cover goes with the first; the same place is told once.
    expect(_say(l), '0:5 19:6 40: 60:8');
    expect(
      [for (final p in chaptersBy(l, 80)) '${p.page}-${p.to}:${p.number}'],
      ['0-19:5', '19-40:6', '40-60:7', '60-80:8'],
    );
    String numbers(List<String> no) => [
      for (final p in chaptersBy([
        for (final (i, n) in no.indexed)
          Cut(i * 10, number: n, why: CutWhy.hand),
      ], no.length * 10))
        p.number,
    ].join(' ');
    expect(numbers(['', '', '']), '1 2 3');
    expect(numbers(['', '5', '']), '4 5 6');
    expect(numbers(['', '1', '2']), '0.5 1 2');
    expect(numbers(['5', '', '6']), '5 5.5 6');
    expect(numbers(['5', '3', '6']), '5 5.5 6');
    // Much before «Глава 2» is chapter 1.
    expect(
      _say(
        joinCuts([
          cutsBySaid({20: _h('2'), 40: _h('3')}),
        ]),
      ),
      '0:1 20:2 40:3',
    );
  });

  testWidgets('one file is cut into chapters and made whole again', (t) async {
    final (app, s) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    await io(t, () async {
      final root = await tempDir();
      final a = Archive();
      for (var i = 0; i < 12; i++) {
        final b = await _png(i);
        final name = 'c0${i ~/ 4 + 1}_0${i % 4 + 1}.png';
        a.addFile(ArchiveFile(name, b.length, b));
      }
      final said = utf8.encode('{"about":"Кит"}');
      a.addFile(ArchiveFile('about.json', said.length, said));
      File('${root.path}/Кит 1.zip').writeAsBytesSync(ZipEncoder().encode(a));
      await takeIn(v, (await scanFolder(root))!, null, await tempDir());
    });
    final n = v.allNotes().single;
    final was = chaptersOf(n).single;
    late List<ZipEntry> before;
    String key;
    await io(t, () async {
      before = (await PageZip.open(sealed(v, was.att))).entries;
      final w = ChapterWords('ru', from: 'en');
      for (final e in before.where((e) => isPageName(e.name)).take(6)) {
        w.pages[wordsKey(e)] = [
          PageBubble(
            lines: const [],
            room: const Box(0, 0, 1, 1),
            size: 0.1,
            upright: false,
            paper: 0xFFFFFF,
            text: 'a',
            out: e.name,
          ),
        ];
      }
      await saveWords(v, s, n, was.id, 'ru', w);
      setMangaPlace(n, (chapter: was.id, page: 6, into: 0));
      await v.save(n);
    });
    key = chaptersOf(n).single.words['ru']!;
    final files = n.attachments.length;

    unawaited(openChapters(t.element(find.byType(Scaffold).first), n));
    await pumpIo(t);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('chaptersMenu')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('chaptersCuts')));
    await pumpUntil(t, find.byKey(const Key('cutsSays')));
    await t.pumpAndSettle();
    expect(find.text('Похоже, здесь 3 главы'), findsOneWidget);
    // One is not wanted, another begins a page later.
    await t.tap(find.byKey(const Key('cutTick_8')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('cut_4')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('cutOn')));
    await t.pump();
    await t.enterText(find.byKey(const Key('cutName')), 'Дождь');
    await t.tap(find.byKey(const Key('cutSave')));
    await t.pumpAndSettle();
    expect(find.text('Похоже, здесь 2 главы'), findsOneWidget);
    await t.tap(find.byKey(const Key('cutsGo')));
    await t.pumpAndSettle();
    await t.tap(find.text('РАЗРЕЗАТЬ'));
    await pumpUntil(t, find.text('ВЕРНУТЬ'));
    await t.pumpAndSettle();
    expect(find.byType(CutsScreen), findsNothing);
    var list = chaptersOf(n);
    expect(
      [for (final c in list) (c.label, c.pages)],
      [('Глава 1', 5), ('Глава 2 · Дождь', 7)],
    );
    // Reading goes on where it was: page 7 is the second of chapter 2.
    expect(mangaPlace(n), (chapter: list[1].id, page: 1, into: 0.0));
    await io(t, () async {
      final z = [for (final c in list) await PageZip.open(sealed(v, c.att))];
      // Nothing lost, nothing repacked.
      expect2(
        {for (final x in z) ...x.entries.map((e) => (e.name, e.crc))},
        {for (final e in before) (e.name, e.crc)},
      );
      final w = [for (final c in list) await readWords(v, c, 'ru')];
      expect2(w[0]!.pages.length, 5);
      expect2(w[1]!.pages.length, 1);
      expect2(v.store.attachmentFile(was.att).existsSync(), false);
      expect2(v.store.attachmentFile(key).existsSync(), false);
    });

    await t.tap(find.text('ВЕРНУТЬ'));
    for (var i = 0; i < 60 && chaptersOf(n).length > 1; i++) {
      await pumpIo(t);
    }
    await pumpUntil(t, find.text('Снова одним файлом'));
    final one = chaptersOf(n).single;
    expect((one.id, one.label, one.pages), (was.id, was.label, 12));
    expect(mangaPlace(n), (chapter: was.id, page: 6, into: 0.0));
    expect(n.attachments.length, files);
    await io(t, () async {
      final z = await PageZip.open(sealed(v, one.att));
      expect2(
        {for (final e in z.entries) (e.name, e.crc)},
        {for (final e in before) (e.name, e.crc)},
      );
      expect2((await readWords(v, one, 'ru'))!.pages.length, 6);
    });

    // Stopped half way: all is as it was.
    await io(t, () async {
      final r = await cutChapter(
        v,
        s,
        n,
        one.id,
        chaptersBy(cutsEvery(12, 4), 12),
        stopped: () => true,
      );
      expect2(r, null);
    });
    expect(chaptersOf(n).single.id, was.id);
    expect(n.attachments.length, files);
  });
}

void expect2(Object? a, Object? b) {
  final same = a is Set && b is Set
      ? a.length == b.length && a.containsAll(b)
      : a == b;
  if (!same) throw StateError('$a, not $b');
}
