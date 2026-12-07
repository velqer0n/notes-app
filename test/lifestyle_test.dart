import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/lifestyle.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/relations.dart';
import 'package:notty/ui/export_text.dart';

import 'fakes.dart';

Node note(String template, [Map<String, dynamic> data = const {}]) {
  final n = Node(id: newId(), type: NodeType.note, title: 'X');
  n.data['template'] = template;
  n.data.addAll(data);
  return n;
}

Future<void> settle(WidgetTester tester) async {
  await pumpIo(tester);
  await tester.pumpAndSettle();
}

Future<void> scrollTo(WidgetTester tester, Key key) async {
  await tester.dragUntilVisible(
    find.byKey(key),
    find.byType(ListView).first,
    const Offset(0, -250),
  );
  await tester.pumpAndSettle();
}

Future<void> create(WidgetTester tester, String template) async {
  await tester.tap(find.byKey(const Key('fab')));
  await tester.pumpAndSettle();
  final opt = find.byKey(Key('create_$template'));
  if (opt.evaluate().isEmpty) {
    await tester.tap(find.byKey(const Key('createMore')));
    await tester.pumpAndSettle();
  }
  await tester.ensureVisible(opt);
  await tester.pumpAndSettle();
  await tester.tap(opt);
  await settle(tester);
}

void main() {
  test('Wi-Fi QR text', () {
    expect(
      wifiQr(ssid: 'Дом;5G', password: 'p:a"ss', security: 'WPA/WPA2'),
      r'WIFI:T:WPA;S:Дом\;5G;P:p\:a\"ss;;',
    );
    expect(
      wifiQr(ssid: 'Cafe', password: '', security: 'Открытая', hidden: true),
      'WIFI:T:nopass;S:Cafe;H:true;;',
    );
  });

  test('deadlines: soon, past, labels', () {
    final now = DateTime(2026, 12, 7, 12);
    final d = note('doc', {'expiry': '2027-01-20', 'issued': '2016-01-20'});
    final dl = deadlinesOf(d).single; // only "Действует до" warns
    expect(dl.field.key, 'expiry');
    expect(dueState(dl, now), DueState.soon); // 44 days < 60
    expect(daysLeftLabel(dl.day, now), 'через 44 дн.');
    d.data['expiry'] = '2026-12-01';
    expect(dueState(deadlinesOf(d).single, now), DueState.past);
    expect(daysLeftLabel(DateTime(2026, 12, 1), now), 'истёк 6 дн. назад');
    d.data['expiry'] = '2028-12-01';
    expect(dueState(deadlinesOf(d).single, now), DueState.ok);
    expect(daysLeftLabel(DateTime(2028, 12, 1), now), 'через 24 мес.');
  });

  test('medicine schedule: course with an end date, or daily', () {
    final now = DateTime(2026, 12, 7, 12);
    final m = note('med', {
      'times': ['20:00', '08:00'],
      'end': '2026-12-09',
    });
    final p = medSchedule(m, now);
    expect(p.daily, isEmpty);
    expect(p.once, [
      DateTime(2026, 12, 7, 20),
      DateTime(2026, 12, 8, 8),
      DateTime(2026, 12, 8, 20),
      DateTime(2026, 12, 9, 8),
      DateTime(2026, 12, 9, 20),
    ]);
    m.data.remove('end');
    m.data['start'] = '2026-12-10';
    expect(medSchedule(m, now).daily, [
      DateTime(2026, 12, 10, 8),
      DateTime(2026, 12, 10, 20),
    ]);
    m.data['end'] = '2026-12-01';
    final over = medSchedule(m, now);
    expect(over.once.isEmpty && over.daily.isEmpty, isTrue);
  });

  test('workouts: history and records; car oil', () {
    final a = note('workout', {
      'date': '2026-11-01',
      'exercises': [
        Exercise(name: 'Жим лёжа', sets: 3, reps: 10, weight: 60).toJson(),
      ],
    });
    final b = note('workout', {
      'date': '2026-11-08',
      'exercises': [
        Exercise(name: 'жим  лёжа', sets: 3, reps: 8, weight: 67.5).toJson(),
      ],
    });
    final h = exerciseHistory([b, a], 'Жим лежа');
    expect(h.map((e) => e.$2.weight), [60, 67.5]);
    expect(h.last.$2.summary, '3 × 8 · 67,5 кг');

    final car = note('car', {
      'mileage': '120500',
      'oilAt': '112000',
      'oilEvery': '10000',
    });
    expect(oilLeft(car), 1500);
    expect(groupDigits(1234567), '1 234 567');
  });

  test('plain text: dates, times, exercises, log; secrets hidden', () {
    final d = note('doc', {
      'kind': 'Паспорт',
      'number': 'N1234567',
      'expiry': '2030-05-01',
    });
    expect(exportText(d), contains('Номер: N1234567'));
    expect(exportText(d, secrets: false), contains('Номер: ••••••'));
    expect(exportText(d), contains('Действует до: 01.05.2030'));
    final m = note('med', {
      'times': ['08:00', '20:00'],
    });
    expect(exportText(m), contains('Время приёма (напомню): 08:00, 20:00'));
    final car = note('car', {
      'service': [
        LogEntry(
          day: '2026-10-01',
          text: 'Масло',
          mileage: 112000,
          cost: 25000,
        ).toJson(),
      ],
    });
    expect(
      exportText(car),
      contains('01.10.2026 — Масло — 112 000 км — 25 000 ₸'),
    );
  });

  testWidgets('Wi-Fi: hidden password, copy, QR, no screenshots', (
    tester,
  ) async {
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    await create(tester, 'wifi');
    expect(services.secure, isTrue);
    await tester.enterText(find.byKey(const Key('titleField')), 'Дом');
    await tester.enterText(find.byKey(const Key('tf_ssid')), 'Home_5G');
    await tester.enterText(find.byKey(const Key('tf_password')), 'secret123');
    await tester.pumpAndSettle();
    final pw = tester.widget<TextField>(find.byKey(const Key('tf_password')));
    expect(pw.obscureText, isTrue);
    await tester.tap(find.byKey(const Key('copy_password')));
    await settle(tester);
    expect(services.copied.last, ('secret123', const Duration(seconds: 60)));
    await tester.tap(find.byKey(const Key('copy_ssid')));
    await settle(tester);
    expect(services.copied.last, ('Home_5G', null));
    await scrollTo(tester, const Key('wifiQr'));
    await tester.tap(find.byKey(const Key('wifiQr')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('wifiQrCode')), findsOneWidget);
    // Passwords of Wi-Fi are not searchable.
    expect(app.vault.search('secret123'), isEmpty);
    expect(app.vault.search('Home_5G'), isNotEmpty);
  });

  testWidgets('document: expiry warning, reminders, calendar', (tester) async {
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final soon = DateTime.now().add(const Duration(days: 20));
    await io(tester, () async {
      final d = await v.createNode(
        NodeType.note,
        null,
        title: 'Паспорт',
        template: 'doc',
      );
      d.data.addAll({'kind': 'Паспорт', 'expiry': storeDay(soon)});
      await v.save(d);
    });
    await settle(tester);
    // Only the day itself is ahead: the 60-days-before warning has passed.
    expect(
      services.scheduled.where((s) => s.body.contains('Действует до')),
      hasLength(1),
    );
    expect(services.scheduled.single.body, endsWith('— сегодня'));
    await tester.tap(find.text('Паспорт'));
    await settle(tester);
    expect(find.text('через 20 дн.'), findsOneWidget);
    final cal = v.events(
      DateTime.now(),
      DateTime.now().add(const Duration(days: 30)),
    );
    expect(cal.single.label, 'Действует до');
  });

  testWidgets('medicine: times become daily notifications', (tester) async {
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    await io(tester, () async {
      final m = await v.createNode(
        NodeType.note,
        null,
        title: 'Витамин D',
        template: 'med',
      );
      m.data.addAll({
        'dose': '1 капс.',
        'when': 'После еды',
        'times': ['09:00', '21:00'],
      });
      await v.save(m);
    });
    await settle(tester);
    final meds = services.scheduled
        .where((s) => s.title == '💊 Витамин D')
        .toList();
    expect(meds, hasLength(2));
    expect(meds.every((s) => s.repeat == Repeat.day), isTrue);
    expect(meds.first.body, '1 капс. · После еды');
    await tester.tap(find.text('Витамин D'));
    await settle(tester);
    expect(find.byKey(const Key('time_09:00')), findsOneWidget);
  });

  testWidgets('workout: exercises, record, history', (tester) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    await io(tester, () async {
      final w = await v.createNode(
        NodeType.note,
        null,
        title: 'Грудь 1',
        template: 'workout',
      );
      w.data['date'] = '2026-11-01';
      w.data['exercises'] = [
        Exercise(name: 'Жим лёжа', sets: 3, reps: 10, weight: 60).toJson(),
      ];
      await v.save(w);
    });
    await settle(tester);
    await create(tester, 'workout');
    await tester.enterText(find.byKey(const Key('titleField')), 'Грудь 2');
    await scrollTo(tester, const Key('exAdd'));
    await tester.tap(find.byKey(const Key('exAdd')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('exName_0')), 'Жим лёжа');
    await tester.enterText(find.byKey(const Key('exSets_0')), '3');
    await tester.enterText(find.byKey(const Key('exReps_0')), '8');
    await tester.enterText(find.byKey(const Key('exWeight_0')), '65');
    await tester.pumpAndSettle();
    final w2 = v.all.firstWhere((n) => n.title == 'Грудь 2');
    expect(exercisesOf(w2).single.summary, '3 × 8 · 65 кг');
    // View mode: a record trophy, and the history sheet.
    await tester.tap(find.byKey(const Key('viewToggle')));
    await tester.pumpAndSettle();
    await scrollTo(tester, const Key('exRecord_Жим лёжа'));
    await tester.tap(find.text('Жим лёжа'));
    await tester.pumpAndSettle();
    expect(find.text('Лучший вес: 65 кг · раз: 2'), findsOneWidget);
  });

  testWidgets('car: log entry and oil countdown', (tester) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    await io(tester, () async {
      final c = await v.createNode(
        NodeType.note,
        null,
        title: 'Camry',
        template: 'car',
      );
      c.data.addAll({
        'mileage': '120500',
        'oilAt': '112000',
        'oilEvery': '10000',
      });
      await v.save(c);
    });
    await settle(tester);
    await tester.tap(find.text('Camry'));
    await settle(tester);
    expect(find.text('Масло: через 1 500 км'), findsOneWidget);
    await scrollTo(tester, const Key('logAdd'));
    await tester.tap(find.byKey(const Key('logAdd')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('logText')), 'Колодки');
    await tester.enterText(find.byKey(const Key('logCost')), '18000');
    await tester.tap(find.byKey(const Key('logSave')));
    await settle(tester);
    final c = v.all.firstWhere((n) => n.title == 'Camry');
    expect(logOf(c, 'service').single.mileage, 120500);
    expect(find.text('Всего: 18 000 ₸'), findsOneWidget);
  });

  testWidgets('technique and location: owners, residents, inside', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    await io(tester, () async {
      await v.createNode(
        NodeType.note,
        null,
        title: 'Сусаноо',
        template: 'technique',
      );
      final world = await v.createNode(
        NodeType.note,
        null,
        title: 'Страна Огня',
        template: 'location',
      );
      final leaf = await v.createNode(
        NodeType.note,
        null,
        title: 'Деревня Листа',
        template: 'location',
      );
      leaf.data['partOf'] = world.id;
      await v.save(leaf);
    });
    await settle(tester);
    await tester.tap(find.text('Сусаноо'));
    await settle(tester);
    await scrollTo(tester, const Key('addOwner'));
    await tester.tap(find.byKey(const Key('addOwner')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('pickerSearch')), 'Итачи');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pickerCreate')));
    await settle(tester);
    final itachi = v.all.firstWhere((n) => n.title == 'Итачи');
    expect(itachi.data['template'], 'character');
    final rel = v.relationsOf(itachi).single;
    expect((rel.kind.id, rel.other.title), ('technique', 'Сусаноо'));
    expect(relType('technique').plural, 'Техники');
    expect(find.text('Владельцы (1)'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await settle(tester);
    await tester.tap(find.text('Страна Огня'));
    await settle(tester);
    await scrollTo(tester, const Key('addResident'));
    expect(find.text('Внутри (1)'), findsOneWidget);
    expect(find.text('Деревня Листа'), findsWidgets);
  });
}
