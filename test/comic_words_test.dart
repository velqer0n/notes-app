import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/manga.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/phone_folder.dart';
import 'package:notty/ui/manga/phone_folder_screen.dart';

import 'fakes.dart';

/// A page: the drawing by [seed], what is written on it by [words].
Future<Uint8List> _page(int seed, int words) async {
  final r = ui.PictureRecorder();
  final c = Canvas(r)..drawColor(Colors.white, BlendMode.src);
  var x = seed * 7919 + 13;
  int next(int m) => (x = (x * 1103515245 + 12345) & 0x7fffffff) ~/ 7 % m;
  for (var i = 0; i < 45; i++) {
    c.drawOval(
      Rect.fromLTWH(
        next(360).toDouble(),
        next(540).toDouble(),
        20.0 + next(110),
        20.0 + next(110),
      ),
      Paint()
        ..color = Color(0xFF000000 | next(0xFFFFFF))
        ..style = i.isEven ? PaintingStyle.fill : PaintingStyle.stroke
        ..strokeWidth = 5,
    );
  }
  // Two bubbles with the text of the language.
  for (final at in const [Offset(90, 90), Offset(300, 480)]) {
    c.drawOval(
      Rect.fromCenter(center: at, width: 150, height: 90),
      Paint()..color = Colors.white,
    );
    for (var i = 0; i < 4; i++) {
      c.drawRect(
        Rect.fromLTWH(
          at.dx - 45 + (words * 11 + i * 5) % 20,
          at.dy - 26 + i * 14,
          40.0 + (words * 17 + i * 13) % 35,
          6,
        ),
        Paint()..color = Colors.black,
      );
    }
  }
  final im = await r.endRecording().toImage(400, 600);
  return (await im.toByteData(format: ui.ImageByteFormat.png))!.buffer
      .asUint8List();
}

Future<File> _cbz(
  Directory d,
  String name,
  List<int> seeds,
  int words, {
  Map<String, Object?>? meta,
}) async {
  final a = Archive();
  if (meta != null) {
    final b = utf8.encode(jsonEncode(meta));
    a.addFile(ArchiveFile('meta.json', b.length, b));
  }
  for (final (i, s) in seeds.indexed) {
    a.addFile(ArchiveFile.bytes('${100 + i}.png', await _page(s, words)));
  }
  final f = File('${d.path}/$name.cbz');
  await f.writeAsBytes(ZipEncoder().encode(a));
  return f;
}

void main() {
  const pond = [1, 2, 3, 4, 5, 6];

  testWidgets('one comic in three languages is one note; another by the same '
      'author is not', (t) async {
    final (app, services) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    late FoundFolder f;
    late List<Node> all;
    late Directory temp, d;
    Future<List<Node>> notes() async =>
        v.allNotes().where((n) => n.data['template'] == 'title').toList();
    await io(t, () async {
      temp = await services.tempDir();
      d = Directory('${temp.path}/Download')..createSync();
      await _cbz(d, '[Kano] Blue Pond [English]', pond, 1);
      // Another name, and a page of thanks before the rest.
      await _cbz(d, '[Kano] Синий пруд [Russian]', [90, ...pond], 2);
      await _cbz(d, '[Kano] 青い池 [Japanese]', pond, 3);
      await _cbz(d, '[Kano] Dry Hill [Russian]', [11, 12, 13, 14, 15, 16], 2);
      // The same title in two languages.
      await _cbz(d, '[Tori] Stones [English]', [21, 22, 23, 24], 1);
      await _cbz(d, '[Tori] Stones [Korean]', [21, 22, 23, 24], 2);
      f = (await scanFolder(d))!;
      await takeIn(v, f, null, temp);
      all = await notes();
    });
    expect(all, hasLength(3));
    List<String> names(Node n) => [for (final c in chaptersOf(n)) c.label];
    final one = all.firstWhere((n) => chaptersOf(n).length == 3);
    expect(names(one), ['Английский', 'Русский', 'Японский']);
    expect(
      {one.title, ...one.data['aliases'] as List},
      {'Blue Pond', 'Синий пруд', '青い池'},
    );
    expect((one.data['langs'] as List).toSet(), {
      'Английский',
      'Русский',
      'Японский',
    });
    expect(names(all.firstWhere((n) => n.title == 'Stones')), [
      'Английский',
      'Корейский',
    ]);
    expect(chaptersOf(all.firstWhere((n) => n.title == 'Dry Hill')).length, 1);

    // Once more: nothing is taken twice.
    await io(t, () async {
      final r = await takeIn(v, (await scanFolder(d))!, null, temp);
      if (r.chapters != 0 || r.repeats != 6) {
        throw StateError('${r.chapters} ${r.repeats}');
      }
      // A translation that came later joins the one that is here.
      final late = Directory('${temp.path}/2/Download')
        ..createSync(recursive: true);
      await _cbz(late, '[Kano] Dry Hill [English]', [
        11,
        12,
        13,
        14,
        15,
        16,
      ], 1);
      await takeIn(v, (await scanFolder(late))!, null, temp);
      all = await notes();
    });
    expect(all, hasLength(3));
    final hill = all.firstWhere((n) => n.title == 'Dry Hill');
    expect(names(hill), ['Английский', 'Русский']);
    expect(hill.data['langs'], ['Русский', 'Английский']);
  });

  testWidgets('files that tell the original name; a later one is known by its '
      'drawings', (t) async {
    final (app, services) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    late List<Node> all;
    Map<String, Object?> meta(String title, String lang, int pages) => {
      'title': {'english': '[Kano] $title [$lang]', 'japanese': '[カノ] 青い池'},
      'num_pages': pages,
      'tags': [
        {'type': 'language', 'name': lang.toLowerCase()},
        {'type': 'artist', 'name': 'kano'},
      ],
    };
    await io(t, () async {
      final temp = await services.tempDir();
      Future<void> take(String at, Future<void> Function(Directory) put) async {
        final d = Directory('${temp.path}/$at/Download')
          ..createSync(recursive: true);
        await put(d);
        await takeIn(v, (await scanFolder(d))!, null, temp);
      }

      await take('1', (d) async {
        await _cbz(d, '1', pond, 1, meta: meta('Blue Pond', 'English', 6));
        // Half of the pages are of an afterword.
        await _cbz(
          d,
          '2',
          [
            ...pond, 71, 72, 73, 74, 75, 76, //
          ],
          2,
          meta: meta('Синий пруд', 'Russian', 12),
        );
      });
      // No file inside, another name, later.
      await take('2', (d) => _cbz(d, '[Kano] 蓝池 [Chinese]', pond, 3));
      // By the same author, of the same length.
      await take(
        '3',
        (d) => _cbz(d, '[Kano] Dry Hill [Korean]', [81, 82, 83, 84, 85, 86], 3),
      );
      all = v.allNotes().where((n) => n.data['template'] == 'title').toList();
    });
    expect(all, hasLength(2));
    final one = all.firstWhere((n) => n.title != 'Dry Hill');
    expect(
      [for (final c in chaptersOf(one)) c.label],
      ['Английский', 'Китайский', 'Русский'],
    );
    expect(
      {one.title, ...one.data['aliases'] as List},
      {'Blue Pond', 'Синий пруд', '青い池', '蓝池'},
    );
  });

  testWidgets('put together by itself, taken apart by hand', (t) async {
    final (_, services) = await startApp(t);
    await setupVault(t);
    late List<(File, String)> given;
    await io(t, () async {
      final d = Directory('${(await services.tempDir()).path}/Download')
        ..createSync();
      given = [
        for (final (n, s, w) in [
          ('[Kano] Blue Pond [English]', pond, 1),
          ('[Kano] Синий пруд [Russian]', pond, 2),
          ('[Kano] Dry Hill [Japanese]', [11, 12, 13, 14, 15, 16], 3),
        ])
          (await _cbz(d, n, s, w), '$n.cbz'),
      ];
    });
    Navigator.of(t.element(find.byType(Scaffold).first)).push(
      MaterialPageRoute<void>(
        builder: (_) => PhoneFolderScreen(parentId: null, given: given),
      ),
    );
    await pumpUntil(t, find.byKey(const Key('twinSplit')));
    await t.pumpAndSettle();
    expect(
      find.text('Один комикс на разных языках: Английский, Русский'),
      findsOneWidget,
    );
    // Of the same author and as long, but its drawings were looked at.
    expect(find.byKey(const Key('foundTwin')), findsNothing);
    await t.tap(find.byKey(const Key('twinSplit')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('twinSplit')), findsNothing);
    expect(find.byKey(const Key('foundTwin')), findsNothing);
    expect(find.textContaining('Синий пруд'), findsWidgets);
  });

  testWidgets('files of a gallery without a note inside: each is its own', (
    t,
  ) async {
    final (_, services) = await startApp(t);
    late FoundFolder f;
    await io(t, () async {
      final d = Directory('${(await services.tempDir()).path}/Some place')
        ..createSync();
      for (final (i, n) in [
        'site-426570 - [Kano] Sketches 55',
        'site-427965 - [Kano] Sketches 56',
        'site-655548 - [Kano] Shore 1-4 [English] [MTL]',
        'site-254406 - [Pond (Kano)] Stones at Night (Old Tale)',
        'site-660821 - [Tori] Ame - The Story of Rain [English]',
      ].indexed) {
        await _cbz(d, n, [for (var k = 0; k < 3; k++) 200 + i * 5 + k], 1);
      }
      f = (await scanFolder(d))!;
    });
    expect(
      {for (final g in f.groups) g.title: g.about['author']},
      {
        'Sketches 55': 'Kano',
        'Sketches 56': 'Kano',
        'Shore 1-4': 'Kano',
        'Stones at Night (Old Tale)': 'Pond',
        'Ame': 'Tori',
      },
    );
    for (final g in f.groups) {
      expect(g.items.single.chapter!.number, '1');
    }
  });
}
