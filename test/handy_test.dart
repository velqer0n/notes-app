import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/day_log.dart';
import 'package:notty/data/models.dart';
import 'package:notty/services/background_work.dart';
import 'package:notty/ui/alike_added.dart';
import 'package:notty/ui/dialogs/dialogs.dart';
import 'package:notty/ui/media_add.dart';
import 'package:notty/ui/widgets/work_bar.dart';

import 'fakes.dart';
import 'helpers.dart';

Finder key(String k) => find.byKey(Key(k));

/// A drawing of its own; [eyes]: a small thing in it is another.
Future<Uint8List> _drawing(
  int seed, {
  int side = 400,
  bool eyes = false,
}) async {
  final rec = ui.PictureRecorder();
  final c = Canvas(rec)..scale(side / 400);
  c.drawColor(const Color(0xFFF0E8E0), BlendMode.src);
  for (var i = 0; i < 9; i++) {
    final x = (seed * 71 + i * 97) % 360, y = (seed * 37 + i * 131) % 360;
    c.drawCircle(
      Offset(x + 20.0, y + 20.0),
      18.0 + (seed + i * 13) % 50,
      Paint()
        ..color = Color(0xFF000000 | (seed * 7919 + i * 1234577) % 0xFFFFFF),
    );
  }
  if (eyes) {
    c.drawRect(
      const Rect.fromLTWH(190, 190, 14, 14),
      Paint()..color = const Color(0xFF00FF00),
    );
  }
  final im = await rec.endRecording().toImage(side, side);
  final d = await im.toByteData(format: ui.ImageByteFormat.png);
  return d!.buffer.asUint8List();
}

void main() {
  tearDown(BackgroundWork.instance.reset);

  testWidgets('heavy work goes one after another, in an order that can be '
      'changed', (t) async {
    final (_, s) = await startApp(t);
    await setupVault(t);
    final w = BackgroundWork.instance;
    final did = <String>[];
    WorkTask job(String name, int pages) {
      final task = w.start(s, name);
      unawaited(() async {
        for (var i = 0; i < pages; i++) {
          await w.turn(task);
          if (task.stopping) break;
          did.add('$name$i');
          w.update(task, line: 'страница $i');
          await Future<void>.delayed(const Duration(seconds: 1));
        }
        w.finish(task, result: task.stopping ? 'Остановлено' : 'Готово');
      }());
      return task;
    }

    final a = job('А', 5), b = job('Б', 2), c = job('В', 9);
    final light = w.start(s, 'Загрузка');
    await t.pump(const Duration(milliseconds: 1500));
    expect(did, ['А0', 'А1']);
    expect((a.waiting, b.waiting, c.waiting), (false, true, true));
    expect(b.line, 'Ждёт очереди');
    // What is not heavy waits for no one.
    expect(w.queue, [a, b, c]);
    w.finish(light);
    w.dismiss(light);
    await t.pump();
    // The bar tells of what goes, not of what waits.
    expect(
      find.descendant(of: key('workBar'), matching: find.textContaining('А')),
      findsOneWidget,
    );

    await t.tap(key('workOpen'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    did.clear();
    await t.tap(key('workNow_1'));
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    // Б to its end, then А from where it stood.
    expect(did.first, 'Б0');
    expect(did.where((x) => x.startsWith('Б')), ['Б0', 'Б1']);
    expect(did.last, startsWith('А'));
    expect(did, isNot(contains('А0')));
    // A stopped one lets go at once, though it was waiting.
    w.stop(c);
    await t.pump();
    expect(c.running, false);
    expect(did.any((x) => x.startsWith('В')), false);
    await t.pump(const Duration(seconds: 9));
    expect(w.running, false);
    WorkBar.resetShown();
  });

  testWidgets('photos like those here are told of after adding', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    late Node old, now, secret;
    late List<File> files;
    await io(t, () async {
      old = await v.createNode(NodeType.note, null, title: 'Старое');
      now = await v.createNode(NodeType.note, null, title: 'Новое');
      final shut = await v.createFolder(null, 'Тайная');
      secret = await v.createNode(NodeType.note, shut.id, title: 'Тайна');
      final dir = await tempDir();
      Future<File> put(String name, Uint8List b) async =>
          File('${dir.path}/$name')..writeAsBytesSync(b);
      for (final (i, n) in [(1, old), (2, old), (5, secret)]) {
        final a = await v.addFileAttachment(
          n,
          await put('$i.png', await _drawing(i)),
          kind: AttachmentKind.image,
        );
        expect2(a.hasBlob, true);
      }
      files = [
        // Smaller, the same.
        await put('a.png', await _drawing(1, side: 300)),
        // Another variant.
        await put('b.png', await _drawing(2, eyes: true)),
        // Never seen.
        await put('c.png', await _drawing(3)),
        // Only behind a password.
        await put('d.png', await _drawing(5, side: 300)),
      ];
      unawaited(v.setFolderPassword(shut.id, 'xyzt'));
    });
    await pumpIo(t, rounds: 15);
    unawaited(
      addFilesTo(
        t.element(find.byType(Scaffold).first),
        now,
        files,
        as: [for (final _ in files) AttachmentKind.image],
      ),
    );
    await pumpUntil(t, find.text('Похожих на уже имеющиеся: 2'));
    expect(find.text('Из них та же картинка: 1'), findsOneWidget);
    await t.tap(key('workAction'));
    await pumpIo(t);
    await t.pump(const Duration(milliseconds: 400));
    expect(find.byType(AlikeAddedScreen), findsOneWidget);
    expect(find.text('Та же картинка'), findsOneWidget);
    expect(now.attachments.length, 4);
    final copy = now.attachments.first;
    await t.tap(key('alikeDrop_${copy.id}'));
    await pumpIo(t);
    expect(now.attachments.length, 3);
    expect(old.attachments.length, 2);
    expect(v.media.trash.single.attachment.id, copy.id);
    await t.scrollUntilVisible(find.text('Другой вариант'), 100);
    // The variant goes to where the one before it is, and back.
    final variant = now.attachments.first;
    await t.ensureVisible(key('alikeMove_${variant.id}'));
    await t.pump();
    await t.tap(key('alikeMove_${variant.id}'));
    await pumpIo(t);
    expect(old.attachments.map((a) => a.id), contains(variant.id));
    expect(now.attachments.length, 2);
    await t.pump(const Duration(milliseconds: 500));
    await t.tap(find.text('ОТМЕНИТЬ').last);
    await pumpIo(t);
    expect(old.attachments.length, 2);
    expect(now.attachments.length, 3);
    await t.pump(const Duration(seconds: 12));
    await pumpIo(t);
  });

  testWidgets('the last folders are offered first', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    final ids = <String>[];
    late Node shut;
    await io(t, () async {
      for (final n in ['Один', 'Два', 'Три', 'Четыре']) {
        ids.add((await v.createFolder(null, n)).id);
      }
      shut = await v.createFolder(null, 'Тайная');
    });
    unawaited(v.setFolderPassword(shut.id, 'xyzt'));
    await pumpIo(t, rounds: 15);
    keepFolder(v, shut.id);
    expect(v.log.folders, isEmpty);
    final c = t.element(find.byType(Scaffold).first);
    (bool, String?)? got;
    Future<void> ask() async {
      got = null;
      unawaited(pickFolder(c, v).then((r) => got = r));
      await t.pumpAndSettle();
    }

    for (final id in ids) {
      await ask();
      await t.tap(key('pick_$id'));
      await t.pumpAndSettle();
      await t.tap(key('folderHere'));
      await t.pumpAndSettle();
      expect(got, (true, id));
    }
    await ask();
    expect(key('pickLast_${ids[0]}'), findsNothing);
    await t.tap(key('pickLast_${ids[2]}'));
    await t.pumpAndSettle();
    expect(got, (true, ids[2]));
    expect(DayLog.fromJson(v.log.toJson()).folders.first, ids[2]);

    // The folder of the author goes before them, not one behind a password.
    late Node work;
    await io(t, () async {
      v.get(ids[0])!.data['author'] = 'Tori';
      await v.save(v.get(ids[0])!);
      shut.data['author'] = 'Tori';
      await v.save(shut);
      work = await v.createNode(NodeType.note, null, title: 'Кит');
      work.data['author'] = 'tori';
      await v.save(work);
    });
    unawaited(pickFolder(c, v, moving: {work.id}));
    await t.pumpAndSettle();
    expect(key('pickLast_${shut.id}'), findsNothing);
    expect(
      t.getTopLeft(key('pickLast_${ids[0]}')).dx,
      lessThan(t.getTopLeft(key('pickLast_${ids[2]}')).dx),
    );
    await t.tap(find.text('ОТМЕНА'));
    await t.pumpAndSettle();
  });
}

void expect2(Object? a, Object? b) {
  if (a != b) throw StateError('$a, not $b');
}
