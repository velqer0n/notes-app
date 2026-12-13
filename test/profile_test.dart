import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/app_state.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/profile.dart';
import 'package:notty/data/vault.dart';
import 'package:notty/ui/export_text.dart';

import 'fakes.dart';
import 'helpers.dart';

void main() {
  setUpAll(() => initializeDateFormatting('ru'));

  test('day and month from what people type', () {
    expect(parseDayMonth('12 мая'), (5, 12));
    expect(parseDayMonth('1 января 2001'), (1, 1));
    expect(parseDayMonth('3 марта'), (3, 3));
    expect(parseDayMonth('01.01'), (1, 1));
    expect(parseDayMonth('29/02'), (2, 29));
    expect(parseDayMonth('31.02'), isNull);
    expect(parseDayMonth('весной'), isNull);
    expect(withUnit('160', 'см'), '160 см');
    expect(withUnit('примерно 160', 'см'), 'примерно 160');
  });

  test('character birthdays: calendar, reminders, search, text', () async {
    final now = DateTime(2026, 12, 20, 12);
    final dir = await tempDir();
    final app = AppState(
      FakeServices(dir),
      iterations: testIterations,
      autoBackupAllowed: false,
      clock: () => now,
    );
    await app.init(root: dir);
    await app.setup('pw');
    final v = app.vault;
    v.clock = () => now;
    final kaguya = await v.createNode(
      NodeType.note,
      null,
      title: 'Кагуя',
      template: 'character',
    );
    kaguya.profile = [
      ProfileItem(birthdayKey, '1 января'),
      ProfileItem('Рост', '160 см'),
      ProfileItem('Цвет глаз', 'красные'),
      ProfileItem('Пусто', '  '),
    ];
    await v.save(kaguya);
    expect(kaguya.profile, hasLength(3));
    final ev = v.events(DateTime(2026, 12, 1), DateTime(2027, 2, 1));
    expect(
      ev.where((e) => e.kind == CalendarEventKind.birthday).single.at,
      DateTime(2027, 1, 1),
    );
    final plan = app.plannedNotifications();
    expect(plan.single.at, DateTime(2027, 1, 1, 9));
    expect(plan.single.body, contains('Кагуя'));
    await app.updateSettings(v.settings.copyWith(characterBirthdays: false));
    expect(app.plannedNotifications(), isEmpty);
    // People's birthdays switched off do not hide characters'.
    await app.updateSettings(
      v.settings.copyWith(characterBirthdays: true, birthdayReminders: false),
    );
    expect(app.plannedNotifications(), hasLength(1));

    expect(kaguya.searchText, contains('красные'));
    final txt = exportText(kaguya, vault: v);
    expect(txt, contains('Рост: 160 см'));
    await app.lock();
  });

  testWidgets('anketa: add height from presets, shown in view mode', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final n = (await tester.runAsync(
      () => v.createNode(
        NodeType.note,
        null,
        title: 'Тика',
        template: 'character',
      ),
    ))!;
    await tester.pumpAndSettle();
    await tester.tap(find.text('Тика'));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const Key('profileAdd')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const Key('profileAdd')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('profilePreset_Рост')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('profileValue')), '157');
    await tester.tap(find.byKey(const Key('profileSave')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(v.get(n.id)!.profileValue('Рост'), '157 см');
    expect(find.text('157 см'), findsOneWidget);

    // Editing shows the number without the unit; options are chips.
    await tester.tap(find.byKey(const Key('profileAdd')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('profilePreset_Рост')), findsNothing);
    await tester.tap(find.byKey(const Key('profilePreset_Группа крови')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('profileOption_AB')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('profileSave')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(v.get(n.id)!.profileValue('Группа крови'), 'AB');

    await tester.tap(find.byKey(const Key('profile_Рост')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('profileValue')))
          .controller!
          .text,
      '157',
    );
    await tester.tap(find.byKey(const Key('profileDelete')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(v.get(n.id)!.profileValue('Рост'), '');
  });
}
