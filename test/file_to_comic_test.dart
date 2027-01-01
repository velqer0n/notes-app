import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/app_state.dart';
import 'package:notty/data/manga.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/page_zip.dart';
import 'package:notty/data/phone_folder.dart';
import 'package:notty/ui/manga/comic_cover.dart';
import 'package:image/image.dart' as img;
import 'package:notty/services/background_work.dart';
import 'package:notty/ui/share_in.dart';
import 'package:notty/services/platform_services.dart';

import 'fakes.dart';
import 'helpers.dart';
import 'story_widget_test.dart' show open;

Future<File> _zip(String name, [String page = 'jpg', int n = 3]) async {
  final f = File('${(await tempDir()).path}/$name');
  final z = await ZipOut.create(f);
  for (var i = 1; i <= n; i++) {
    await z.addBytes('$i.$page', Uint8List(100 + i));
  }
  await z.close();
  return f;
}

Future<Node> _note(
  WidgetTester t,
  AppState app,
  List<File> files, {
  String title = '',
}) => io(t, () async {
  final n = await app.vault.createNode(NodeType.note, null, title: title);
  for (final f in files) {
    await app.vault.addFileAttachment(n, f, kind: AttachmentKind.file);
  }
  return n;
});

Future<void> _done(WidgetTester t) async {
  final w = BackgroundWork.instance;
  for (var i = 0; i < 100 && (w.tasks.isEmpty || w.running); i++) {
    await pumpIo(t);
  }
  expect(w.running, isFalse);
  await pumpIo(t);
  await t.pumpAndSettle();
}

void main() {
  tearDown(BackgroundWork.instance.reset);

  test('chapters named in Latin letters, the site after them', () {
    final n = parseChapterName('kit-i-more-glava-1_[Some-Site.com]')!;
    expect((n.title, n.number, n.name), ('kit-i-more', '1', ''));
    expect(parseChapterName('kit tom 2 glava 5')!.volume, '2');
    final both = parseChapterName('kit-tom-2-glava-5')!;
    expect((both.title, both.volume, both.number), ('kit', '2', '5'));
    expect(parseChapterName('Кит глава 3 [конец]')!.name, isNotEmpty);
  });

  testWidgets('a file of a note becomes its comic, not kept twice', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final f = await io(t, () => _zip('Кит — Том 1 · Глава 1.zip'));
    final n = await _note(t, app, [f]);
    final id = n.attachments.single.id;
    await open(t, n);
    for (
      var i = 0;
      i < 20 && find.text('Сделать комиксом').evaluate().isEmpty;
      i++
    ) {
      await pumpIo(t);
    }
    expect(find.byKey(Key('comicRead_$id')), findsOneWidget);
    await t.ensureVisible(find.byKey(Key('comicMake_$id')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(Key('comicMake_$id')));
    await t.pump();
    await _done(t);
    final now = app.vault.get(n.id)!;
    expect((now.title, now.data['template']), ('Кит', 'title'));
    final c = chaptersOf(now).single;
    expect((c.volume, c.number, c.pages), ('1', '1', 3));
    expect(now.attachments.any((a) => a.id == id), isFalse);
    expect(find.byKey(const Key('chaptersCard')), findsOneWidget);
    // One chapter is here: no twelve circles under it.
    expect(find.byKey(const Key('episodeGrid')), findsNothing);
    await t.pump(const Duration(seconds: 30));
  });

  testWidgets('a note with words: asked where; the file stays when beside', (
    t,
  ) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final f = await io(t, () => _zip('Море 4.cbz'));
    final n = await _note(t, app, [f], title: 'Список');
    final id = n.attachments.single.id;
    await open(t, n);
    await pumpIo(t);
    await t.ensureVisible(find.byKey(Key('comicMake_$id')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(Key('comicMake_$id')));
    await pumpIo(t);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('comicBeside')));
    await t.pump();
    await _done(t);
    expect(n.data['template'], isNull);
    expect(n.attachments.single.id, id);
    final made = app.vault.allNotes().firstWhere((x) => x.title == 'Море');
    expect(chaptersOf(made).single.number, '4');
    await t.pump(const Duration(seconds: 30));
  });

  testWidgets('an archive of papers is no comic and leaves the note alone', (
    t,
  ) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final f = await io(t, () => _zip('Отчёты.zip', 'dat'));
    final n = await _note(t, app, [f]);
    final id = n.attachments.single.id;
    await open(t, n);
    for (var i = 0; i < 5; i++) {
      await pumpIo(t);
    }
    expect(find.byKey(Key('comicMake_$id')), findsNothing);
    // Asked for by hand all the same.
    await t.ensureVisible(find.text('Отчёты.zip'));
    await t.pumpAndSettle();
    await t.tap(
      find.descendant(
        of: find.ancestor(
          of: find.text('Отчёты.zip'),
          matching: find.byType(ListTile),
        ),
        matching: find.byIcon(Icons.more_vert),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('attComic')));
    await t.pump();
    await _done(t);
    expect((n.title, n.data['template'], n.data['kind']), ('', null, null));
    expect(n.attachments.single.id, id);
    expect(
      BackgroundWork.instance.tasks.last.result,
      startsWith('Страниц внутри не нашлось'),
    );
    await t.pump(const Duration(seconds: 30));
  });

  testWidgets('held: picked, and several become chapters at once', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final files = await io(
      t,
      () async => [
        for (final i in [1, 2, 3]) await _zip('Море $i.cbz', 'jpg', i + 2),
      ],
    );
    final n = await _note(t, app, files);
    final ids = [for (final a in n.attachments) a.id];
    await open(t, n);
    await pumpIo(t);
    await t.ensureVisible(find.text('Море 1.cbz'));
    await t.pumpAndSettle();
    await t.longPress(find.text('Море 1.cbz'));
    await pumpUntil(t, find.byKey(const Key('notePickBar')));
    await t.pumpAndSettle();
    expect(find.text('Выбрано 1'), findsOneWidget);
    await t.tap(find.byKey(Key('gridTile_${ids[2]}')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('notePickMore')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('notePick_chapters')));
    await t.pump();
    await _done(t);
    final now = app.vault.get(n.id)!;
    expect(chaptersOf(now).map((c) => c.number), ['1', '3']);
    expect(now.attachments.any((a) => a.id == ids[1]), isTrue);
    await t.pump(const Duration(seconds: 30));
  });

  testWidgets('comics that are shared go to the folder chosen', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final (f, folder) = await io(
      t,
      () async => (
        await _zip('Кит 1.cbz'),
        await app.vault.createNode(NodeType.folder, null, title: 'Полка'),
      ),
    );
    await t.pumpAndSettle();
    unawaited(
      receiveShared(
        t.element(find.byType(Scaffold).last),
        SharedData(files: [SharedFile(f.path, 'Кит 1.cbz', 'application/zip')]),
      ),
    );
    await pumpUntil(t, find.byKey(const Key('shareManga')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('shareManga')));
    await pumpUntil(t, find.byKey(const Key('phoneTo')));
    await t.pumpAndSettle();
    expect(find.text('Главная'), findsWidgets);
    await t.tap(find.byKey(const Key('phoneTo')));
    await t.pumpAndSettle();
    await t.tap(find.text('Полка').last);
    await t.pumpAndSettle();
    for (final s in ['ВЫБРАТЬ', 'СЮДА', 'ГОТОВО']) {
      if (find.text(s).evaluate().isNotEmpty) await t.tap(find.text(s).last);
      await t.pumpAndSettle();
    }
    await t.tap(find.byKey(const Key('phoneGo')));
    await t.pump();
    await _done(t);
    final made = app.vault.allNotes().firstWhere((x) => x.title == 'Кит');
    expect(made.parentId, folder.id);
    await t.pump(const Duration(seconds: 30));
  });

  testWidgets('a poster comes from long pages too, and once only', (t) async {
    final (app, s) = await startApp(t);
    await setupVault(t);
    await io(t, () async {
      final v = app.vault;
      // A page four times as tall as it is wide.
      final page = img.encodePng(img.Image(width: 60, height: 240));
      final f = File('${(await tempDir()).path}/a.zip');
      final z = await ZipOut.create(f);
      await z.addBytes('1.png', page);
      await z.close();
      final n = await v.createNode(
        NodeType.note,
        null,
        title: 'Кит',
        template: 'title',
      );
      n.data['kind'] = 'Манга';
      final got = await v.importFile(f);
      await putChapter(v, n, Chapter(id: 'c', number: '1'), got);
      await firstPageCover(v, n, await tempDir());
      expectSync(n.gallery, isEmpty);
      final day = n.updatedAt;
      expectSync(await coverComics(v, s), 1);
      expectSync(n.gallery, hasLength(1));
      expectSync(n.updatedAt, day);
      // Taken off by hand: not put back.
      await v.removeAttachment(n, n.gallery.single);
      expectSync(await coverComics(v, s), 0);
      expectSync(n.gallery, isEmpty);
    });
    await t.pump(const Duration(seconds: 30));
  });
}
