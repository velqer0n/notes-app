import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/book_reader.dart';
import 'package:notty/data/manga.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/page_zip.dart';
import 'package:notty/data/phone_folder.dart';
import 'package:notty/data/story.dart';
import 'package:notty/services/background_work.dart';
import 'package:notty/ui/manga/chapters_screen.dart';
import 'package:notty/ui/save_chapters.dart';

import 'fakes.dart';
import 'helpers.dart';
import 'story_widget_test.dart' show make, open, part;

Future<void> _done(WidgetTester t) async {
  final w = BackgroundWork.instance;
  for (var i = 0; i < 100 && (w.tasks.isEmpty || w.running); i++) {
    await pumpIo(t);
  }
  expect(w.running, isFalse);
  await t.pump(const Duration(seconds: 5));
}

void main() {
  tearDown(BackgroundWork.instance.reset);

  test('the end of a name is kept, whatever the title', () {
    expect(chapterFileName('Кит', 'Глава 3', '.cbz'), 'Кит — Глава 3.cbz');
    expect(
      chapterFileName('Д' * 200, 'Глава 3: «а/б»', '.cbz'),
      '${'Д' * 50} — Глава 3 «а б».cbz',
    );
    expect(chapterFileName('Кит', '', '.epub'), 'Кит.epub');
  });

  testWidgets('chapters of a comic: one, several apart, all in one archive', (
    t,
  ) async {
    final (app, s) = await startApp(t);
    await setupVault(t);
    final n = await io(t, () async {
      final root = await tempDir();
      for (var i = 1; i <= 3; i++) {
        final z = await ZipOut.create(File('${root.path}/Кит $i.zip'));
        await z.addBytes('1.jpg', Uint8List(100 + i));
        await z.close();
      }
      await takeIn(app.vault, (await scanFolder(root))!, null, await tempDir());
      return app.vault.allNotes().single;
    });
    final l = chaptersOf(n);
    unawaited(
      Navigator.push<void>(
        t.element(find.byType(Scaffold).last),
        MaterialPageRoute(builder: (_) => ChaptersScreen(nodeId: n.id)),
      ),
    );
    await t.pumpAndSettle();
    await t.longPress(find.byKey(Key('chapter_${l[1].id}')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('chSave')));
    await t.pump();
    await _done(t);
    expect(s.saved.keys, ['Кит — Глава 2.cbz']);
    final was = await io(t, () => app.vault.readAttachment(l[1].att));
    expect(s.saved.values.single, was);

    s.saved.clear();
    BackgroundWork.instance.reset();
    await t.longPress(find.byKey(Key('chapter_${l[0].id}')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(Key('chapter_${l[2].id}')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('chSave')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('saveApart')));
    await t.pump();
    await _done(t);
    expect(s.saved.keys, ['Кит — Глава 1.cbz', 'Кит — Глава 3.cbz']);

    s.saved.clear();
    BackgroundWork.instance.reset();
    await t.tap(find.byKey(const Key('chaptersMenu')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('chaptersSave')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('saveTogether')));
    await t.pump();
    await _done(t);
    expect(s.saved.keys, ['Кит — 3 главы.zip']);
    final z = ZipDecoder().decodeBytes(s.saved.values.single);
    expect(z.files.map((f) => f.name), [
      '1 Глава 1.cbz',
      '2 Глава 2.cbz',
      '3 Глава 3.cbz',
    ]);
    expect(z.files[1].content, was);
    await t.pump(const Duration(seconds: 30));
  });

  testWidgets('chapters are given away; a reminder of a new one', (t) async {
    final (app, s) = await startApp(t);
    await setupVault(t);
    final n = await io(t, () async {
      final root = await tempDir();
      for (var i = 1; i <= 2; i++) {
        final z = await ZipOut.create(File('${root.path}/Кит $i.zip'));
        await z.addBytes('1.jpg', Uint8List(100 + i));
        await z.close();
      }
      await takeIn(app.vault, (await scanFolder(root))!, null, await tempDir());
      return app.vault.allNotes().single;
    });
    unawaited(
      Navigator.push<void>(
        t.element(find.byType(Scaffold).last),
        MaterialPageRoute(builder: (_) => ChaptersScreen(nodeId: n.id)),
      ),
    );
    await t.pumpAndSettle();
    await t.longPress(find.byKey(Key('chapter_${chaptersOf(n)[1].id}')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('chaptersPicked')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('chaptersShare')));
    for (var i = 0; i < 40 && s.shared.isEmpty; i++) {
      await pumpIo(t);
    }
    expect(s.shared.single.path, endsWith('/Кит — Глава 2.cbz'));

    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('chaptersMenu')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('chaptersRemind')));
    await t.pumpAndSettle();
    expect(find.text('Проверить новую главу'), findsOneWidget);
    await t.tap(find.text('ГОТОВО').last);
    await pumpIo(t);
    await t.pumpAndSettle();
    expect(n.reminder!.repeat, Repeat.week);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('parts of a book: a file of its own each, or one with contents', (
    t,
  ) async {
    final (app, s) = await startApp(t);
    await setupVault(t);
    final n = await make(t, app, [
      part('Начало', 'Раз & <два>.\nВторой абзац.'),
      part('', 'Середина.'),
      part('Глава 3', 'Конец.'),
    ]);
    await io(t, () async {
      final f = File('${(await tempDir()).path}/a.png');
      await writeImage(f.path, 0x336699);
      final a = await app.vault.addFileAttachment(
        n,
        f,
        kind: AttachmentKind.image,
        name: 'a.png',
      );
      final parts = n.sections;
      parts[0].blocks = [
        ...parts[0].blocks,
        Block(kind: BlockKind.image, ref: a.id),
      ];
      n.sections = parts;
      await app.vault.save(n);
    });
    await open(t, n);
    await t.ensureVisible(find.byKey(const Key('storySave')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('storySave')));
    await t.pumpAndSettle();
    expect(find.text('Выберите главы'), findsOneWidget);
    await t.tap(find.byKey(const Key('savePart_0')));
    await t.pump();
    await t.tap(find.byKey(const Key('savePart_2')));
    await t.pump();
    // The one between them at a tap.
    await t.tap(find.byKey(const Key('savePartsBetween')));
    await t.pump();
    expect(find.text('Скачать: 3 главы'), findsOneWidget);
    await t.tap(find.byKey(const Key('savePart_1')));
    await t.pump();
    await t.tap(find.byKey(const Key('savePartsGo')));
    await t.pump();
    await _done(t);
    expect(s.saved.keys, ['Клинок — 2 главы.epub']);
    final bytes = s.saved.values.single;
    // Not packed and first: so readers know the file.
    expect(utf8.decode(bytes.sublist(30, 58)), startsWith('mimetype'));
    final z = ZipDecoder().decodeBytes(bytes);
    // Readers of books need not know a .bmp: it is a real .jpg there.
    expect(z.files.map((f) => f.name), contains('OEBPS/p0.jpg'));
    expect(z.findFile('OEBPS/p0.jpg')!.content.take(3), [0xFF, 0xD8, 0xFF]);
    final book = readBook(Uint8List.fromList(bytes), name: 'a.epub');
    expect(book.text, contains('Раз & <два>.'));
    expect(book.text, contains('Конец.'));
    expect(book.text, isNot(contains('Середина.')));

    s.saved.clear();
    BackgroundWork.instance.reset();
    await io(
      t,
      () => saveParts(
        app.vault,
        s,
        n,
        {for (final x in n.sections) x.id},
        kind: 'txt',
        together: false,
      ),
    );
    expect(s.saved.keys, [
      'Клинок — 1 Начало.txt',
      'Клинок — Часть 2.txt',
      'Клинок — Глава 3.txt',
    ]);
    expect(
      utf8.decode(s.saved['Клинок — Часть 2.txt']!),
      'Часть 2\n\nСередина.',
    );
    // The volume is named though the part it begins with is not taken.
    s.saved.clear();
    await io(t, () async {
      final vol = Volume(name: 'Том 1');
      final parts = n.sections;
      for (final x in parts) {
        x.vol = vol.id;
      }
      n.sections = parts;
      setVolumes(n, [vol]);
      await app.vault.save(n);
      await saveParts(
        app.vault,
        s,
        n,
        {for (final x in parts.skip(1)) x.id},
        kind: 'txt',
        together: true,
      );
    });
    expect(
      utf8.decode(s.saved['Клинок — 2 главы.txt']!),
      startsWith('Клинок\n\n\nТом 1\nЧасть 2\n\nСередина.'),
    );
    s.saved.clear();
    await io(
      t,
      () => saveParts(
        app.vault,
        s,
        n,
        {n.sections.first.id},
        kind: 'pdf',
        together: true,
      ),
    );
    expect(s.saved.keys, ['Клинок — 1 Начало.pdf']);
    expect(ascii.decode(s.saved.values.single.sublist(0, 4)), '%PDF');
    s.failSave = 'нет места';
    await io(
      t,
      () => saveParts(
        app.vault,
        s,
        n,
        {n.sections.first.id},
        kind: 'txt',
        together: true,
      ),
    );
    expect(
      BackgroundWork.instance.tasks.last.result,
      'Не сохранилось: 1 (нет места)',
    );
    await t.pump(const Duration(seconds: 30));
  });
}
