import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/shrink_plan.dart';
import 'package:notty/services/background_work.dart';
import 'package:notty/ui/dialogs/note_info.dart';
import 'package:notty/ui/folder_shrink.dart';
import 'package:notty/ui/video_shrink.dart';

import 'fakes.dart';
import 'helpers.dart';

/// A PNG head saying [w]×[h], and then nothing much.
Uint8List _png(int w, int h, int bytes, {int fill = 7}) {
  final b = Uint8List(bytes)..fillRange(33, bytes, fill);
  b.setAll(0, [0x89, 0x50, 0x4E, 0x47, 13, 10, 26, 10, 0, 0, 0, 13]);
  b.setAll(12, 'IHDR'.codeUnits);
  ByteData.sublistView(b)
    ..setUint32(16, w)
    ..setUint32(20, h);
  return b;
}

void main() {
  test('what a photo would take, and which are left alone', () {
    const big = PhotoLook(4000, 3000, 'JPEG');
    final a = photoGuess(big, 6 << 20, 2048);
    expect(a, inInclusiveRange(200 << 10, 1200 << 10));
    // Hardly smaller when it keeps more of its points.
    expect(photoGuess(big, 6 << 20, 3000), greaterThan(a));
    expect(photoGuess(big, 6 << 20, 0), 0);
    // Light already.
    expect(photoGuess(const PhotoLook(1080, 1920, 'WebP'), 300000, 2048), 0);
    expect(photoGuess(const PhotoLook(2000, 1500, 'JPEG'), 90000, 2048), 0);
    // Moves, drawn by hand, a camera's raw file, a kind not measured.
    expect(
      photoGuess(
        const PhotoLook(4000, 3000, 'PNG', special: true),
        9 << 20,
        2048,
      ),
      0,
    );
    expect(photoGuess(PhotoLook.none, 9 << 20, 2048), 0);
    // The letters of a long picture stay as big as they are.
    expect(photoSideFor(1080, 9000, 2048), 9000);
    expect(photoSideFor(3000, 4000, 2048), 2048);
    expect(worthIt(10 << 20, 1 << 20), isFalse);
    expect(worthIt(1 << 20, 300 << 10), isTrue);
    expect(worthIt(100 << 10, 60 << 10), isFalse);
  });

  test('a photo that is more than a picture is told', () {
    expect(moreThanPicture(Uint8List.fromList('GIF89a'.codeUnits)), isTrue);
    expect(moreThanPicture(_png(10, 10, 200)), isFalse);
    expect(
      moreThanPicture(
        Uint8List.fromList([
          0xFF,
          0xD8,
          ...List.filled(90000, 0x4D),
          ...'MotionPhoto_Data'.codeUnits,
          1,
        ]),
      ),
      isTrue,
    );
  });

  testWidgets('a folder with folders inside is made lighter at once', (
    t,
  ) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    final (root, trip, few, a, b, light) = await io(t, () async {
      final d = await tempDir();
      Future<Attachment> put(Node n, String name, Uint8List bytes) async {
        final f = File('${d.path}/$name')..writeAsBytesSync(bytes);
        return v.addFileAttachment(
          n,
          f,
          kind: AttachmentKind.image,
          name: name,
        );
      }

      final root = await v.createNode(NodeType.folder, null, title: 'Архив');
      final deep = await v.createNode(
        NodeType.folder,
        root.id,
        title: 'Поездки',
      );
      final trip = await v.createNode(NodeType.note, deep.id, title: 'Горы');
      final few = await v.createNode(NodeType.note, root.id, title: 'Мелочь');
      final a = await put(trip, 'a.png', _png(4000, 3000, 3000000));
      final b = await put(trip, 'b.png', _png(4000, 3000, 2500000, fill: 8));
      final light = await put(few, 'small.png', _png(900, 900, 40000));
      // The same file in another note is counted once.
      await v.shareAttachmentTo(few, a);
      return (root, trip, few, a, b, light);
    });
    final (tree, locked) = shrinkTree(v, [root.id]);
    expect(locked, 0);
    expect(tree.single.files.map((f) => f.att.id).toSet(), {
      a.id,
      b.id,
      light.id,
    });
    expect(tree.single.files, hasLength(3));

    final context = t.element(find.byType(Scaffold).last);
    unawaited(openFolderShrink(context, [root.id]));
    await pumpUntil(t, find.textContaining('Сжать 2 · −'));
    // A few are really made first: the button waits for them.
    await pumpUntil(t, find.textContaining('Освободится ≈'));
    expect(find.text('Поездки'), findsOneWidget);
    // What gives next to nothing is folded away and not ticked.
    expect(find.text('Почти не уменьшатся: 1'), findsOneWidget);
    expect(find.text('Мелочь'), findsNothing);
    await t.ensureVisible(find.byKey(const Key('fshrinkRest')));
    await t.tap(find.byKey(const Key('fshrinkRest')));
    await t.pumpAndSettle();
    expect(find.text('Мелочь'), findsOneWidget);
    // Unticking a folder unticks all in it.
    final box = find.descendant(
      of: find.ancestor(
        of: find.text('Поездки'),
        matching: find.byType(ListTile),
      ),
      matching: find.byType(Checkbox),
    );
    await t.ensureVisible(box);
    await t.tap(box);
    await t.pumpAndSettle();
    expect(find.text('Ничего не отмечено'), findsOneWidget);
    await t.tap(box);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('fshrinkGo')));
    for (var i = 0; i < 400 && VideoShrinker.instance.running; i++) {
      await pumpIo(t, rounds: 5);
    }
    expect(
      BackgroundWork.instance.tasks.last.result,
      startsWith('Сжато: 2, освобождено'),
    );
    final now = v.get(trip.id)!.attachments;
    expect(now.map((x) => x.name), ['a.webp', 'b.webp']);
    expect(now.every((x) => x.size < 100000), isTrue);
    // Wherever else it stands it is the new one too.
    final other = v.get(few.id)!.attachments;
    expect(other.firstWhere((x) => x.id == a.id).name, 'a.webp');
    expect(other.firstWhere((x) => x.id == light.id).size, light.size);
    await t.pump(const Duration(seconds: 30));
    BackgroundWork.instance.reset();
  });

  testWidgets('the room of files as they were is told and given back', (
    t,
  ) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    final n = await io(t, () async {
      final d = await tempDir();
      final n = await v.createNode(NodeType.note, null, title: 'Глава');
      final was = File('${d.path}/a.zip')
        ..writeAsBytesSync(List.filled(3 << 20, 1));
      final now = File('${d.path}/b.zip')
        ..writeAsBytesSync(List.filled(2 << 20, 2));
      final a = await v.addFileAttachment(
        n,
        was,
        kind: AttachmentKind.file,
        name: 'a.zip',
      );
      await v.replaceEdited(n, a, now, name: 'a.zip');
      return v.get(n.id)!;
    });
    unawaited(showNoteInfo(t.element(find.byType(Scaffold).last), n));
    await pumpUntil(t, find.byKey(const Key('infoFormer')));
    expect(find.text('Прежние файлы: 3,0 МБ'), findsOneWidget);
    expect(find.text('2,0 МБ'), findsOneWidget);
    await t.ensureVisible(find.byKey(const Key('infoFormerDrop')));
    await t.tap(find.byKey(const Key('infoFormerDrop')));
    await t.pumpAndSettle();
    await t.tap(find.text('УБРАТЬ').last);
    await pumpUntil(t, find.text('2,0 МБ'));
    for (var i = 0; i < 5; i++) {
      await pumpIo(t);
    }
    await t.pumpAndSettle();
    expect(find.byKey(const Key('infoFormer')), findsNothing);
    expect(v.get(n.id)!.attachments.single.orig, isNull);
    await t.pump(const Duration(seconds: 30));
  });
}
