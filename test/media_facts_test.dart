import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/ui/widgets/gallery_home.dart';
import 'package:notty/ui/widgets/media_gallery.dart';

import 'fakes.dart';
import 'helpers.dart';

/// The beginning of a PNG of [w] by [h]: enough to be measured.
List<int> _png(int w, int h, int id) => [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13, //
  ...'IHDR'.codeUnits, 0, 0, w >> 8, w & 255, 0, 0, h >> 8, h & 255, //
  8, 2, 0, 0, 0, id, 0, 0, 0,
];

void main() {
  testWidgets('photos of a comic, one and several, tell of themselves', (
    t,
  ) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    final n = (await t.runAsync(() async {
      final n = await v.createNode(NodeType.note, null, title: 'Кит');
      n.data['template'] = 'title';
      n.data['kind'] = 'manga';
      final dir = await tempDir();
      for (final (i, (w, h)) in [(800, 1200), (1600, 2400)].indexed) {
        final f = File('${dir.path}/Фото $i.png')
          ..writeAsBytesSync(_png(w, h, i));
        await v.addFileAttachment(
          n,
          f,
          kind: AttachmentKind.image,
          name: 'Фото $i.png',
        );
      }
      await v.save(n);
      return n;
    }))!;
    Future<void> settle() async {
      await pumpIo(t);
      await t.pumpAndSettle();
    }

    await settle();
    final ctx = t.element(find.byType(Scaffold).first);
    openGalleryScreen(ctx, n, pick: n.attachments.first);
    await settle();
    Future<void> facts() async {
      await t.tap(find.byKey(const Key('notePickMore')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('notePick_info')));
      await settle();
    }

    await facts();
    debugPrint('S0');
    expect(find.text('Фото 0.png'), findsWidgets);
    expect(find.textContaining('800 × 1200'), findsOneWidget);
    expect(find.textContaining('PNG'), findsOneWidget);
    Navigator.pop(t.element(find.textContaining('800 × 1200')));
    await settle();
    // Still picked.
    expect(find.text('Выбрано 1'), findsOneWidget);

    await t.tap(find.byKey(const Key('notePickAll')));
    await t.pumpAndSettle();
    await facts();
    debugPrint('S1');
    expect(find.text('фото: 2'), findsOneWidget);
    expect(find.text('от 800 × 1200 до 1600 × 2400'), findsOneWidget);
    Navigator.pop(t.element(find.byKey(const Key('mediaFacts'))));
    await settle();
    expect(find.text('Выбрано 2'), findsOneWidget);

    // The same in the gallery of everything.
    unawaited(
      Navigator.push<void>(
        t.element(find.byType(Scaffold).first),
        MaterialPageRoute(builder: (_) => const GalleryHome()),
      ),
    );
    await settle();
    await t.longPress(find.byKey(Key('gridTile_${n.attachments.first.id}')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('pickMore')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('pickInfo')));
    await settle();
    expect(find.textContaining('800 × 1200'), findsOneWidget);
  });
}
