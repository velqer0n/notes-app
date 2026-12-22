import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/vault.dart';
import 'package:notty/ui/widgets/attachments_view.dart';
import 'package:notty/ui/widgets/gallery_home.dart';
import 'package:notty/data/fights.dart';
import 'package:notty/ui/widgets/fight_view.dart';
import 'package:notty/ui/widgets/video_view.dart';

import 'fakes.dart';
import 'helpers.dart';

void main() {
  testWidgets('double tap zooms; a zoomed photo moves, the page stays', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final n = (await tester.runAsync(() async {
      final n = await v.createNode(NodeType.note, null, title: 'Фото');
      final dir = await tempDir();
      for (final name in ['a', 'b']) {
        final f = File('${dir.path}/$name.png')..writeAsBytesSync(_png);
        await v.addFileAttachment(n, f, kind: AttachmentKind.image);
      }
      return n;
    }))!;
    final images = n.attachments.toList();
    unawaited(
      Navigator.push(
        tester.element(find.byType(Scaffold).first),
        MaterialPageRoute<void>(
          builder: (_) => ImageViewer(node: n, images: images, initial: 0),
        ),
      ),
    );
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(find.text('1 / 2'), findsOneWidget);
    final photo = find.byKey(Key('zoomPhoto_${images[0].id}'));
    double scale() => tester
        .widget<InteractiveViewer>(
          find.descendant(of: photo, matching: find.byType(InteractiveViewer)),
        )
        .transformationController!
        .value
        .getMaxScaleOnAxis();

    // Double tap: zoomed in where tapped.
    await tester.tap(photo);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tap(photo);
    await tester.pumpAndSettle();
    expect(scale(), closeTo(2.5, 0.01));

    // A sideways drag moves the zoomed photo, the page does not turn.
    await tester.drag(photo, const Offset(-300, 0));
    await tester.pumpAndSettle();
    expect(find.text('1 / 2'), findsOneWidget);

    // Double tap again: back to the whole photo; now a swipe turns pages.
    await tester.tap(photo);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tap(photo);
    await tester.pumpAndSettle();
    expect(scale(), closeTo(1, 0.01));
    await tester.fling(photo, const Offset(-300, 0), 1500);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('2 / 2'), findsOneWidget);
  });

  testWidgets('a pinch zooms even when the first finger began a page turn', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final n = (await tester.runAsync(() => _note(app.vault, 'Фото', 2)))!;
    final ids = [for (final a in n.attachments) a.id];
    openImageViewer(tester.element(find.byType(Scaffold).first), n, ids, 0);
    await pumpIo(tester);
    await tester.pumpAndSettle();
    final photo = find.byKey(Key('zoomPhoto_${ids[0]}'));
    final c = tester.getCenter(photo);
    final one = await tester.startGesture(c + const Offset(60, 0));
    // Far enough for the page to take the finger.
    for (var i = 0; i < 4; i++) {
      await one.moveBy(const Offset(-20, 0));
      await tester.pump();
    }
    final two = await tester.startGesture(c + const Offset(40, 0));
    await tester.pump();
    for (var i = 0; i < 5; i++) {
      await one.moveBy(const Offset(-15, 0));
      await two.moveBy(const Offset(15, 0));
      await tester.pump();
    }
    await one.up();
    await two.up();
    await tester.pumpAndSettle();
    final k = tester
        .widget<InteractiveViewer>(
          find.descendant(of: photo, matching: find.byType(InteractiveViewer)),
        )
        .transformationController!
        .value
        .getMaxScaleOnAxis();
    // 60 px apart at first, 210 at the end.
    expect(k, closeTo(3.5, 0.1));
    expect(find.text('1 / 2'), findsOneWidget);
    expect(tester.getTopLeft(photo).dx, 0);
  });

  testWidgets('«Заметки»: where a photo stands, into one more and out', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final (a, b) = (await tester.runAsync(() async {
      final a = await _note(v, 'Ичиго', 1);
      return (a, await v.createNode(NodeType.note, null, title: 'Орихиме'));
    }))!;
    final id = a.attachments.single.id;
    openImageViewer(tester.element(find.byType(Scaffold).first), a, [id], 0);
    await pumpIo(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('viewerNotes')));
    await tester.pumpAndSettle();
    expect(find.text('В заметках: 1'), findsOneWidget);
    await tester.tap(find.byKey(const Key('mediaNoteAdd')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Орихиме'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('ДОБАВИТЬ').last);
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(find.text('В заметках: 2'), findsOneWidget);
    expect(b.gallery, [id]);
    // One file on the phone, once in the gallery.
    expect(v.store.filesDir.listSync(), hasLength(1));
    expect(eachOnce(allMedia(v)), hasLength(1));
    await tester.tap(find.byKey(Key('mediaNoteOut_${a.id}')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(a.attachments, isEmpty);
    expect(b.gallery, [id]);
    expect(v.store.filesDir.listSync(), hasLength(1));
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('a tap in the middle of a stage clip opens it full screen', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final n = (await tester.runAsync(() async {
      final n = await _note(app.vault, 'Бой', 1, video: true);
      n.phases = [
        FightPhase(title: 'Банкай', media: [n.attachments.single.id]),
      ];
      return n;
    }))!;
    unawaited(
      Navigator.push(
        tester.element(find.byType(Scaffold).first),
        MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            body: SingleChildScrollView(
              child: FightExtras(event: n, viewMode: true),
            ),
          ),
        ),
      ),
    );
    await pumpIo(tester);
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.byKey(Key('phaseVideo_${n.attachments.single.id}')));
    await pumpIo(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(VideoViewer), findsOneWidget);
  });
}

Future<Node> _note(Vault v, String title, int n, {bool video = false}) async {
  final x = await v.createNode(NodeType.note, null, title: title);
  final dir = await tempDir();
  for (var i = 0; i < n; i++) {
    final f = File('${dir.path}/$i.${video ? 'mp4' : 'png'}')
      ..writeAsBytesSync(_png);
    await v.addFileAttachment(
      x,
      f,
      kind: video ? AttachmentKind.video : AttachmentKind.image,
    );
  }
  return x;
}

/// A 1×1 picture.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);
