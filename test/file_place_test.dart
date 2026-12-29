import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/day_log.dart';
import 'package:notty/data/file_place.dart';
import 'package:notty/data/left_off.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/pdf_pages.dart' show PdfPlace;
import 'package:notty/data/story.dart';
import 'package:notty/ui/files/guest_screen.dart';
import 'package:notty/ui/story/reader_screen.dart';

import 'fakes.dart';
import 'helpers.dart';

void main() {
  testWidgets('a book file goes on from where it was left', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    late Node n;
    late Attachment book;
    await io(t, () async {
      final d = await tempDir();
      final f = File('${d.path}/Кит.md');
      await f.writeAsString(
        [
          for (var c = 1; c <= 3; c++) ...[
            '# Глава $c',
            for (var i = 0; i < 40; i++)
              'Кит плыл к берегу номер $c, волна $i.',
          ],
        ].join('\n\n'),
      );
      n = await v.createNode(NodeType.note, null, title: 'Книги');
      await v.addFileAttachment(
        n,
        f,
        kind: AttachmentKind.file,
        name: 'Кит.md',
      );
      book = n.attachments.single;
    });
    addRecent(v, n, file: book.id);
    expect(leftOff(v), isEmpty);

    final nav = t.element(find.byType(Scaffold).first);
    Future<ReaderScreen> open() async {
      unawaited(readOnce(nav, book, n));
      await pumpUntil(t, find.byType(ReaderScreen));
      await pumpIo(t);
      await t.pump(const Duration(seconds: 1));
      return t.widget(find.byType(ReaderScreen));
    }

    Future<void> close() async {
      Navigator.of(nav).popUntil((r) => r.isFirst);
      await t.pump(const Duration(seconds: 1));
      await pumpIo(t);
      await t.pump(const Duration(seconds: 5));
    }

    final guest = v.get((await open()).nodeId)!;
    final parts = storyParts(guest);
    expect(parts.length, 3);
    // As the reader itself keeps it.
    setPlace(guest, Place(parts[1].id, 7));
    setRead(guest, parts[0].id, true);
    keepFilePlace(v, guest);
    expect(FilePlace.read(n, book.id)!.said, 'часть 2 из 3');
    expect(leftOff(v).single.kind, 'Книга');
    expect(leftOff(v).single.where, 'часть 2 из 3');
    // The screen closed gives the place it saw: put again after it.
    await close();
    expect(v.get(guest.id), isNull);
    n.data['bookAt'][book.id]
      ..['n'] = 1
      ..['p'] = 7
      ..remove('q');

    final again = v.get((await open()).nodeId)!;
    expect(again.id, isNot(guest.id));
    expect(placeOf(again)!.part, storyParts(again)[1].id);
    expect(readParts(again), {storyParts(again)[0].id});
    expect(
      find.textContaining('берегу номер 2, волна', findRichText: true),
      findsWidgets,
    );

    // Read to the end: nothing to go on with, and it begins anew.
    for (final s in storyParts(again)) {
      setRead(again, s.id, true);
    }
    keepFilePlace(v, again);
    await close();
    expect(leftOff(v), isEmpty);
    final third = v.get((await open()).nodeId)!;
    expect(
      find.textContaining('берегу номер 1, волна', findRichText: true),
      findsWidgets,
    );
    expect(third.data['status'], isNotNull);
    await close();
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a PDF and a long sound left in the middle', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    late Node n;
    await io(t, () async {
      n = await v.createNode(NodeType.note, null, title: 'Файлы');
      n.attachments = [
        Attachment(id: 'pdf', name: 'Море.pdf', kind: AttachmentKind.file),
        Attachment(id: 'long', name: 'Глава.mp3', kind: AttachmentKind.audio),
        Attachment(id: 'song', name: 'Песня.mp3', kind: AttachmentKind.audio),
      ];
      await v.save(n);
    });
    v.media.resume.addAll({'long': 1200000, 'song': 40000});
    for (final a in n.attachments) {
      addRecent(v, n, file: a.id);
    }
    expect(
      [for (final x in leftOff(v)) '${x.kind} ${x.where}'],
      ['Звук с 20:00'],
    );
    const PdfPlace(page: 40, of: 210).write(n, 'pdf');
    expect(leftOff(v).last.where, 'страница 40 из 210');
    expect(leftOff(v).last.kind, 'PDF');
    const PdfPlace(page: 210, of: 210).write(n, 'pdf');
    expect(leftOff(v).length, 1);
    await pumpIo(t);
    await t.pumpWidget(const SizedBox());
  });
}
