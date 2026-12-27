import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/ui/navigation.dart' show openNode;
import 'package:notty/ui/widgets/attachments_view.dart' show EncryptedImage;

import 'fakes.dart';

void main() {
  testWidgets('text from a photo goes into the note', (tester) async {
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final n = await io(tester, () async {
      final n = await v.createNode(NodeType.note, null, title: 'Чек');
      n.text = 'Покупки:';
      await v.save(n);
      return n;
    });
    await tester.pumpAndSettle();
    unawaited(openNode(tester.element(find.byType(Scaffold).first), n));
    await pumpIo(tester);
    await tester.pumpAndSettle();

    services.images.add(
      await io(
        tester,
        () => writeImage('${services.root.path}/p.bmp', 0xFFFFFF),
      ),
    );
    services.ocrText = 'Молоко 2 л\nХлеб';
    await tester.tap(find.byKey(const Key('bar_more')));
    await pumpIo(tester, rounds: 10);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('addOcr')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('ocrGallery')));
    await pumpUntil(tester, find.byKey(const Key('ocrText')));
    await tester.pumpAndSettle();
    expect(services.pickCompress.last, isFalse); // original for reading
    await tester.enterText(
      find.byKey(const Key('ocrText')),
      'Молоко 2 л\nХлеб белый',
    );
    await tester.tap(find.byKey(const Key('ocrInsert')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(v.get(n.id)!.text, 'Покупки:\n\nМолоко 2 л\nХлеб белый');
    expect(v.get(n.id)!.attachments, hasLength(1)); // photo kept
    final field = tester.widget<TextField>(
      find.byKey(const Key('contentField')),
    );
    expect(field.controller!.text, contains('Хлеб белый'));

    // Again from the photo already in the note, via the viewer.
    services.ocrText = 'Итого 900';
    await tester.tap(find.byType(EncryptedImage).first);
    await pumpIo(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('viewerMore')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('viewerOcr')));
    await pumpUntil(tester, find.byKey(const Key('ocrInsert')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('ocrInsert')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(v.get(n.id)!.text, endsWith('Итого 900'));
    expect(services.ocrFiles, hasLength(2));
  });
}
