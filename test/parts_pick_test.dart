import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/episodes.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/templates.dart';
import 'package:notty/data/title_parts.dart';
import 'package:notty/ui/navigation.dart';

import 'fakes.dart';

void main() {
  test('parts taken out: marks go along, links are remembered', () {
    final t = Node(id: 't', type: NodeType.note, title: 'Т')
      ..data['template'] = 'title'
      ..data['status'] = 'В процессе'
      ..titleParts = [
        TitlePart(id: 'a', count: 2),
        TitlePart(id: 'b', count: 2, src: 'anime:7'),
        TitlePart(id: 'c', count: 2),
      ];
    markWatched(t, 1, 2);
    markWatched(t, 5, 6);
    removeParts(t, {'b'});
    expect(t.titleParts.map((p) => p.id), ['a', 'c']);
    expect(watchedIn(t, 1, 4), 4);
    expect(t.data[partsGoneKey], ['anime:7']);
    expect(t.data['status'], 'Завершено');
    // Ticked again in the Shikimori window.
    keepParts(t, {'anime:7'});
    expect(partsGone(t), isEmpty);
    expect(t.data.containsKey(partsGoneKey), isFalse);
  });

  test('the status follows what is left, not the number of episodes', () {
    Node make(String status) {
      final t = Node(id: 't', type: NodeType.note, title: 'Т')
        ..data['template'] = 'title'
        ..titleParts = [
          TitlePart(id: 'a', count: 12),
          TitlePart(id: 'b', count: 12),
          TitlePart(id: 'c', count: 1),
        ];
      markWatched(t, 1, 14);
      return t..data['status'] = status;
    }

    final dropped = make('Брошено');
    removeParts(dropped, {'b', 'c'});
    expect(dropped.data['status'], 'Брошено');
    final going = make('В процессе');
    removeParts(going, {'a'});
    expect(going.data['status'], 'В процессе');
    expect(watchedTotal(going), 2);
    final seen = make('В процессе');
    removeParts(seen, {'b', 'c'});
    expect(seen.data['status'], 'Завершено');
    final none = make('Брошено');
    removeParts(none, {'a', 'b', 'c'});
    expect(none.hasParts, isFalse);
    expect(progressOf(none), (done: 0, total: 0));
  });

  testWidgets('seasons held, picked and deleted together; brought back', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    tester.view.physicalSize = const Size(412, 1400);
    tester.view.devicePixelRatio = 1;
    final v = app.vault;
    late String poster;
    final t = await io(tester, () async {
      final t = await v.createNode(
        NodeType.note,
        null,
        title: 'Брошенное',
        template: 'title',
      );
      final a = await v.addFileAttachment(
        t,
        await writeImage('${services.root.path}/p.bmp', 0x557799),
        kind: AttachmentKind.image,
      );
      poster = a.id;
      t.data['shikiImg'] = {a.id: 'shiki'};
      t.titleParts = [
        TitlePart(id: 'a', count: 12, rating: 6),
        TitlePart(
          id: 'b',
          count: 12,
          rating: 4,
          poster: poster,
          about: 'О чём',
          note: 'моё',
        ),
        TitlePart(id: 'c', count: 1, kind: 'Фильм'),
      ];
      markWatched(t, 1, 14);
      t.data['status'] = 'Брошено';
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
    await tester.scrollUntilVisible(
      find.byKey(const Key('season_2')),
      200,
      scrollable: find
          .byWidgetPredicate(
            (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
          )
          .first,
    );
    // The poster loads.
    for (var i = 0; i < 4; i++) {
      await pumpIo(tester);
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();
    await tester.longPress(find.byKey(const Key('season_1')));
    await tester.pumpAndSettle();
    // A tap picks now, not opens.
    await tester.tap(find.byKey(const Key('season_2')));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const Key('partsPicked'))).data, '2');
    await tester.tap(find.byKey(const Key('partsDelete')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('partWipe_parts')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(t.titleParts.map((p) => p.id), ['a']);
    expect(watchedTotal(t), 12);
    expect(t.data['status'], 'Брошено');
    expect(t.attachments, isEmpty);
    expect(find.byKey(const Key('partsDelete')), findsNothing);

    await tester.tap(find.text('ВЕРНУТЬ'));
    await pumpIo(tester);
    for (var i = 0; i < 4; i++) {
      await pumpIo(tester);
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();
    expect(t.titleParts.map((p) => (p.id, p.rating)), [
      ('a', 6),
      ('b', 4),
      ('c', 0),
    ]);
    expect(watchedTotal(t), 14);
    expect(t.attachments.single.id, poster);
    expect(t.titleParts[1].poster, poster);

    // Only what is on the seasons goes; the seasons and marks stay.
    Future<void> wipe(String what) async {
      await tester.longPress(find.byKey(const Key('season_1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('partsDelete')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key('partWipe_$what')));
      for (var i = 0; i < 4; i++) {
        await pumpIo(tester);
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.pumpAndSettle();
    }

    TitlePart b() => t.titleParts[1];
    await wipe('about');
    expect((b().about, b().poster, b().note), ('', poster, 'моё'));
    await wipe('posters');
    expect((b().poster, b().note, b().rating), ('', 'моё', 4));
    expect(b().noPoster && b().noAbout, isTrue);
    expect(t.attachments, isEmpty);
    await tester.tap(find.text('ВЕРНУТЬ').last);
    for (var i = 0; i < 4; i++) {
      await pumpIo(tester);
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();
    expect(b().poster, poster);
    expect(t.attachments.single.id, poster);
    await wipe('all');
    expect((b().poster, b().about, b().note), ('', '', ''));
    expect((b().count, b().rating), (12, 4));
    expect(watchedTotal(t), 14);

    // Back closes the picking, not the note; «не смотрю» for several.
    await tester.longPress(find.byKey(const Key('season_1')));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('partsPicked')), findsNothing);
    expect(find.byKey(const Key('season_1')), findsOneWidget);
    await tester.longPress(find.byKey(const Key('season_1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('season_2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('partsSkip')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(t.titleParts.map((p) => p.skip), [false, true, true]);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });
}
