import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/services/slow_log.dart';
import 'package:notty/ui/navigation.dart';
import 'package:notty/ui/widgets/attachments_view.dart';

import 'fakes.dart';

void main() {
  testWidgets('hundreds of files: a few in the note, all behind a button', (
    t,
  ) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    late Node a;
    await io(t, () async {
      a = await v.createNode(NodeType.note, null, title: 'Много');
      a.attachments.addAll([
        for (var i = 0; i < 300; i++)
          Attachment(
            id: 'f$i',
            kind: AttachmentKind.file,
            name: 'Файл $i.txt',
            size: 10,
          ),
      ]);
      await v.save(a);
    });
    await t.pumpAndSettle();
    unawaited(openNode(t.element(find.byType(Scaffold).first), a));
    await pumpIo(t);
    await t.pumpAndSettle();

    const most = AttachmentsView.filesMax;
    expect(find.byType(OtherTile, skipOffstage: false), findsNWidgets(most));
    expect(
      SlowLog.instance.about['Запись']!(),
      'обычная, файлов 300, знаков 0',
    );
    final all = find.byKey(const Key('filesAll'), skipOffstage: false);
    expect(
      find.descendant(
        of: all,
        matching: find.text('Ещё 280 файлов', skipOffstage: false),
        skipOffstage: false,
      ),
      findsOneWidget,
    );
    await t.ensureVisible(all);
    await t.pumpAndSettle();
    await t.tap(all);
    await t.pumpAndSettle();
    expect(find.text('Файл 0.txt'), findsWidgets);

    // One over the number is shown, not hidden behind a button.
    a.attachments.removeRange(most + 1, 300);
    Navigator.of(t.element(find.text('Файл 0.txt').last)).pop();
    await t.pumpAndSettle();
    await io(t, () => v.save(a));
    await t.pumpAndSettle();
    expect(
      find.byType(OtherTile, skipOffstage: false),
      findsNWidgets(most + 1),
    );
    expect(all, findsNothing);
  });
}
