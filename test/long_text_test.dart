import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/ui/navigation.dart';
import 'package:notty/ui/widgets/long_text.dart';

import 'fakes.dart';

String _join(List<(String, String)> l) =>
    [for (final (t, end) in l) '$t$end'].join();

void main() {
  test('cut into pieces and put together it is the same text', () {
    for (final t in [
      '',
      'коротко',
      'строка\n' * 20000,
      'слово ' * 20000,
      'безпробелов' * 9000,
      '${'а' * 50000}\n\n\n${'б в\r\n' * 9000}',
    ]) {
      expect(_join(piecesOfLong(t)), t);
    }
    expect(piecesOfLong('строка\n' * 20000).length, greaterThan(15));
  });

  Future<(Node, String)> open(WidgetTester t, {bool view = false}) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final text = [for (var i = 0; i < 3000; i++) 'Строка $i, в ней слова.']
        .join('\n');
    late Node a;
    await io(t, () async {
      a = await app.vault.createNode(NodeType.note, null, title: 'Книга');
      a.text = text;
      if (view) a.data['viewMode'] = true;
      await app.vault.save(a);
    });
    await t.pumpAndSettle();
    unawaited(openNode(t.element(find.byType(Scaffold).first), a));
    await pumpIo(t);
    await t.pumpAndSettle();
    return (a, text);
  }

  testWidgets('written in a further piece, the rest stays as it was', (
    t,
  ) async {
    final (a, text) = await open(t);
    Finder field(int i) => find.byKey(
      Key(i == 0 ? 'contentField' : 'contentField_$i'),
      skipOffstage: false,
    );
    expect(field(0), findsOneWidget);
    expect(field(6), findsNothing, reason: 'not all of it at once');
    final list = find
        .descendant(
          of: find.byType(Scaffold).last,
          matching: find.byType(ListView),
        )
        .first;
    for (var i = 0; i < 60 && field(6).evaluate().isEmpty; i++) {
      await t.drag(list, const Offset(0, -1500), warnIfMissed: false);
      await t.pumpAndSettle();
    }
    expect(field(6), findsOneWidget);
    final c = t.widget<TextField>(field(6)).controller!;
    final was = c.text;
    await t.ensureVisible(field(6));
    await t.pumpAndSettle();
    await t.enterText(field(6), 'Новое.\n$was');
    await t.pumpAndSettle();
    expect(a.text, text.replaceFirst(was, 'Новое.\n$was'));

    await t.tap(find.byKey(const Key('noteUndo')));
    await t.pumpAndSettle();
    expect(a.text, text);
    expect(field(6), findsOneWidget, reason: 'it stays where it was read');
    expect(t.widget<TextField>(field(6)).controller!.text, was);
    await t.pump(const Duration(seconds: 12));
  });

  testWidgets('to read, it goes to the very end', (t) async {
    await open(t, view: true);
    final end = find.textContaining('Строка 2999,', findRichText: true);
    expect(end, findsNothing);
    final list = find
        .descendant(
          of: find.byType(Scaffold).last,
          matching: find.byType(ListView),
        )
        .first;
    for (var i = 0; i < 90 && end.evaluate().isEmpty; i++) {
      await t.drag(list, const Offset(0, -2500), warnIfMissed: false);
      await t.pumpAndSettle();
    }
    expect(end, findsWidgets);
    expect(find.byKey(const Key('longTextMore')), findsNothing);
  });
}
