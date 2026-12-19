import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/spoilers.dart';
import 'package:notty/data/templates.dart';
import 'package:notty/data/title_parts.dart';

import 'fakes.dart';
import 'helpers.dart';

void main() {
  test(
    'past the episode reached is a spoiler only when hiding is on',
    () async {
      final (_, v) = await newVault();
      final t = await v.createNode(
        NodeType.note,
        null,
        title: 'Блич',
        template: 'title',
      );
      applyParts(t, [TitlePart(count: 13), TitlePart(count: 13)]);
      setProgress(t, 10);
      await v.save(t);
      final c = await v.createNode(
        NodeType.note,
        null,
        title: 'Сэндзюмару',
        template: 'character',
      );
      c.data.addAll({'sourceId': t.id, 'firstEp': '26'});
      await v.save(c);
      final old = await v.createNode(
        NodeType.note,
        null,
        title: 'Ичиго',
        template: 'character',
      );
      old.data.addAll({'sourceId': t.id, 'firstEp': '1'});
      await v.save(old);
      expect(spoilerEpisode(v, c), isNull);
      v.settings = v.settings.copyWith(hideSpoilers: true);
      expect(spoilerEpisode(v, c), 26);
      expect(spoilerEpisode(v, old), isNull);
    },
  );

  testWidgets('a spoiler card is blurred and a tap shows it', (tester) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final c = await io(tester, () async {
      await app.updateSettings(v.settings.copyWith(hideSpoilers: true));
      final t = await v.createNode(
        NodeType.note,
        null,
        title: 'Блич',
        template: 'title',
      );
      applyParts(t, [TitlePart(count: 26)]);
      await v.save(t);
      final c = await v.createNode(
        NodeType.note,
        null,
        title: 'Сэндзюмару',
        template: 'character',
      );
      c.data.addAll({'sourceId': t.id, 'firstEp': '26'});
      await v.save(c);
      return c;
    });
    await tester.pumpAndSettle();
    expect(find.text('Спойлер · серия 26'), findsOneWidget);
    await tester.tap(find.byKey(Key('spoiler_${c.id}')));
    await tester.pumpAndSettle();
    expect(find.text('Спойлер · серия 26'), findsNothing);
  });
}
