import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/manga.dart';
import 'package:notty/data/models.dart';
import 'package:notty/ui/navigation.dart';

import 'fakes.dart';

void main() {
  testWidgets('a manga says the same everywhere on its screen', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    t.view.physicalSize = const Size(800, 6000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final v = app.vault;
    final n = await io(t, () async {
      final n = await v.createNode(
        NodeType.note,
        null,
        title: 'Кит',
        template: 'title',
      );
      n.data['kind'] = 'Манга';
      setChapters(n, [
        for (var i = 1; i <= 30; i++)
          Chapter(id: 'c$i', att: 'a$i', number: '$i'),
      ]);
      setMangaPlace(n, (chapter: 'c1', page: 24, into: 0));
      await v.save(n);
      return n;
    });
    unawaited(openNode(t.element(find.byType(Scaffold).first), n));
    await pumpIo(t);
    await t.pumpAndSettle();
    expect(find.text('не начато'), findsNothing);
    expect(find.text('начато'), findsOneWidget);
    expect(find.textContaining('30 гл. · начато'), findsOneWidget);
    expect(find.textContaining('Касание — прочитано'), findsOneWidget);
    expect(find.byKey(const Key('ep_30')), findsOneWidget);

    // A circle ticked: the chapter itself is read.
    await t.tap(find.byKey(const Key('ep_1')));
    await pumpIo(t);
    await t.pumpAndSettle();
    expect(chaptersOf(v.get(n.id)!).first.read, isTrue);
  });
}
