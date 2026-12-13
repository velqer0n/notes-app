import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/episodes.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/title_parts.dart';
import 'package:notty/ui/navigation.dart';
import 'package:notty/ui/screens/editor_screen.dart';

import 'package:notty/ui/widgets/watch_day.dart';

import 'fakes.dart';

Finder get _list => find
    .descendant(
      of: find.byType(EditorScreen),
      matching: find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      ),
    )
    .first;

Future<void> _go(WidgetTester tester, String key) async {
  final f = find.byKey(Key(key));
  if (f.evaluate().isEmpty) {
    await tester.scrollUntilVisible(f, 200, scrollable: _list);
  }
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
  await tester.tap(f);
  await pumpIo(tester);
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.tap(find.byKey(Key(key)));
  await pumpIo(tester);
  await tester.pumpAndSettle();
}

Future<void> _month(WidgetTester tester, int i, int m) async {
  await _tap(tester, 'markWhen_$i');
  await _tap(tester, 'watchMonth');
  await _tap(tester, 'pickYearPrev');
  await _tap(tester, 'pickMonth_$m');
}

void main() {
  test('rough dates: labels and the year summary', () {
    expect(dayStart('2025'), DateTime(2025));
    expect(dayStart('2025-02'), DateTime(2025, 2));
    expect(dayStart(''), isNull);
  });

  testWidgets('mark watched in spans: January 1–2, February to the end', (
    tester,
  ) async {
    episodeClock = () => DateTime(2026, 12, 13);
    addTearDown(() => episodeClock = DateTime.now);
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final t = await io(tester, () async {
      final t = await v.createNode(
        NodeType.note,
        null,
        title: 'Атака титанов',
        template: 'title',
      );
      applyParts(t, [TitlePart(count: 25), TitlePart(count: 12)]);
      await v.save(t);
      return t;
    });
    await tester.pumpAndSettle();
    unawaited(openNode(tester.element(find.byType(Scaffold).last), t));
    for (var i = 0; i < 6; i++) {
      await pumpIo(tester);
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();

    await _go(tester, 'markSpans');
    expect(find.text('Отметить просмотренное'), findsWidgets);
    await tester.enterText(find.byKey(const Key('markTo_0')), '2');
    await tester.pumpAndSettle();
    await _month(tester, 0, 1);
    expect(find.text('январь 2025'), findsOneWidget);

    await _tap(tester, 'markAdd');
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('markFrom_1')))
          .controller!
          .text,
      '3',
    );
    // "до конца: 2 сезон · 37".
    await tester.ensureVisible(find.byKey(const Key('markEnd_1_1')));
    await tester.pumpAndSettle();
    await _tap(tester, 'markEnd_1_1');
    await _month(tester, 1, 2);
    await _tap(tester, 'markSave');

    final n = v.get(t.id)!;
    expect(watchedTotal(n), 37);
    expect(n.str('status'), 'Завершено');
    expect(
      [for (final e in n.diary) (e.day, e.from, e.to)],
      [('2025-01', 1, 2), ('2025-02', 3, 37)],
    );
    expect(dayLabel('2025-02'), 'февраль 2025');
    expect(dayLabel('2025'), '2025 г.');
    expect(spanLabel('2025-01', '2025-02'), 'янв. – февр. 2025');
  });
}
