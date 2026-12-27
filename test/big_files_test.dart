import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/events.dart';
import 'package:notty/data/models.dart';
import 'package:notty/ui/screens/place_screen.dart';
import 'package:notty/ui/widgets/attachments_view.dart';

import 'fakes.dart';
import 'helpers.dart';

void main() {
  test('fallen, he or she', () {
    for (final r in ['погиб', 'погибла', 'Погибла', 'погибли']) {
      expect(isDeadRole(r), isTrue, reason: r);
    }
    expect(isDeadRole('ранена'), isFalse);
    expect(isDeadRole(''), isFalse);
  });

  testWidgets('the biggest: a file opens itself, a note shows its files', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    late Attachment big;
    late Node many;
    await io(tester, () async {
      final dir = await tempDir();
      Future<Attachment> add(Node n, String name, int side) async =>
          v.addFileAttachment(
            n,
            await writeImage(
              '${dir.path}/$name',
              0x334455 + side,
              width: side,
              height: side,
            ),
            kind: AttachmentKind.image,
            name: name,
          );
      final one = await v.createNode(NodeType.note, null, title: 'Одна');
      many = await v.createNode(NodeType.note, null, title: 'Много');
      big = await add(one, 'большая.bmp', 60);
      for (var i = 0; i < 3; i++) {
        await add(many, 'малая $i.bmp', 50 + i);
      }
    });
    unawaited(
      Navigator.of(tester.element(find.byType(Scaffold).first)).push(
        MaterialPageRoute<void>(
          builder: (_) => const BigFilesScreen(kind: 'image'),
        ),
      ),
    );
    Future<void> turn() async {
      await pumpIo(tester);
      await tester.pumpAndSettle();
    }

    await turn();
    final first = find.descendant(
      of: find.byKey(const Key('bigFilesList')),
      matching: find.byType(ListTile),
    );
    expect(tester.widget<ListTile>(first.first).key, Key('big_${big.id}'));
    expect(find.textContaining('в заметке «Одна»'), findsOneWidget);
    await tester.tap(first.first);
    await turn();
    final viewer = tester.widget<ImageViewer>(find.byType(ImageViewer));
    expect(viewer.images[viewer.initial].id, big.id);
    Navigator.of(tester.element(find.byType(ImageViewer))).pop();
    await turn();

    // Together the small ones are more.
    await tester.tap(find.byKey(const Key('bigNotes')));
    await turn();
    final notes = find.descendant(
      of: find.byKey(const Key('bigNotesList')),
      matching: find.byType(ListTile),
    );
    expect(tester.widget<ListTile>(notes.first).key, Key('bigNote_${many.id}'));
    expect(find.text('фото: 3'), findsOneWidget);
    await tester.tap(notes.first);
    await turn();
    expect(find.byKey(const Key('bigNote')), findsOneWidget);
    expect(find.byKey(Key('big_${big.id}')), findsNothing);
    expect(first, findsNWidgets(3));
  });
}
