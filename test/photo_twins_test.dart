import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/manga.dart';
import 'package:notty/data/models.dart';
import 'package:notty/services/background_work.dart';
import 'package:notty/ui/manga/phone_folder_screen.dart';
import 'package:notty/ui/manga/photo_twins.dart';

import 'fakes.dart';

/// A drawing; [spot]: a variant of it with another thing in the middle.
Future<Uint8List> _draw(int seed, {double scale = 1, bool spot = false}) async {
  final r = ui.PictureRecorder();
  final c = Canvas(r)
    ..scale(scale)
    ..drawColor(Colors.white, BlendMode.src);
  var x = seed * 7919 + 13;
  int next(int m) => (x = (x * 1103515245 + 12345) & 0x7fffffff) ~/ 7 % m;
  for (var i = 0; i < 40; i++) {
    c.drawOval(
      Rect.fromLTWH(
        next(360).toDouble(),
        next(540).toDouble(),
        20.0 + next(120),
        20.0 + next(120),
      ),
      Paint()..color = Color(0xFF000000 | next(0xFFFFFF)),
    );
  }
  if (spot) {
    c.drawRect(
      const Rect.fromLTWH(180, 280, 40, 30),
      Paint()..color = Colors.pink,
    );
  }
  final im = await r.endRecording().toImage(
    (400 * scale).round(),
    (600 * scale).round(),
  );
  return (await im.toByteData(format: ui.ImageByteFormat.png))!.buffer
      .asUint8List();
}

void main() {
  testWidgets('a comic comes: its pages among the photos of a note are shown, '
      'and go to the bin when told so', (t) async {
    final (app, services) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    late Node heap, shut;
    late File cbz;
    late String lock;
    final ids = <String, String>{};
    await io(t, () async {
      final temp = await services.tempDir();
      Future<String> add(Node n, Uint8List b) async {
        final f = File('${temp.path}/${n.attachments.length}.png');
        await f.writeAsBytes(b);
        final got = await v.importFile(f);
        n.attachments.add(
          Attachment(
            id: got.id,
            kind: AttachmentKind.image,
            name: '${n.attachments.length}.png',
            size: got.size,
            createdAt: v.clock(),
          ),
        );
        await v.save(n);
        return got.id;
      }

      heap = await v.createNode(NodeType.note, null, title: 'Всё подряд');
      ids['small'] = await add(heap, await _draw(1, scale: .8));
      ids['same'] = await add(heap, await _draw(2));
      ids['fine'] = await add(heap, await _draw(3, scale: 2));
      ids['variant'] = await add(heap, await _draw(4, spot: true));
      ids['other'] = await add(heap, await _draw(9));
      final folder = await v.createNode(NodeType.folder, null, title: 'Замок');
      shut = await v.createNode(NodeType.note, folder.id, title: 'Тайна');
      await add(shut, await _draw(1));
      lock = folder.id;
      final a = Archive();
      for (var i = 1; i < 6; i++) {
        a.addFile(ArchiveFile.bytes('$i.png', await _draw(i)));
      }
      cbz = File('${temp.path}/Кит 1.cbz');
      await cbz.writeAsBytes(ZipEncoder().encode(a));
    });
    // Not in runAsync: the write before it was begun by the screen.
    var locked = false;
    unawaited(v.setFolderPassword(lock, '1234').then((_) => locked = true));
    for (var i = 0; i < 20 && !locked; i++) {
      await pumpIo(t);
    }
    v.relockFolders();
    Navigator.of(t.element(find.byType(Scaffold).first)).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            PhoneFolderScreen(parentId: null, given: [(cbz, 'Кит 1.cbz')]),
      ),
    );
    await pumpUntil(t, find.byKey(const Key('phoneGo')));
    await t.tap(find.byKey(const Key('phoneGo')));
    final work = BackgroundWork.instance;
    Node? came;
    for (var i = 0; i < 80 && came == null; i++) {
      await pumpIo(t);
      if (work.running) continue;
      came = v.everyNote.where((n) => chaptersOf(n).isNotEmpty).firstOrNull;
    }
    // Nobody asked yet: nothing is looked through by itself.
    expect(
      work.tasks.where((x) => x.title == 'Те же фото в заметках'),
      isEmpty,
    );
    unawaited(
      lookForPhotoTwins(services, v, [
        for (final c in chaptersOf(came!)) (came.id, c.id),
      ]),
    );
    for (
      var i = 0;
      i < 80 &&
          !work.tasks.any(
            (x) => x.action != null && x.actionLabel == 'ПОСМОТРЕТЬ',
          );
      i++
    ) {
      await pumpIo(t);
    }
    final task = work.tasks.firstWhere((x) => x.actionLabel == 'ПОСМОТРЕТЬ');
    expect(task.result, 'Найдено: 3 · «Всё подряд»');
    task.action!(t.element(find.byType(Scaffold).first));
    await pumpUntil(t, find.byType(PhotoTwinsScreen));
    await t.pumpAndSettle();
    expect(find.text('2 из 3'), findsOneWidget);
    expect(find.textContaining('чётче страницы'), findsOneWidget);
    expect(find.textContaining('Тайна'), findsNothing);
    // Nothing goes before it is told to.
    expect(heap.attachments, hasLength(5));
    await t.tap(find.byKey(const Key('twinsTake')));
    await pumpIo(t);
    await t.pumpAndSettle();
    expect(
      {for (final a in heap.attachments) a.id},
      {ids['fine'], ids['variant'], ids['other']},
    );
    expect(v.media.trash, hasLength(2));
    expect(shut.attachments, hasLength(1));
    final comic = v.allNotes().firstWhere((n) => chaptersOf(n).isNotEmpty);
    expect(chaptersOf(comic).single.pages, 5);
    await t.pump(const Duration(seconds: 12));
  });
}
