import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/story.dart';
import 'package:notty/ui/navigation.dart';

import 'fakes.dart';

void main() {
  test('the beginning is cut between words', () {
    expect(beginningOf('коротко'), 'коротко');
    final b = beginningOf('слово ' * 1000, 100);
    expect(b.length, lessThanOrEqualTo(100));
    expect(b.endsWith('слово'), isTrue);
    expect(beginningOf('а' * 500, 100).length, 100);
  });

  testWidgets('a story of one part shows its first lines, not the whole book', (
    t,
  ) async {
    t.view.physicalSize = const Size(1200, 6000);
    addTearDown(t.view.reset);
    final (app, _) = await startApp(t);
    await setupVault(t);
    late Node a;
    await io(t, () async {
      a = await app.vault.createNode(
        NodeType.note,
        null,
        title: 'Фанфик',
        template: 'story',
      );
      a.sections = [Section(text: 'Начало истории. ${'Дальше. ' * 60000}')];
      await app.vault.save(a);
    });
    await t.pumpAndSettle();
    unawaited(openNode(t.element(find.byType(Scaffold).first), a, card: true));
    await pumpIo(t);
    await t.pumpAndSettle();
    final said = t.widget<Text>(
      find.textContaining('Начало истории.', skipOffstage: false),
    );
    expect(said.data!.length, lessThan(2100));
  });
}
