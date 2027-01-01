import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/episodes.dart';
import 'package:notty/data/models.dart';
import 'package:notty/ui/drawer_items.dart';
import 'package:notty/ui/screens/app_drawer.dart';

import 'fakes.dart';

Future<void> _settle(WidgetTester t) async {
  await pumpIo(t, rounds: 20);
  await t.pumpAndSettle();
}

Future<void> _open(WidgetTester t, String id) async {
  final c = t.element(find.byType(Scaffold).first);
  drawerItems.firstWhere((i) => i.id == id).open(c);
  await _settle(t);
}

void main() {
  testWidgets('the calendar: turned with a finger, a year, a reminder', (
    t,
  ) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    final now = DateTime.now();
    final next = DateTime(now.year, now.month + 1, 10, 12);
    final n = await io(t, () async {
      final n = await v.createNode(NodeType.note, null, title: 'Врач');
      n.reminder = Reminder(at: next);
      await v.save(n);
      return n;
    });
    await t.pumpAndSettle();
    await _open(t, 'calendar');
    expect(find.byKey(const Key('toToday')), findsNothing);

    await t.fling(
      find.byKey(const Key('monthPages')),
      const Offset(-300, 0),
      1200,
    );
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('day_10')));
    await t.pumpAndSettle();
    expect(find.text('Врач'), findsWidgets);
    // Back with a swipe right: the side menu stays closed.
    await t.fling(
      find.byKey(const Key('monthPages')),
      const Offset(300, 0),
      1200,
    );
    await t.pumpAndSettle();
    expect(find.byType(AppDrawer), findsNothing);
    expect(find.byKey(const Key('toToday')), findsNothing);

    // Two quick taps: two months.
    await t.tap(find.byKey(const Key('nextMonth')));
    await t.pump(const Duration(milliseconds: 30));
    await t.tap(find.byKey(const Key('nextMonth')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('monthName')));
    await t.pumpAndSettle();
    final two = DateTime(now.year, now.month + 2);
    expect(
      t.widget<Text>(find.byKey(const Key('yearShown'))).data,
      '${two.year}',
    );
    await t.tap(find.byKey(const Key('yearNext')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('pickMonth_3')));
    await t.pumpAndSettle();
    expect(find.text('Март ${two.year + 1}'), findsOneWidget);
    await t.tap(find.byKey(const Key('toToday')));
    await t.pumpAndSettle();

    // A reminder on the chosen day, of a new note.
    await t.tap(find.byKey(const Key('nextMonth')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('day_15')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('calendarAdd')));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).last, 'Забрать посылку');
    await t.pumpAndSettle();
    await t.tap(find.text('Создать «Забрать посылку»'));
    await _settle(t);
    await t.tap(find.byKey(const Key('remSave')));
    await _settle(t);
    final made = v.all.firstWhere((x) => x.title == 'Забрать посылку');
    expect(made.reminder!.at, DateTime(next.year, next.month, 15, 10));
    expect(find.text('Забрать посылку'), findsWidgets);

    // Kinds switched off are not shown.
    await t.tap(find.byKey(const Key('calendarKind_reminder')));
    await _settle(t);
    expect(find.text('Забрать посылку'), findsNothing);
    expect(v.get(n.id)!.reminder, isNotNull);
  });

  testWidgets('the watch calendar: covers, the year, days by a swipe', (
    t,
  ) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    // Not the first of January: yesterday is of another year then.
    final was = episodeClock;
    episodeClock = () => DateTime(was().year, 6, 15, 12);
    addTearDown(() => episodeClock = was);
    final today = DateUtils.dateOnly(episodeClock());
    final before = DateTime(today.year, today.month, today.day - 1);
    await io(t, () async {
      final n = await v.createNode(
        NodeType.note,
        null,
        title: 'Блич',
        template: 'title',
      );
      n.diary = [
        DiaryEntry(dayKey(today), 4, 5),
        DiaryEntry(dayKey(before), 1, 3),
        // Seen about then: only the month, only the year.
        DiaryEntry(dayKey(today).substring(0, 7), 6, 7),
        DiaryEntry('${today.year}', 8, 8),
      ];
      await v.save(n);
    });
    await t.pumpAndSettle();
    await _open(t, 'watchCalendar');
    String shown() =>
        t.widget<Text>(find.byKey(const Key('watchDayTotal'))).data!;
    expect(shown(), startsWith('2 серии'));
    await t.fling(
      find.byKey(const Key('watchDayTotal')),
      const Offset(300, 0),
      1200,
    );
    await t.pumpAndSettle();
    expect(shown(), startsWith('3 серии'));
    await t.tap(find.byKey(const Key('monthName')));
    await t.pumpAndSettle();
    expect(
      t.widget<Text>(find.byKey(const Key('yearText'))).data,
      allOf(contains('сери'), contains('без точного дня 3')),
    );
    expect(t.takeException(), isNull);
    expect(find.byKey(const Key('pickMonth_3')), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('watchCovers')));
    await _settle(t);
    expect(app.settings.views['watchCalendarPlain'], isTrue);
  });
}
