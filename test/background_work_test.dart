import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/updates.dart';
import 'package:notty/services/background_work.dart';
import 'package:notty/ui/widgets/update_section.dart';
import 'package:notty/ui/widgets/work_bar.dart';

import 'fakes.dart';

void main() {
  final work = BackgroundWork.instance;

  testWidgets('the bar: progress, stop, the shade and no auto-lock', (
    tester,
  ) async {
    final (_, s) = await startApp(tester);
    await setupVault(tester);
    var stop = false;
    final t = work.start(s, 'Shikimori: Кагуя', onStop: () => stop = true);
    work.update(t, line: 'Картинки: 2 из 7');
    await tester.pump();
    expect(find.byKey(const Key('workBar')), findsOneWidget);
    expect(find.text('Shikimori: Кагуя'), findsOneWidget);
    expect(find.text('Картинки: 2 из 7'), findsOneWidget);
    expect(s.busy, greaterThan(0));
    expect(s.shade.first, startsWith('start Notty: загрузка'));

    await tester.tap(find.byKey(const Key('workStop')));
    await tester.pump();
    expect(stop, isTrue);
    expect(find.text('Останавливаю…'), findsOneWidget);
    work.finish(t, result: 'Остановлено');
    await tester.pump();
    expect(s.busy, 0);
    expect(s.shade.last, 'hide');
    expect(find.text('Остановлено'), findsOneWidget);
    await tester.tap(find.byKey(const Key('workClose')));
    await tester.pump();
    expect(find.byKey(const Key('workBar')), findsNothing);
  });

  testWidgets('«Повторить» asks again only for what did not come', (
    tester,
  ) async {
    final (_, s) = await startApp(tester);
    await setupVault(tester);
    var asked = 0;
    final t = work.start(s, 'Shikimori: Кагуя');
    t.retry.addAll([
      () async {
        asked++;
        return true;
      },
      () async {
        asked++;
        return true;
      },
    ]);
    work.finish(t, result: 'не дошло картинок: 2');
    await tester.pump();
    expect(find.byKey(const Key('workRetry')), findsOneWidget);
    await tester.tap(find.byKey(const Key('workRetry')));
    await waitWork(tester);
    expect(asked, 2);
    expect(find.text('Всё дошло'), findsOneWidget);
    expect(find.byKey(const Key('workRetry')), findsNothing);
    // One bar for it, not a second one.
    expect(work.tasks, hasLength(1));
  });

  testWidgets('pictures that did not come: an error sign, not a green tick', (
    tester,
  ) async {
    final (_, s) = await startApp(tester);
    await setupVault(tester);
    final t = work.start(s, 'Кагуя · Shikimori');
    work.finish(t, result: 'Заполнено, не дошло картинок: 3', failed: true);
    await tester.pump();
    expect(find.byKey(const Key('workBad')), findsOneWidget);
    expect(find.byKey(const Key('workOk')), findsNothing);
    final ok = work.start(s, 'Ещё · Shikimori');
    work.finish(ok, result: 'Всё дошло');
    await tester.pump();
    expect(find.byKey(const Key('workOk')), findsOneWidget);
  });

  testWidgets('the journal: what each download did', (tester) async {
    final (_, s) = await startApp(tester);
    await setupVault(tester);
    final t = work.start(s, 'Shikimori: Кагуя');
    work.note('shikimori.io/…/big.jpg: 210 КБ за 3,1 с, кусков 4, обрывов 2');
    await tester.pump();
    await tester.tap(find.byKey(const Key('workOpen')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const Key('workScreen')), findsOneWidget);
    // Tapped again (the bar stays below): still one screen, not a stack.
    await tester.tap(find.byKey(const Key('workOpen')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(
      find.byKey(const Key('workScreen'), skipOffstage: false),
      findsOneWidget,
    );
    final log = tester.widget<SelectableText>(find.byKey(const Key('workLog')));
    expect(log.data, contains('кусков 4, обрывов 2'));
    expect(log.data, contains('▶ Shikimori: Кагуя'));
    work.finish(t);
  });

  testWidgets('a long press on the bar, or the journal\'s button: where '
      'posters come from', (tester) async {
    final (_, s) = await startApp(tester);
    await setupVault(tester);
    WorkBar.resetShown();
    final t = work.start(s, 'Shikimori: Кагуя');
    await tester.pump();
    await tester.longPress(find.byKey(const Key('workOpen')));
    await _settle(tester);
    expect(find.byKey(const Key('posterSources')), findsOneWidget);
    await tester.tap(find.text('Отмена'));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('workOpen')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('workSources')));
    await _settle(tester);
    expect(find.byKey(const Key('posterSources')), findsOneWidget);
    await tester.tap(find.text('Отмена'));
    await _settle(tester);
    work.finish(t);
  });

  testWidgets('the update downloads in the background; the installer waits '
      'for the app to come back', (tester) async {
    final (app, s) = await startApp(tester);
    await setupVault(tester);
    s.web[releasesApi] = {
      'tag_name': 'v1.0.15',
      'assets': [
        {
          'name': 'notty-1.0.15.apk',
          'browser_download_url': 'https://x/notty-1.0.15.apk',
          'size': 100,
        },
      ],
    };
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    unawaited(
      nav.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: UpdateSection(buildNo: 12)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('updateCheck')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    // Another app on screen while it downloads.
    work.didChangeAppLifecycleState(AppLifecycleState.paused);
    await tester.tap(find.byKey(const Key('updateInstall')));
    await waitWork(tester);
    expect(s.openedFiles, isEmpty);
    expect(s.shade, contains('done Обновление Notty скачано'));
    expect(find.byKey(const Key('workAction')), findsOneWidget);
    // Back in Notty: the installer opens by itself.
    work.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await tester.pump();
    await pumpIo(tester);
    expect(s.openedFiles, hasLength(1));
    expect(app.isUnlocked, isTrue);
  });

  testWidgets('heavy work waits for the charger and the night', (t) async {
    final work = BackgroundWork.instance;
    final (app, s) = await startApp(t);
    await setupVault(t);
    addTearDown(() {
      work
        ..wait = WorkWait.no
        ..clock = DateTime.now;
    });
    s.charger = false;
    work.wait = WorkWait.charge;
    final a = work.start(s, 'Перевожу «Кит»');
    var went = 0;
    unawaited(work.turn(a).then((_) => went++));
    await t.pump();
    await t.pump();
    expect((went, a.line), (0, 'Ждёт, когда поставите на зарядку'));
    s.charger = true;
    await t.pump(const Duration(seconds: 61));
    await t.pump();
    expect(went, 1);
    expect(s.awake, [true]);

    // At night only, whatever the charger.
    work.clock = () => DateTime(2026, 5, 1, 15);
    work.wait = WorkWait.night;
    unawaited(work.turn(a).then((_) => went++));
    await t.pump();
    expect((went, a.line), (1, 'Ждёт ночи и зарядки'));
    unawaited(
      Navigator.push<void>(
        t.element(find.byType(Scaffold).first),
        MaterialPageRoute(builder: (_) => const WorkScreen()),
      ),
    );
    await _settle(t);
    await _settle(t);
    await t.tap(find.byKey(const Key('workNow')));
    await t.pump();
    await t.pump();
    expect(went, 2);
    // What was chosen is kept.
    await t.tap(find.byKey(const Key('workNight')));
    await t.pump();
    expect(work.wait, WorkWait.charge);
    expect(app.settings.views['workWait'], 'charge');
    work.finish(a);
    expect(s.awake.last, false);
    await t.pump(const Duration(seconds: 1));
    work.dismiss(a);
    await t.pump();
  });

  test('sites: two at a time, in the order the user gives', () async {
    final w = BackgroundWork.instance..reset();
    final dir = Directory.systemTemp.createTempSync('notty_test_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final s = FakeServices(dir);
    final l = [for (var i = 0; i < 4; i++) w.start(s, 'Ф$i', web: true)];
    final went = <int>[];
    for (final (i, t) in l.indexed) {
      unawaited(w.webTurn(t).then((_) => went.add(i)));
    }
    Future<void> soon() =>
        Future<void>.delayed(const Duration(milliseconds: 20));
    await soon();
    expect(went, [0, 1]);
    expect(l[2].waiting, isTrue);
    expect(l[2].line, 'Ждёт очереди');
    // The last one is wanted first.
    w.move(l[3], 0);
    await soon();
    expect(went, [0, 1, 3]);
    // Who waits for the browser holds up nobody.
    w.rest(l[3], true);
    w.finish(l[0]);
    await soon();
    expect(went, [0, 1, 3, 2]);
    w.reset();
  });
}

/// A spinner keeps turning while a task runs: pumpAndSettle would not end.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}
