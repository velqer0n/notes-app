import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/ui/widgets/attachments_view.dart';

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
}

/// A 1×1 picture.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);
