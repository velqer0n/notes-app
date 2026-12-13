import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/episodes.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/title_parts.dart';

import 'fakes.dart';

void main() {
  testWidgets('home: continue watching strip, +1', (tester) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final t = await io(tester, () async {
      final t = await v.createNode(
        NodeType.note,
        null,
        title: 'Блич',
        template: 'title',
      );
      applyParts(t, [TitlePart(count: 12)]);
      t.data['status'] = 'В процессе';
      await v.save(t);
      final other = await v.createNode(
        NodeType.note,
        null,
        title: 'Наруто',
        template: 'title',
      );
      other.data['status'] = 'Хочу';
      await v.save(other);
      return t;
    });
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('continueStrip')), findsOneWidget);
    expect(find.byKey(Key('continue_${t.id}')), findsOneWidget);
    expect(find.text('ПРОДОЛЖИТЬ СМОТРЕТЬ'), findsOneWidget);

    await tester.tap(find.byKey(Key('continuePlus_${t.id}')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(watchedTotal(v.get(t.id)!), 1);
    expect(v.get(t.id)!.diary, isNotEmpty);
  });
}
