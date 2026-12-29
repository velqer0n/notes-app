import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/text_diff.dart';
import 'package:notty/ui/navigation.dart';

import 'fakes.dart';
import 'helpers.dart';

String _show(List<DiffLine> d) => [
  for (final (c, t) in d)
    '${switch (c) {
      Change.same => ' ',
      Change.gone => '-',
      Change.added => '+',
    }}$t',
].join('|');

void main() {
  test('lines and words: gone, new, kept', () {
    expect(_show(diffLines('а\nб\nв\nг', 'а\nв\nд\nг')), ' а|-б| в|+д| г');
    expect(_show(diffLines('а', 'а')), ' а');
    expect(_show(diffLines('а\nб', 'б\nа\nб')), '+б| а| б');
    // Too long to compare in full: still nothing is lost.
    expect(
      _show(diffLines('0\nа\nб\n9', '0\nб\nв\n9', cap: 1)),
      ' 0|-а| б|+в| 9',
    );
    expect(
      _show(diffWords('купить два лука', 'купить три лука')),
      ' купить |-два |+три | лука',
    );
  });

  test('told once, a day later, about the whole last sitting', () async {
    final (_, v) = await newVault();
    final n = await v.createNode(NodeType.note, null, title: 'Список');
    n.text = 'Один';
    await v.save(n);
    var now = DateTime.now().add(const Duration(days: 1));
    v.clock = () => now;
    // Two edits of one evening.
    for (final t in ['Два', 'Три']) {
      await v.snapshot(n.clone());
      n.text = t;
      await v.save(n);
      now = now.add(const Duration(hours: 1));
    }
    expect(await v.unseenChange(n), isNull, reason: 'the same day');
    now = now.add(const Duration(days: 2));
    final was = await v.unseenChange(n);
    expect(was!.asNode(n).text, 'Один');
    expect((await v.versions(n.id)).length, 2);
    await v.changeSeen(n);
    expect(await v.unseenChange(n), isNull);
    expect((await v.versions(n.id)).length, 2, reason: 'versions stay');
    // The next change is told again; switched off — nothing is.
    await v.snapshot(n.clone());
    n.text = 'Четыре';
    await v.save(n);
    now = now.add(const Duration(days: 2));
    expect((await v.unseenChange(n))!.asNode(n).text, 'Три');
    await v.saveSettings(v.settings.copyWith(showChanges: false));
    expect(await v.unseenChange(n), isNull);
  });

  testWidgets('a strip in the note, what is new and what was', (tester) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final n = await io(tester, () async {
      final n = await v.createNode(NodeType.note, null, title: 'Список');
      n.text = 'Купить два больших лука\nСтарая строка\nКонец';
      await v.save(n);
      await v.snapshot(n.clone());
      n.text = 'Купить три больших лука\nКонец\nСовсем новое\nИ ещё';
      await v.save(n);
      return n;
    });
    v.clock = () => DateTime.now().add(const Duration(days: 3));
    openNode(tester.element(find.byType(Scaffold).last), n).ignore();
    await pumpUntil(tester, find.byKey(const Key('changesStrip')));
    await tester.tap(find.byKey(const Key('changesStrip')));
    await tester.pumpAndSettle();
    expect(
      find.text('Купить два три больших лука', findRichText: true),
      findsOneWidget,
    );
    expect(find.text('Старая строка', findRichText: true), findsOneWidget);
    expect(find.text('Совсем новое', findRichText: true), findsOneWidget);
    expect(find.text('Конец', findRichText: true), findsNothing);
    await SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    Navigator.pop(
      tester.element(find.text('Совсем новое', findRichText: true)),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('changesStrip')), findsNothing);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a note just made is not told as changed', (tester) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final n = await io(tester, () async {
      final n = await v.createNode(NodeType.note, null);
      await v.snapshot(n.clone());
      n.title = 'Новая';
      await v.save(n);
      return n;
    });
    v.clock = () => DateTime.now().add(const Duration(days: 3));
    openNode(tester.element(find.byType(Scaffold).last), n).ignore();
    await pumpUntil(tester, find.text('Новая'));
    await pumpIo(tester, rounds: 20);
    expect(find.byKey(const Key('changesStrip')), findsNothing);
    await tester.pump(const Duration(seconds: 5));
  });
}
