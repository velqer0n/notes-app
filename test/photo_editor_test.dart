import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/vault.dart';
import 'package:notty/editor/photo_edit.dart';
import 'package:notty/editor/photo_sets.dart';
import 'package:notty/ui/app_scope.dart';
import 'package:notty/ui/widgets/photo_gallery.dart';

import 'fakes.dart';

Future<Size> sizeOf(WidgetTester t, Vault v, String id) => io(t, () async {
  final c = await ui.instantiateImageCodec(await v.readAttachment(id));
  final i = (await c.getNextFrame()).image;
  return Size(i.width.toDouble(), i.height.toDouble());
});

/// Toasts and the draft timer run out.
Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 6; i++) {
    await pumpIo(t, rounds: 5);
    await t.pump(const Duration(seconds: 1));
  }
}

Future<(Vault, Node)> photos(WidgetTester tester, int count) async {
  tester.view.physicalSize = const Size(412, 892);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final (app, services) = await startApp(tester);
  await setupVault(tester);
  final v = app.vault;
  final n = await io(tester, () async {
    final n = await v.createNode(
      NodeType.note,
      null,
      title: 'Нимайя',
      template: 'character',
    );
    final ids = <String>[];
    for (var i = 0; i < count; i++) {
      final f = File('${(await services.tempDir()).path}/p$i.png');
      await writeImage(
        f.path,
        0x204060 + i * 0x602010,
        width: 300,
        height: 200,
      );
      ids.add(
        (await v.addFileAttachment(
          n,
          f,
          kind: AttachmentKind.image,
          name: 'Фото ${i + 1}',
        )).id,
      );
    }
    n.gallery = ids;
    await v.save(n);
    return n;
  });
  await tester.pumpAndSettle();
  return (v, n);
}

Future<void> openEditor(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('viewerEdit')));
  await pumpUntil(tester, find.byKey(const Key('editorCanvas')));
  await pumpIo(tester);
}

void main() {
  test('only cut and turned, or more than that', () {
    const cut = Rect.fromLTRB(0.1, 0, 0.9, 1);
    expect(const PhotoEdit(crop: cut, turns: 1, flip: true).onlyCut, isTrue);
    expect(const PhotoEdit(crop: cut, tilt: 2).onlyCut, isFalse);
    expect(const PhotoEdit(crop: cut, round: true).onlyCut, isFalse);
    expect(const PhotoEdit(crop: cut, frame: 0.1).onlyCut, isFalse);
    expect(const PhotoEdit(crop: cut, exact: Size(50, 50)).onlyCut, isFalse);
  });

  testWidgets('crop, undo, a draft that waits, replace, bring back', (
    tester,
  ) async {
    final (v, n) = await photos(tester, 1);
    final id = n.gallery.single;
    openGallery(tester.element(find.byType(Scaffold).last), n, 0);
    await pumpIo(tester);
    await openEditor(tester);

    // Nothing changed: leaving asks nothing.
    await tester.tap(find.byKey(const Key('editorClose')));
    await pumpIo(tester);
    expect(find.byKey(const Key('leaveKeep')), findsNothing);
    await openEditor(tester);

    await tester.tap(find.byKey(const Key('ratio_square')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('turnRight')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('editorUndo')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('editorClose')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('leaveKeep')));
    await pumpIo(tester);
    expect((await sizeOf(tester, v, id)), const Size(300, 200));

    await openEditor(tester);
    await tester.tap(find.byKey(const Key('editorSave')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('saveReplace')));
    await pumpUntil(tester, find.byKey(const Key('viewerMore')));
    await pumpIo(tester);
    expect((await sizeOf(tester, v, id)), const Size(200, 200));
    expect(n.attachments, hasLength(1));
    // Only cut: no pixel is packed anew with a loss.
    final asked =
        (tester.element(find.byType(Scaffold).last).services as FakeServices)
            .photoCuts;
    expect(asked.first.$1.width, closeTo(2 / 3, 0.01));
    expect(asked.first.$1.height, 1);
    expect(asked.last.$1, const Rect.fromLTWH(0, 0, 1, 1));

    // Opened again, it can still be changed from the whole photo.
    await openEditor(tester);
    await tester.ensureVisible(find.byKey(const Key('cropReset')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('cropReset')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('editorSave')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('saveFresh')));
    await pumpUntil(tester, find.text('2 / 2'));
    expect(n.gallery, hasLength(2));
    expect((await sizeOf(tester, v, n.gallery[1])), const Size(300, 200));

    // The first one: its original back.
    await settle(tester);
    await tester.drag(
      find.byKey(const Key('viewerPages')),
      const Offset(400, 0),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('viewerMore')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('viewerRevert')));
    // Written by the real clock: a busy machine takes longer.
    for (var i = 0; i < 40 && n.attachments.first.edited; i++) {
      await pumpIo(tester);
    }
    expect((await sizeOf(tester, v, id)), const Size(300, 200));
    expect(n.attachments.first.edited, isFalse);
    await settle(tester);
  });

  testWidgets('a drag crops; two fingers zoom and do not draw', (tester) async {
    final (v, n) = await photos(tester, 1);
    openGallery(tester.element(find.byType(Scaffold).last), n, 0);
    await pumpIo(tester);
    await openEditor(tester);
    final box = tester.getRect(find.byKey(const Key('editorCanvas')));
    // The whole photo with a margin of 20 at the sides.
    final w = box.width - 40, h = w * 2 / 3;
    final corner = box.center + Offset(w / 2, h / 2);
    await tester.dragFrom(corner, Offset(-w / 2, -h / 2));
    await tester.pumpAndSettle();
    expect(find.text('150 × 100'), findsOneWidget);

    await tester.tap(find.byKey(const Key('tool_draw')));
    await tester.pumpAndSettle();
    final mid = tester.getCenter(find.byKey(const Key('editorCanvas')));
    final a = await tester.startGesture(mid - const Offset(20, 0));
    final b = await tester.startGesture(mid + const Offset(20, 0), pointer: 7);
    await a.moveBy(const Offset(-40, 0));
    await b.moveBy(const Offset(40, 0));
    await tester.pump();
    await b.up();
    await a.moveBy(const Offset(0, 60));
    await a.up();
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.fit_screen), findsOneWidget);
    // One step only: the crop.
    await tester.tap(find.byKey(const Key('editorUndo')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('editorClose')));
    await pumpIo(tester);
    expect(find.byKey(const Key('leaveKeep')), findsNothing);
    expect(v.media.trash, isEmpty);
    await settle(tester);
  });

  testWidgets('mosaic and blur have a button of their own', (tester) async {
    final (_, n) = await photos(tester, 1);
    openGallery(tester.element(find.byType(Scaffold).last), n, 0);
    await pumpIo(tester);
    await openEditor(tester);
    await tester.tap(find.byKey(const Key('tool_draw')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pen_mosaic')), findsNothing);
    final hide = find.byKey(const Key('tool_hide'));
    await tester.ensureVisible(hide);
    await tester.pumpAndSettle();
    await tester.tap(hide);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pen_mosaic')), findsOneWidget);
    expect(find.byKey(const Key('pen_blur')), findsOneWidget);
    expect(find.byKey(const Key('pen_pen')), findsNothing);
    final c = find.byKey(const Key('editorCanvas'));
    await tester.dragFrom(
      tester.getCenter(c) - const Offset(40, 0),
      const Offset(80, 0),
    );
    await tester.pumpAndSettle();
    // It can be taken back: something was covered.
    await tester.tap(find.byKey(const Key('editorUndo')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('editorClose')));
    await pumpIo(tester);
    expect(find.byKey(const Key('leaveKeep')), findsNothing);
    await settle(tester);
  });

  testWidgets('the frame fills the screen; numbers are typed', (tester) async {
    final (_, n) = await photos(tester, 1);
    openGallery(tester.element(find.byType(Scaffold).last), n, 0);
    await pumpIo(tester);
    await openEditor(tester);
    final canvas = find.byKey(const Key('editorCanvas'));
    String size() =>
        tester.widget<Text>(find.byKey(const Key('cropSize'))).data!;
    final box = tester.getRect(canvas);
    final w = box.width - 40, h = w * 2 / 3;
    Offset corner() => box.center + Offset(w / 2, h / 2);
    await tester.dragFrom(corner(), Offset(-w / 2, -h / 2));
    await tester.pumpAndSettle();
    expect(size(), '150 × 100');
    // The half came as large as the whole was: its corner is there again.
    await tester.dragFrom(corner(), Offset(-w / 2, -h / 2));
    await tester.pumpAndSettle();
    expect(size(), '75 × 50');

    // The photo moves under the frame, the size stays.
    await tester.dragFrom(box.center, const Offset(-60, -40));
    await tester.pumpAndSettle();
    expect(size(), '75 × 50');

    // Two fingers together: more of the photo in the same frame.
    final a = await tester.startGesture(box.center - const Offset(100, 0));
    final b = await tester.startGesture(
      box.center + const Offset(100, 0),
      pointer: 7,
    );
    await a.moveBy(const Offset(50, 0));
    await b.moveBy(const Offset(-50, 0));
    await tester.pump();
    await a.up();
    await b.up();
    await tester.pumpAndSettle();
    final wide = int.parse(size().split(' ').first);
    expect(wide, greaterThan(100));

    // A side held at the edge of the screen goes on by itself.
    final g = await tester.startGesture(corner());
    await g.moveBy(const Offset(5, 0));
    await g.moveBy(const Offset(13, 0));
    for (var i = 0; i < 200; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    await g.up();
    await tester.pumpAndSettle();
    expect(int.parse(size().split(' ').first), greaterThan(wide + 40));

    await tester.tap(find.byKey(const Key('crop_tilt')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('type_Наклон')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('typeValue')), '7,5');
    await tester.tap(find.byKey(const Key('typeSign')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('typeDone')));
    await tester.pumpAndSettle();
    expect(find.text('-7.5°'), findsOneWidget);
    await tester.tap(find.byKey(const Key('stepMore')));
    await tester.pumpAndSettle();
    expect(find.text('-7.4°'), findsOneWidget);
    await tester.tap(find.byKey(const Key('editorUndo')));
    await tester.pumpAndSettle();
    expect(find.text('-7.5°'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('crop_tall')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('crop_tall')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('type_Перспектива по высоте')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('typeValue')), '-340');
    await tester.tap(find.byKey(const Key('typeDone')));
    await tester.pumpAndSettle();
    // More than there is becomes the most there is.
    expect(find.text('-100'), findsOneWidget);
    await settle(tester);
  });

  testWidgets('straight by corners and by a line, own size, two taps', (
    tester,
  ) async {
    final (_, n) = await photos(tester, 1);
    openGallery(tester.element(find.byType(Scaffold).last), n, 0);
    await pumpIo(tester);
    await openEditor(tester);
    final canvas = find.byKey(const Key('editorCanvas'));
    String size() =>
        tester.widget<Text>(find.byKey(const Key('cropSize'))).data!;
    Future<void> tap(String key) async {
      await tester.ensureVisible(find.byKey(Key(key)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key(key)));
      await tester.pumpAndSettle();
    }

    await tap('cropQuad');
    // Given up: as it was.
    await tap('quadOff');
    expect(size(), '300 × 200');
    await tap('cropQuad');
    var box = tester.getRect(canvas);
    final w = box.width - 40, h = w * 2 / 3;
    await tester.dragFrom(
      box.center + Offset(-w * 0.38, -h * 0.38),
      Offset(w * 0.18, h * 0.18),
    );
    await tester.pumpAndSettle();
    await tap('quadDone');
    expect(size(), isNot('300 × 200'));
    await tester.tap(find.byKey(const Key('editorUndo')));
    await tester.pumpAndSettle();
    expect(size(), '300 × 200');

    // A line that falls to the right by 5.7 degrees becomes level.
    await tap('cropLevel');
    box = tester.getRect(canvas);
    await tester.dragFrom(box.center, const Offset(100, 10));
    await tester.pumpAndSettle();
    expect(find.text('-5.7°'), findsOneWidget);

    await tap('crop_ratio');
    await tap('ownSize');
    await tester.enterText(find.byKey(const Key('sizeWide')), '100');
    await tester.enterText(find.byKey(const Key('sizeTall')), '400');
    await tester.pump();
    await tap('sizeFields');
    expect(size(), '100 × 400');

    await tap('tool_frame');
    await tap('field_1:1');
    await tap('fieldPlain');
    final c = tester.getCenter(canvas);
    await tester.tapAt(c);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(c);
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.fit_screen), findsOneWidget);
    await settle(tester);
  });

  testWidgets('a collage of three and one look for all', (tester) async {
    final (v, n) = await photos(tester, 3);
    final ctx = tester.element(find.byType(Scaffold).last);
    final items = [for (final a in n.attachments) (n, a)];
    unawaited(makeCollage(ctx, items));
    await pumpUntil(tester, find.byKey(const Key('collageBoard')));
    await pumpIo(tester, rounds: 10);
    if (Platform.environment['NOTTY_SHOTS'] case final dir?) {
      final ro = tester.binding.renderViews.first;
      await tester.runAsync(() async {
        final img = await (ro.debugLayer! as OffsetLayer).toImage(
          ro.paintBounds,
        );
        final b = await img.toByteData(format: ui.ImageByteFormat.png);
        File('$dir/collage.png').writeAsBytesSync(b!.buffer.asUint8List());
      });
    }
    await tester.tap(find.byKey(const Key('layout_1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('collageSave')));
    await pumpIo(tester, rounds: 200);
    expect(n.gallery, hasLength(4));
    expect(await sizeOf(tester, v, n.gallery[1]), const Size(2400, 2400));

    unawaited(lookForAll(ctx, items));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const Key('look_Ч/Б')),
      100,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.ensureVisible(find.byKey(const Key('look_Ч/Б')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('look_Ч/Б')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('saveReplace')));
    // Three pictures one after another: a busy computer takes its time.
    for (var i = 0; i < 10; i++) {
      await pumpIo(tester, rounds: 100);
      if (n.attachments.every((a) => a.orig != null)) break;
    }
    expect(n.attachments.where((a) => a.orig != null), hasLength(3));
    final edit = await io(tester, () => v.readEdit(items.first.$2.id));
    expect(PhotoEdit.fromJson(edit!).look.filter, 'Ч/Б');
    await settle(tester);
  });

  test('a strip shows every photo whole', () {
    for (final down in [true, false]) {
      final (l, ratio) = collageStrip([2, 0.5, 1], down: down);
      for (final (i, shape) in [2, 0.5, 1].indexed) {
        expect(l[i].width * ratio / l[i].height, closeTo(shape, 1e-9));
      }
      expect(down ? l.last.bottom : l.last.right, closeTo(1, 1e-9));
    }
  });

  test('collages: every way fills the square, none twice', () {
    for (var n = 2; n <= collageMost; n++) {
      final all = collageLayouts(n);
      expect(all.length, greaterThan(1));
      for (final l in all) {
        expect(l, hasLength(n));
        expect(l.fold(0.0, (s, r) => s + r.width * r.height), closeTo(1, 1e-9));
      }
    }
  });
}
