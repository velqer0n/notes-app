import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/ui/navigation.dart' show openNode;

import 'fakes.dart';

void main() {
  testWidgets('photos tab: one grid, loose pictures, drag to reorder', (
    tester,
  ) async {
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final dir = services.root.path;
    final hero = await io(
      tester,
      () => v.createNode(
        NodeType.note,
        null,
        title: 'Кагуя',
        template: 'character',
      ),
    );
    final ids = <String>[];
    for (final (i, c) in [0xE57373, 0x64B5F6, 0x81C784].indexed) {
      final a = await io(tester, () async {
        final f = await writeImage('$dir/p$i.bmp', c);
        return v.addFileAttachment(hero, f, kind: AttachmentKind.image);
      });
      ids.add(a.id);
    }
    // Two in the gallery, the third only attached (from the bottom bar).
    hero.gallery = ids.take(2).toList();
    await io(tester, () => v.save(hero));
    await tester.pumpAndSettle();
    unawaited(openNode(tester.element(find.byType(Scaffold).first), hero));
    await pumpIo(tester);
    await tester.pumpAndSettle();

    await charTab(tester, 'photos');
    // All three counted and shown once, the loose one in the grid too.
    expect(find.text('Фото 3'), findsOneWidget);
    expect(find.text('3 фото'), findsOneWidget);
    for (var i = 0; i < 3; i++) {
      expect(find.byKey(Key('galleryThumb_$i')), findsOneWidget);
    }

    // «Порядок»: drag the last onto the first — it becomes the main one.
    await tester.ensureVisible(find.byKey(const Key('photoOrder')));
    await tester.tap(find.byKey(const Key('photoOrder')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('galleryThumb_2')));
    final g = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('galleryThumb_2'))),
    );
    await tester.pump(const Duration(milliseconds: 400));
    await g.moveTo(tester.getCenter(find.byKey(const Key('galleryThumb_0'))));
    await tester.pump();
    await g.up();
    await pumpIo(tester);
    await tester.pumpAndSettle();
    final now = v.get(hero.id)!;
    expect(now.gallery, [ids[2], ids[0], ids[1]]);
    expect(now.data['photoId'], ids[2]);
  });
}
