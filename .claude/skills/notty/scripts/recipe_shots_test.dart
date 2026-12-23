// Screenshots of a recipe: read, written, units. Run:
//   cp .claude/skills/notty/scripts/recipe_shots_test.dart test/zz_recipe.dart
//   NOTTY_SHOTS=dir flutter test test/zz_recipe.dart; rm test/zz_recipe.dart
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/recipe.dart';
import 'package:notty/ui/navigation.dart';
import 'package:notty/ui/story/reader_look.dart';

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

void main() {
  setUpAll(() async {
    await _font('Roboto', [
      'Roboto-Regular.ttf',
      'Roboto-Medium.ttf',
      'Roboto-Bold.ttf',
    ]);
    await _font('MaterialIcons', ['MaterialIcons-Regular.otf']);
    for (final f in readerFonts) {
      await _font(f.$2, [
        'Roboto-Regular.ttf',
        'Roboto-Bold.ttf',
        'Roboto-Italic.ttf',
      ]);
    }
  });

  testWidgets('recipe', (tester) async {
    tester.view.physicalSize = const Size(360, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final n = await io(tester, () async {
      final n = await app.vault.createNode(
        NodeType.note,
        null,
        title: 'Борщ',
        template: 'recipe',
      );
      n.data.addAll({
        'category': 'Суп',
        'cuisine': 'Домашняя',
        'difficulty': 'Средне',
        'servings': '4',
        'prep': '20',
        'time': '90',
        'rating': 9,
        'ingredients': [
          for (final l in [
            'Говядина на кости 600 г',
            '1 лук большой',
            'Томатная паста 2 ложки',
            'Свёкла 2 шт (натереть)',
            'Соль по вкусу',
          ])
            parseIngredient(l)!.toJson(),
        ],
        'steps': [
          CookStep(text: 'Сварить бульон', minutes: 60).toJson(),
          'Обжарить лук и свёклу с томатной пастой',
          'Соединить и дать настояться',
        ],
      });
      await app.vault.save(n);
      return n;
    });
    await tester.pumpAndSettle();
    unawaited(openNode(tester.element(find.byType(Scaffold).last), n));
    await pumpIo(tester);
    await shot(tester, 'recipe_read');
    await tester.tap(find.byKey(const Key('viewToggle')));
    await shot(tester, 'recipe_edit');
    await tester.tap(find.byKey(const Key('ingUnit_2')));
    await shot(tester, 'recipe_units');
    await back(tester);
    await scroll(tester, 600);
    await shot(tester, 'recipe_edit_down');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });
}
