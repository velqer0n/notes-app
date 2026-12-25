import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/ui/widgets/attachments_view.dart';
import 'package:notty/ui/widgets/media_gallery.dart';
import 'package:notty/ui/widgets/note_media.dart';

import 'fakes.dart';
import 'helpers.dart';

Future<Node> _note(WidgetTester tester, List<String> names) async {
  final (app, _) = await startApp(tester);
  await setupVault(tester);
  final v = app.vault;
  return (await tester.runAsync(() async {
    final n = await v.createNode(NodeType.note, null, title: 'Бой');
    final dir = await tempDir();
    for (final (i, name) in names.indexed) {
      final f = File('${dir.path}/$i.png')..writeAsBytesSync(_png);
      await v.addFileAttachment(n, f, kind: AttachmentKind.image, name: name);
    }
    return n;
  }))!;
}

void _push(WidgetTester tester, Widget page) => unawaited(
  Navigator.push(
    tester.element(find.byType(Scaffold).first),
    MaterialPageRoute<void>(builder: (_) => page),
  ),
);

void main() {
  test('episode of a frame from its name', () {
    Attachment a(String name) =>
        Attachment(id: name, kind: AttachmentKind.image, name: name);
    expect(episodeOf(a('Серия 15 · 07:20')), 15);
    expect(episodeOf(a('Фото 3')), isNull);
  });

  testWidgets('many photos make a strip; «Все» opens them by episode', (
    tester,
  ) async {
    final n = await _note(tester, [
      'Серия 1 · 00:10',
      'Серия 1 · 00:20',
      'Серия 2 · 03:00',
      'Серия 2 · 04:00',
      'Серия 2 · 05:00',
    ]);
    _push(
      tester,
      Scaffold(
        body: SingleChildScrollView(
          child: AttachmentsView(node: n, readOnly: true),
        ),
      ),
    );
    await pumpIo(tester);
    await tester.pumpAndSettle();
    // Five do not fit a short grid: one strip with the count.
    expect(find.byKey(const Key('mediaStrip')), findsOneWidget);
    expect(find.text('5 фото'), findsOneWidget);

    await tester.tap(find.byKey(const Key('mediaAll')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(find.byType(NoteMediaScreen), findsOneWidget);
    expect(find.textContaining('Серия 1', findRichText: true), findsOneWidget);
    expect(find.textContaining('Серия 2', findRichText: true), findsOneWidget);
    // Only photos: no «Фото / Видео» choice.
    expect(find.byKey(const Key('mediaKind_all')), findsNothing);

    // A tap opens that photo among all of them.
    await tester.tap(find.byKey(Key('gridTile_${n.attachments[2].id}')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(find.text('3 / 5'), findsOneWidget);
  });

  testWidgets('a few photos stay a grid', (tester) async {
    final n = await _note(tester, ['a', 'b', 'c']);
    _push(tester, Scaffold(body: AttachmentsView(node: n, readOnly: true)));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('mediaStrip')), findsNothing);
  });

  testWidgets('viewer: thumbnails jump, a tap hides bars, pull down closes', (
    tester,
  ) async {
    final n = await _note(tester, ['a', 'b', 'c']);
    _push(
      tester,
      ImageViewer(node: n, images: n.attachments.toList(), initial: 0),
    );
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(find.text('1 / 3'), findsOneWidget);

    await tester.tap(find.byKey(const Key('viewerThumb_2')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(find.text('3 / 3'), findsOneWidget);

    final photo = find.byKey(Key('zoomPhoto_${n.attachments[2].id}'));
    await tester.tap(photo);
    // Waits out a possible double tap.
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('3 / 3'), findsNothing);
    expect(find.byKey(const Key('viewerThumbs')), findsNothing);

    await tester.drag(photo, const Offset(0, 300));
    await tester.pumpAndSettle();
    expect(find.byType(ImageViewer), findsNothing);
  });
}

/// A 1×1 picture.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);
