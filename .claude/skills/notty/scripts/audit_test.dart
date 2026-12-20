// Self-audit screenshots of typical title states. NOT part of the suite:
// scripts/shots.sh copies it into test/, runs it, and removes it again.
// Pictures go to $NOTTY_SHOTS (default: /tmp/notty-shots), one per screen
// height, named NN_<state>_<scroll>.png. Add a state when a bug was found
// in one that is not here yet.
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/episodes.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/title_parts.dart';
import 'package:notty/ui/app_scope.dart';
import 'package:notty/ui/navigation.dart';
import 'package:notty/ui/screens/settings_screen.dart' show SettingsScreen, SettingsSection;

import 'fakes.dart';

final out = Platform.environment['NOTTY_SHOTS'] ?? '/tmp/notty-shots';
const fonts = '/opt/sdk/flutter/bin/cache/artifacts/material_fonts';

Future<void> _font(String family, List<String> files) async {
  final l = FontLoader(family);
  for (final f in files) {
    final b = File('$fonts/$f').readAsBytesSync();
    l.addFont(Future.value(ByteData.view(b.buffer)));
  }
  await l.load();
}

var _n = 0;
Future<void> shot(WidgetTester tester, String name) async {
  await tester.pumpAndSettle();
  final ro = tester.binding.renderViews.first;
  final layer = ro.debugLayer! as OffsetLayer;
  await tester.runAsync(() async {
    final img = await layer.toImage(ro.paintBounds, pixelRatio: 1);
    final png = await img.toByteData(format: ui.ImageByteFormat.png);
    _n++;
    File('$out/${_n.toString().padLeft(2, '0')}_$name.png')
      ..createSync(recursive: true)
      ..writeAsBytesSync(png!.buffer.asUint8List());
  });
}

Future<void> scroll(WidgetTester tester, double dy) async {
  final list = find.byWidgetPredicate(
    (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
  );
  if (list.evaluate().isEmpty) return;
  await tester.drag(list.first, Offset(0, -dy));
  await tester.pumpAndSettle();
}

Future<void> back(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
}

/// A title as a person would have it.
Future<Node> title(
  WidgetTester tester,
  String name,
  String kind,
  List<TitlePart> parts, {
  String status = '',
  String year = '',
  List<String> genres = const ['Драма'],
  int watched = 0,
  void Function(Node t)? then,
}) => io(tester, () async {
  final v = tester.element(find.byType(Scaffold).first).vault;
  final t = await v.createNode(
    NodeType.note,
    null,
    title: name,
    template: 'title',
  );
  t.data.addAll({'kind': kind, 'genres': genres});
  if (year.isNotEmpty) t.data['year'] = year;
  if (parts.isNotEmpty) applyParts(t, parts);
  if (watched > 0) markWatched(t, 1, watched, day: '2026-12-01');
  if (status.isNotEmpty) t.data['status'] = status;
  then?.call(t);
  await v.save(t);
  return t;
});

void main() {
  testWidgets('audit', (tester) async {
    tester.view.physicalSize = const Size(412, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await _font('Roboto', [
        'Roboto-Regular.ttf',
        'Roboto-Medium.ttf',
        'Roboto-Bold.ttf',
      ]);
      await _font('MaterialIcons', ['MaterialIcons-Regular.otf']);
    });
    await startApp(tester);
    await setupVault(tester);

    final states = <(String, Node)>[
      (
        'extras_left',
        await title(
          tester,
          'Безумный азарт',
          'Аниме',
          [
            TitlePart(count: 12, year: '2017'),
            TitlePart(count: 12, year: '2019'),
            TitlePart(kind: 'OVA / спешл', count: 3, year: '2017'),
            TitlePart(kind: 'OVA / спешл', count: 6, year: '2022'),
          ],
          watched: 24,
        ),
      ),
      (
        'ongoing_one_part',
        await title(
          tester,
          'Онгоинг',
          'Аниме',
          [TitlePart(count: 12, year: '2026')],
          watched: 5,
        ),
      ),
      (
        'dropped',
        await title(
          tester,
          'Девушка на час',
          'Аниме',
          [TitlePart(count: 12, year: '2020'), TitlePart(count: 12)],
          watched: 17,
          status: 'Брошено',
        ),
      ),
      (
        'mid_season_with_ova',
        await title(
          tester,
          'SAO',
          'Аниме',
          [
            TitlePart(count: 25, year: '2012'),
            TitlePart(count: 24, year: '2014'),
            TitlePart(kind: 'OVA / спешл', count: 1, year: '2013'),
            TitlePart(count: 24, year: '2018'),
          ],
          watched: 39,
        ),
      ),
      (
        'finished_here',
        await title(
          tester,
          'Закончил здесь',
          'Аниме',
          [
            TitlePart(count: 12, year: '2015'),
            TitlePart(count: 12, year: '2016'),
            TitlePart(count: 12, year: '2018'),
          ],
          watched: 12,
          then: finishHere,
        ),
      ),
      (
        'single_film',
        await title(
          tester,
          'Тоннель в лето',
          'Фильм',
          const [],
          year: '2022',
          status: 'Завершено',
        ),
      ),
      (
        'waiting_announced',
        await title(
          tester,
          'Кагуя: жду',
          'Аниме',
          [
            TitlePart(count: 12, year: '2019'),
            TitlePart(count: 12, year: '2027', soon: true),
          ],
          watched: 12,
          status: 'Жду продолжения',
        ),
      ),
      (
        'novel',
        await title(
          tester,
          'Реинкарнация безработного',
          'Ранобэ',
          [TitlePart(kind: 'Том', count: 10, year: '2014')],
          watched: 4,
        ),
      ),
      (
        'not_started',
        await title(
          tester,
          'Хочу посмотреть',
          'Аниме',
          [TitlePart(count: 24, year: '2024')],
          status: 'Хочу посмотреть',
        ),
      ),
    ];
    await tester.pumpAndSettle();
    await shot(tester, 'home');

    for (final (name, t) in states) {
      final ctx = tester.element(find.byType(Scaffold).first);
      unawaited(openNode(ctx, t));
      await pumpIo(tester);
      await tester.pumpAndSettle();
      await shot(tester, '${name}_0');
      await scroll(tester, 1400);
      await shot(tester, '${name}_1');
      await back(tester);
    }
    await shot(tester, 'home_after');

    await tester.tap(find.byIcon(Icons.search));
    await tester.pumpAndSettle();
    await shot(tester, 'search');
    await back(tester);

    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    unawaited(
      nav.push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen())),
    );
    await tester.pumpAndSettle();
    await shot(tester, 'settings_sections');
    await tester.enterText(find.byKey(const Key('settingsSearch')), 'постер');
    await tester.pumpAndSettle();
    await shot(tester, 'settings_search');
    await back(tester);
    unawaited(
      nav.push(
        MaterialPageRoute<void>(
          builder: (_) => const SettingsScreen(section: SettingsSection.anime),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final tile = find.byKey(const Key('posterSourcesTile'));
    await tester.scrollUntilVisible(
      tile,
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await shot(tester, 'settings_posters');
    await tester.tap(tile);
    await shot(tester, 'poster_sources');
    await back(tester);
  });
}
