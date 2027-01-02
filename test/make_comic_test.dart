import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/manga.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/page_zip.dart';
import 'package:notty/data/phone_folder.dart' show sealed;
import 'package:notty/ui/manga/pages_screen.dart';
import 'package:notty/ui/widgets/note_media.dart';

import 'fakes.dart';

void main() {
  testWidgets('photos picked in a note of an author become a comic of theirs', (
    t,
  ) async {
    t.view
      ..physicalSize = const Size(1080, 2340)
      ..devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final (app, services) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    late Node folder, n;
    await io(t, () async {
      final dir = await services.tempDir();
      folder = await v.createNode(NodeType.folder, null, title: 'Авторы');
      n = await v.createNode(NodeType.note, folder.id, title: 'kano');
      for (var i = 0; i < 6; i++) {
        final f = await writeImage(
          '${dir.path}/a$i.png',
          0x203040 * (i + 1),
          width: 40 + i,
          height: 60,
        );
        await v.addFileAttachment(n, f, kind: AttachmentKind.image);
      }
    });
    final ids = [for (final a in n.attachments) a.id];
    unawaited(
      Navigator.push(
        t.element(find.byType(Scaffold).first),
        MaterialPageRoute<void>(
          builder: (_) => NoteMediaScreen(node: n, items: (x) => x.attachments),
        ),
      ),
    );
    await pumpUntil(t, find.byKey(Key('gridTile_${ids[5]}')));
    await t.pumpAndSettle();

    Future<void> pick(List<int> which) async {
      await t.longPress(find.byKey(Key('gridTile_${ids[which.first]}')));
      await t.pumpAndSettle();
      for (final i in which.skip(1)) {
        await t.tap(find.byKey(Key('gridTile_${ids[i]}')));
        await t.pumpAndSettle();
      }
      await t.tap(find.byKey(const Key('notePickMore')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('notePick_comic')));
      await t.pumpAndSettle();
    }

    Future<List<int>> widths(Node of, Chapter c) async {
      final out = <int>[];
      await io(t, () async {
        final z = await PageZip.open(sealed(v, c.att));
        for (final e in z.pages()) {
          out.add((await z.sizeOf(e))!.$1);
        }
      });
      return out;
    }

    // In the order they were picked, by the author the note is named after.
    await pick([4, 1, 2]);
    expect(
      t
          .widget<TextField>(find.byKey(const Key('about_author')))
          .controller!
          .text,
      'kano',
    );
    await t.enterText(find.byKey(const Key('about_title')), 'Дождь');
    await t.ensureVisible(find.byKey(const Key('aboutSave')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('aboutSave')));
    await pumpUntil(t, find.text('Комикс собран: страниц 3'));
    final comic = v.allNotes().singleWhere((x) => x.title == 'Дождь');
    expect(comic.parentId, folder.id);
    expect(comic.data['author'], 'kano');
    expect(comic.data['template'], 'title');
    expect(comic.gallery, hasLength(1));
    expect(await widths(comic, chaptersOf(comic).single), [44, 41, 42]);
    // The photos have stayed.
    expect(n.attachments, hasLength(6));
    await t.pump(const Duration(seconds: 12));
    await t.pumpAndSettle();

    // Two more as the next chapter; these leave the note, not for good.
    await pick([0, 5]);
    await t.tap(find.byKey(const Key('comicTake')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('comicExisting')));
    await t.pumpAndSettle();
    await t.tap(find.text('Дождь').last);
    await t.pumpAndSettle();
    await t.tap(find.text('ДОБАВИТЬ').last);
    await pumpUntil(t, find.textContaining('Глава добавлена: страниц 2'));
    expect(chaptersOf(comic), hasLength(2));
    final c = chaptersOf(comic).singleWhere((c) => c.number == '2');
    expect(await widths(comic, c), [40, 45]);
    expect([for (final a in n.attachments) a.id], ids.sublist(1, 5));
    expect(v.media.trash, hasLength(2));
    await t.pump(const Duration(seconds: 12));
    await t.pumpAndSettle();

    // Into a chapter that is there.
    await pick([3]);
    await t.ensureVisible(find.byKey(const Key('comicToChapter')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('comicToChapter')));
    await t.pumpAndSettle();
    await t.tap(find.text('Дождь').last);
    await t.pumpAndSettle();
    final at = chaptersOf(comic).indexWhere((x) => x.id == c.id);
    await t.tap(find.byKey(Key('intoChapter_$at')));
    await pumpUntil(t, find.byKey(const Key('pagesSave')));
    expect(find.textContaining('Добавлено в конец: 1 стр'), findsOneWidget);
    await t.tap(find.byKey(const Key('pagesSave')));
    await pumpUntil(t, find.textContaining('Глава сохранена'));
    Chapter now() => chaptersOf(comic).singleWhere((x) => x.id == c.id);
    expect(await widths(comic, now()), [40, 45, 43]);
    await t.pump(const Duration(seconds: 12));
    await t.pumpAndSettle();

    // A GIF of another note, after the first page; it stays one that moves.
    await io(t, () async {
      final f = File('${(await services.tempDir()).path}/b.gif')
        ..writeAsBytesSync(
          base64Decode(
            'R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7',
          ),
        );
      final other = await v.createNode(NodeType.note, null, title: 'Тори');
      await v.addFileAttachment(other, f, kind: AttachmentKind.image);
    });
    await t.pumpAndSettle();
    unawaited(
      openPages(t.element(find.byType(Scaffold).first), comic, now(), add: 0),
    );
    await pumpUntil(t, find.byKey(const Key('pagesFrom_note')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('pagesFrom_note')));
    await t.pumpAndSettle();
    await t.tap(find.text('Тори').last);
    await pumpUntil(t, find.byKey(const Key('photoOf_0')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('photoOf_0')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('photosTake')));
    await pumpUntil(t, find.byKey(const Key('pagesSave')));
    expect(
      find.textContaining('Добавлено после страницы 1: 1 стр'),
      findsOneWidget,
    );
    await t.tap(find.byKey(const Key('pagesSave')));
    await pumpUntil(t, find.textContaining('Глава сохранена'));
    expect(await widths(comic, now()), [40, 1, 45, 43]);
    var second = '';
    await io(t, () async {
      final z = await PageZip.open(sealed(v, now().att));
      second = z.pages()[1].name;
    });
    expect(second, endsWith('.gif'));
    await t.pump(const Duration(seconds: 12));
  });

  testWidgets('photos lying in a comic become its next chapter', (t) async {
    t.view
      ..physicalSize = const Size(1080, 2340)
      ..devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final (app, services) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    late Node n;
    await io(t, () async {
      final dir = await services.tempDir();
      n = await v.createNode(
        NodeType.note,
        null,
        title: 'Кано',
        template: 'title',
      );
      n.data['kind'] = 'Манга';
      setChapters(n, [Chapter(id: 'c', att: 'a', number: '1')]);
      for (var i = 0; i < 8; i++) {
        final f = await writeImage(
          '${dir.path}/a$i.png',
          0x203040 * (i + 1),
          width: 40 + i,
          height: 60,
        );
        await v.addFileAttachment(n, f, kind: AttachmentKind.image);
      }
      // As photos of a site came there: after the cover.
      n.gallery = [for (final a in n.attachments) a.id];
      await v.save(n);
    });
    final ids = [...n.gallery];
    unawaited(
      Navigator.push(
        t.element(find.byType(Scaffold).first),
        MaterialPageRoute<void>(
          builder: (_) => NoteMediaScreen(node: n, items: (x) => x.attachments),
        ),
      ),
    );
    await pumpUntil(t, find.byKey(Key('gridTile_${ids[5]}')));
    await t.pumpAndSettle();
    // Picking begins with a button, and all are picked with one more.
    await t.tap(find.byKey(const Key('mediaPick')));
    await t.pumpAndSettle();
    expect(find.text('Выберите'), findsOneWidget);
    await t.tap(find.byKey(const Key('notePickAll')));
    await t.pumpAndSettle();
    expect(find.text('Выбрано 8'), findsOneWidget);
    expect(find.text('В главу'), findsOneWidget);
    await t.tap(find.byTooltip('Отменить выбор'));
    await t.pumpAndSettle();

    await t.tap(find.byKey(const Key('mediaMore')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('mediaTape')));
    await pumpUntil(t, find.byKey(const Key('photoTape')));
    await pumpIo(t);
    expect(find.text('1 из 8'), findsOneWidget);
    Navigator.pop(t.element(find.byKey(const Key('photoTape'))));
    await t.pumpAndSettle();

    await t.tap(find.byKey(const Key('mediaMore')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('mediaChapter')));
    await t.pumpAndSettle();
    // Without the cover, and with the number that comes next.
    expect(find.text('Глава из фото: 7'), findsOneWidget);
    await t.ensureVisible(find.byKey(const Key('webSave')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('webSave')));
    await pumpUntil(t, find.textContaining('Глава добавлена: страниц 7'));
    expect([for (final c in chaptersOf(n)) c.number], ['1', '2']);
    expect(chaptersOf(n).last.pages, 7);
    expect(n.gallery, [ids.first]);
    expect(v.media.trash, hasLength(7));
    await t.pump(const Duration(seconds: 12));
  });
}
