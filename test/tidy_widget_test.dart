import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/manga.dart';
import 'package:notty/data/models.dart';
import 'package:notty/ui/drawer_items.dart';
import 'package:notty/ui/widgets/similar_media.dart';

import 'fakes.dart';
import 'helpers.dart';

Future<void> _settle(WidgetTester t) async {
  await pumpIo(t);
  await t.pumpAndSettle();
}

BuildContext _top(WidgetTester t) => t.element(find.byType(Scaffold).last);

Future<void> _menu(WidgetTester t, String id) async {
  drawerItems.firstWhere((d) => d.id == id).open(_top(t));
  await _settle(t);
}

void main() {
  testWidgets('sorting: a status, «так и надо», deleting; then the log', (
    t,
  ) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    final (n, f) = await io(t, () async {
      final f = await v.createFolder(null, 'Аниме');
      final n = await v.createNode(
        NodeType.note,
        null,
        title: 'Кит',
        template: 'title',
      );
      setChapters(n, [
        Chapter(id: '1', number: '1', att: 'a'),
        Chapter(id: '4', number: '4', att: 'b'),
      ]);
      await v.save(n);
      await v.createNode(NodeType.note, f.id, title: 'Пустая');
      return (n, f);
    });
    await _menu(t, 'tidy');
    expect(find.text('Без папки 1'), findsOneWidget);
    await t.tap(find.byKey(const Key('tidy_status')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(Key('tidyStatus_${n.id}_Хочу')));
    await _settle(t);
    expect(n.data['status'], 'Хочу');
    expect(find.byKey(const Key('tidy_status')), findsNothing);
    await t.tap(find.byKey(const Key('tidy_gaps')));
    await t.pumpAndSettle();
    expect(find.textContaining('нет глав: 2–3'), findsOneWidget);
    await t.tap(find.byKey(Key('tidyFine_${n.id}')));
    await _settle(t);
    expect(find.byKey(const Key('tidy_gaps')), findsNothing);
    // Into a folder from here, seen in the log and taken back there.
    await t.tap(find.byKey(const Key('tidy_loose')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(Key('tidyMove_${n.id}')));
    await _settle(t);
    await t.tap(find.text('Аниме').last);
    await _settle(t);
    await t.tap(find.text('СЮДА'));
    await _settle(t);
    expect(n.parentId, f.id);
    await _menu(t, 'done');
    expect(find.text('Перенос в «Аниме»: Кит'), findsOneWidget);
    await t.tap(find.byKey(const Key('logBack_0')));
    await _settle(t);
    expect(n.parentId, isNull);
    expect(find.textContaining('возвращено'), findsOneWidget);
    // Messages go away by themselves.
    await t.pump(const Duration(seconds: 12));
  });

  testWidgets('the same file twice: one is kept, both notes still show it', (
    t,
  ) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    final (a, b) = await io(t, () async {
      final d = await tempDir();
      final a = await v.createNode(NodeType.note, null, title: 'А');
      final b = await v.createNode(NodeType.note, null, title: 'Б');
      final x = File('${d.path}/a.zip')..writeAsBytesSync([1, 2, 3]);
      final y = File('${d.path}/b.zip')..writeAsBytesSync([1, 2, 4]);
      await v.addFileAttachment(a, x, kind: AttachmentKind.file);
      await v.addFileAttachment(b, x, kind: AttachmentKind.file);
      // One size, another file.
      await v.addFileAttachment(b, y, kind: AttachmentKind.file);
      return (a, b);
    });
    unawaited(
      Navigator.push(
        _top(t),
        MaterialPageRoute<void>(builder: (_) => const SimilarScreen()),
      ),
    );
    await _settle(t);
    final kept = b.attachments.first.id;
    await t.tap(find.byKey(Key('samePick_$kept')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(Key('sameKeep_$kept')));
    await _settle(t);
    expect(a.attachments.single.id, kept);
    expect(b.attachments.map((x) => x.name), ['a.zip', 'b.zip']);
    expect(v.store.filesDir.listSync(), hasLength(2));
    expect(find.text('Одинаковых нет'), findsOneWidget);
    await t.pump(const Duration(seconds: 12));
  });

  testWidgets('what was opened is in «Недавнее»', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    await io(t, () => app.vault.createNode(NodeType.note, null, title: 'Кит'));
    await _settle(t);
    await t.tap(find.text('Кит'));
    await _settle(t);
    Navigator.of(_top(t)).pop();
    await _settle(t);
    await _menu(t, 'recent');
    expect(find.byKey(const Key('recent_0')), findsOneWidget);
    await t.tap(find.byKey(const Key('recentClear')));
    await _settle(t);
    expect(find.byKey(const Key('recent_0')), findsNothing);
  });
}
