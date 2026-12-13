import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/title_parts.dart';
import 'package:notty/ui/navigation.dart';
import 'package:notty/ui/widgets/attachments_view.dart' show ImageViewer;
import 'package:notty/ui/widgets/title_parts_view.dart' show editTitlePart;

import 'fakes.dart';

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await pumpIo(tester);
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Finder _head(String text) => find.descendant(
  of: find.byKey(const Key('titleHeader')),
  matching: find.text(text),
);

void main() {
  testWidgets('title poster: full screen, change, part posters, genres', (
    tester,
  ) async {
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final t = await io(tester, () async {
      final t = await v.createNode(
        NodeType.note,
        null,
        title: 'Блич',
        template: 'title',
      );
      t.data['genres'] = ['Экшен', 'Драма', 'Сёнэн', 'Фэнтези', 'Комедия'];
      for (final (i, c) in [0x336699, 0x993366].indexed) {
        final f = await writeImage('${services.root.path}/p$i.bmp', c);
        final a = await v.addFileAttachment(t, f, kind: AttachmentKind.image);
        if (i == 0) {
          t.data['photoId'] = a.id;
        } else {
          applyParts(t, [
            TitlePart(count: 13, poster: a.id),
            TitlePart(count: 13),
          ]);
        }
      }
      await v.save(t);
      return t;
    });
    await tester.pumpAndSettle();
    unawaited(openNode(tester.element(find.byType(Scaffold).last), t));
    await _settle(tester);

    // Genres: three shown and "+2"; tapping opens them for editing.
    expect(_head('Экшен'), findsOneWidget);
    expect(_head('Фэнтези'), findsNothing);
    await tester.tap(find.byKey(const Key('genresMore')));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.tap(find.widgetWithText(FilterChip, 'Комедия'));
    await tester.pump();
    await tester.tap(find.text('ГОТОВО'));
    await _settle(tester);
    expect(v.get(t.id)!.data['genres'], ['Драма', 'Сёнэн', 'Фэнтези', 'Экшен']);
    expect(_head('Фэнтези'), findsOneWidget); // four fit without "+"

    // The first part shows its own poster.
    await tester.scrollUntilVisible(
      find.byKey(const Key('epBlock_1')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await _settle(tester);
    expect(find.byKey(const Key('partPoster_0')), findsOneWidget);
    expect(find.byKey(const Key('partPoster_1')), findsNothing);

    await tester.scrollUntilVisible(
      find.byKey(const Key('titlePoster')),
      -300,
      scrollable: find.byType(Scrollable).first,
    );
    await _settle(tester);
    // Tap: full screen.
    await tester.tap(find.byKey(const Key('titlePoster')));
    await _settle(tester);
    expect(find.byType(ImageViewer), findsOneWidget);
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await _settle(tester);

    // The season's poster becomes the cover.
    final season = v.get(t.id)!.titleParts.first.poster;
    await tester.tap(find.byKey(const Key('posterEdit')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('posterChoose')));
    await _settle(tester);
    await tester.tap(find.byKey(Key('posterOpt_$season')));
    await _settle(tester);
    expect(v.get(t.id)!.data['photoId'], season);
    expect(v.get(t.id)!.gallery.first, season);

    // The part screen: tap shows the season's poster, the pencil changes it.
    unawaited(
      editTitlePart(
        tester.element(find.byType(Scaffold).last),
        v.get(t.id)!,
        0,
      ),
    );
    await _settle(tester);
    await tester.tap(find.byKey(const Key('partPosterPick')));
    await _settle(tester);
    expect(find.byType(ImageViewer), findsOneWidget);
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await _settle(tester);
    await tester.tap(find.byKey(const Key('partPosterEdit')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('partPosterRemove')));
    await _settle(tester);
    expect(find.byKey(const Key('partPosterEdit')), findsNothing);
    await tester.tap(find.byKey(const Key('partSave')));
    await _settle(tester);
    expect(v.get(t.id)!.titleParts.first.poster, '');
  });
}
