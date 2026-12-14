import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/episodes.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/releases.dart';
import 'package:notty/data/templates.dart';
import 'package:notty/data/title_parts.dart';
import 'package:notty/ui/widgets/release_banner.dart';

import 'fakes.dart';
import 'helpers.dart';

void main() {
  tearDown(() {
    episodeClock = DateTime.now;
    ReleaseBanner.closedOn = null;
  });

  test('ongoing episodes and announced parts with their day', () async {
    final (_, v) = await newVault();
    Future<Node> title(String name, {String status = 'В процессе'}) async {
      final t = await v.createNode(
        NodeType.note,
        null,
        title: name,
        template: 'title',
      );
      t.data.addAll({'kind': 'Аниме', 'status': status});
      return t;
    }

    final frieren = await title('Фрирен');
    setProgressTotal(frieren, 10);
    setAiring(frieren, DateTime(2026, 11, 30, 18)); // Mondays at 18:00
    final dropped = await title('Брошенное', status: 'Брошено');
    setAiring(dropped, DateTime(2026, 12, 14, 12));
    final kaguya = await title('Кагуя', status: 'Жду');
    kaguya.titleParts = [
      TitlePart(count: 12, year: '2019'),
      TitlePart(kind: 'Фильм', soon: true, out: '2026-12-15'),
    ];

    final at = DateTime(2026, 12, 14, 9);
    final today = releasesOn([frieren, dropped, kaguya], at);
    expect(today.map((r) => r.title), [frieren]);
    expect(today.single.what, '11 серия');
    expect(today.single.at, DateTime(2026, 12, 14, 18));
    expect(today.single.weekly, isTrue);

    final two = upcomingReleases([frieren, kaguya], at, days: 2);
    expect(two.map((r) => r.title.displayTitle), ['Фрирен', 'Кагуя']);
    expect(two.last.hasTime, isFalse);
    expect(two.last.eventTitle, startsWith('Кагуя — '));
  });

  testWidgets('banner on the home screen: open, calendar, close', (
    tester,
  ) async {
    episodeClock = () => DateTime(2026, 12, 14, 9);
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final t = (await tester.runAsync(
      () =>
          v.createNode(NodeType.note, null, title: 'Фрирен', template: 'title'),
    ))!;
    t.data.addAll({'kind': 'Аниме', 'status': 'В процессе'});
    setProgressTotal(t, 10);
    setAiring(t, DateTime(2026, 12, 14, 18));
    await tester.runAsync(() => v.save(t));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('releaseBanner')), findsOneWidget);
    expect(find.text('Сегодня выходит'), findsOneWidget);
    expect(find.text('11 серия — сегодня в 18:00'), findsOneWidget);

    await tester.tap(find.byKey(Key('releaseCal_${t.id}')));
    await tester.pumpAndSettle();
    expect(services.calendar.single.title, 'Фрирен — 11 серия');
    expect(services.calendar.single.start, DateTime(2026, 12, 14, 18));
    expect(services.calendar.single.weekly, isTrue);

    await tester.tap(find.byKey(const Key('releaseClose')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('releaseBanner')), findsNothing);

    // Turned off in the settings: not shown at all.
    ReleaseBanner.closedOn = null;
    await tester.runAsync(
      () => app.updateSettings(v.settings.copyWith(releaseBanner: false)),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('releaseBanner')), findsNothing);
  });
}
