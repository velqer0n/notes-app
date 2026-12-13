import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/episodes.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/title_parts.dart';

import 'fakes.dart';

void main() {
  traditionTests();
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

void traditionTests() {
  testWidgets('tradition: yearly rewatch shows on home', (tester) async {
    episodeClock = () => DateTime(2026, 12, 13);
    addTearDown(() => episodeClock = DateTime.now);
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final t = await io(tester, () async {
      final t = await v.createNode(
        NodeType.note,
        null,
        title: 'Кагуя',
        template: 'title',
      );
      applyParts(t, [TitlePart(count: 3)]);
      markWatched(t, 1, 3, day: '2025-12-20');
      t.data['tradition'] = 12;
      await v.save(t);
      return t;
    });
    await tester.pumpAndSettle();
    expect(traditionDue(t, DateTime(2026, 11, 1)), isFalse);
    expect(find.text('Традиция · пора пересмотреть'), findsOneWidget);
    await tester.tap(find.byKey(Key('tradStart_${t.id}')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    final n = v.get(t.id)!;
    expect(n.str('status'), 'В процессе');
    expect(n.pastViews, hasLength(1));
    expect(watchedTotal(n), 0);
    expect(find.text('Традиция · пора пересмотреть'), findsNothing);
  });
}
