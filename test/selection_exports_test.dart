import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/exported_packs.dart';
import 'package:notty/data/models.dart';
import 'package:notty/ui/dialogs/selection_info.dart';

import 'fakes.dart';
import 'helpers.dart';

void main() {
  test('an exported folder file is kept a day, the newest one only', () async {
    final app = await tempDir();
    final tmp = await tempDir();
    final a = File('${tmp.path}/Наруто.notty')..writeAsStringSync('old');
    await keepExport(app, 'f1', a);
    final b = File('${tmp.path}/Наруто.notty')..writeAsStringSync('new');
    final kept = await keepExport(app, 'f1', b);
    expect(kept.readAsStringSync(), 'new');
    expect(b.existsSync(), isFalse);
    final c = File('${tmp.path}/Блич.notty')..writeAsStringSync('x');
    await keepExport(app, 'f2', c);

    final now = DateTime.now();
    final list = await listExports(app, now: now);
    expect(list.map((p) => p.folderId).toSet(), {'f1', 'f2'});
    expect((await exportOf(app, 'f1'))!.name, 'Наруто.notty');

    // A day later both are gone, files and all.
    expect(
      await listExports(app, now: now.add(const Duration(hours: 25))),
      [isEmpty].first,
    );
    expect(Directory('${app.path}/exports').listSync(), isEmpty);
  });

  test('selection stats count inside folders: kinds, files, posters', () async {
    final (_, v) = await newVault();
    final dir = await tempDir();
    final f = await v.createNode(NodeType.folder, null, title: 'Аниме');
    final sub = await v.createNode(NodeType.folder, f.id, title: 'Старое');
    final t1 = await v.createNode(
      NodeType.note,
      f.id,
      title: 'Блич',
      template: 'title',
    );
    await v.createNode(
      NodeType.note,
      sub.id,
      title: 'Наруто',
      template: 'title',
    );
    final ch = await v.createNode(
      NodeType.note,
      sub.id,
      title: 'Ичиго',
      template: 'character',
    );
    final img = File('${dir.path}/p.png')
      ..writeAsBytesSync(List.filled(500, 1));
    final a = await v.addFileAttachment(t1, img, kind: AttachmentKind.image);
    t1.gallery = [a.id];
    await v.save(t1);
    final mp4 = File('${dir.path}/c.mp4')
      ..writeAsBytesSync(List.filled(800, 2));
    await v.addFileAttachment(ch, mp4, kind: AttachmentKind.video);
    final loose = await v.createNode(NodeType.note, null, title: 'Список');

    final s = await selectionStats(v, [f.id, loose.id, ch.id]);
    expect(s.folders, 2);
    expect(s.notes, 4); // Ичиго once, though picked and inside
    expect(s.kinds['Тайтл'], 2);
    expect(s.files[AttachmentKind.image]!.count, 1);
    expect(s.files[AttachmentKind.video]!.bytes, 800);
    expect(s.noPoster.map((n) => n.title), ['Наруто']);
    expect(s.heavy.first.$1.title, anyOf('Блич', 'Ичиго'));
    expect(s.fileBytes, greaterThan(1300));
  });

  testWidgets('«Сведения» for selected items and for a folder', (tester) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    await tester.runAsync(() async {
      final f = await v.createNode(NodeType.folder, null, title: 'Аниме');
      await v.createNode(NodeType.note, f.id, title: 'Блич', template: 'title');
      await v.createNode(NodeType.note, null, title: 'Заметка');
    });
    await pumpIo(tester);
    await tester.pumpAndSettle();

    await tester.longPress(find.text('Аниме'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('action_info')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('selectionInfo')), findsOneWidget);
    expect(find.text('Тайтлы без постера: 1'), findsOneWidget);
    await tester.tap(find.text('ЗАКРЫТЬ'));
    await tester.pumpAndSettle();

    await tester.longPress(find.text('Аниме'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('action_select')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('action_select')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Заметка'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('selMore')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('selInfo')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(find.text('Выбрано: 2'), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const Key('selNotes'))).data, '2');
  });
}
