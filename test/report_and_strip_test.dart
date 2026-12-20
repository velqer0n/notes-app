import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/title_parts.dart';
import 'package:notty/ui/library_refresh.dart';
import 'package:notty/ui/widgets/attachments_view.dart';

import 'fakes.dart';

void main() {
  test('«1 тайтл», «3 тайтла», «5 тайтлов», «в 21 тайтле»', () {
    expect(titlesWord(1), '1 тайтл');
    expect(titlesWord(3), '3 тайтла');
    expect(titlesWord(11), '11 тайтлов');
    expect(titlesWord(25), '25 тайтлов');
    expect(titlesWord(21, inWhich: true), '21 тайтле');
    expect(titlesWord(4, inWhich: true), '4 тайтлах');
  });

  test('one title, nothing changed: by name, not «(1 тайтлов)»', () {
    final r = LibraryReport()..total = 1;
    r.seen['a'] = 'Раб';
    expect(r.summary, 'Всё уже на месте');
    r.kept['a'] = ('Раб', ['3 сезон: постер прежний — у TMDB нет постера']);
    expect(r.summary, '«Раб»: изменений нет, оставлено как было: 1');
    final many = LibraryReport()..total = 5;
    for (final x in 'abcde'.split('')) {
      many.seen[x] = x;
    }
    expect(many.summary, 'Всё уже на месте (5 тайтлов)');
  });

  testWidgets('the report: changed, kept with why, and the rest folded', (
    tester,
  ) async {
    final r = LibraryReport()
      ..total = 3
      ..titles = 1
      ..posters = 1;
    r.seen.addAll({'a': 'Клинок', 'b': 'Раб', 'c': 'Кагуя'});
    r.changes['a'] = ('Клинок', ['2 сезон: постер с Kitsu']);
    r.kept['b'] = ('Раб', ['3 сезон: постер прежний — у TMDB нет постера']);
    await tester.pumpWidget(MaterialApp(home: LibraryReportDialog(report: r)));
    expect(find.text('Клинок'), findsOneWidget);
    expect(find.text('2 сезон: постер с Kitsu'), findsOneWidget);
    expect(
      find.text('3 сезон: постер прежний — у TMDB нет постера'),
      findsOneWidget,
    );
    // The calm ones are folded under one line, their names inside.
    expect(find.text('Всё на месте: 1 тайтл'), findsOneWidget);
    expect(find.text('Кагуя'), findsNothing);
    await tester.tap(find.text('Всё на месте: 1 тайтл'));
    await tester.pumpAndSettle();
    expect(find.text('Кагуя'), findsOneWidget);
  });

  testWidgets('one title with nothing to do says what was looked at', (
    tester,
  ) async {
    final r = LibraryReport()..total = 1;
    r.seen['a'] = 'Раб';
    await tester.pumpWidget(MaterialApp(home: LibraryReportDialog(report: r)));
    expect(find.text('Всё уже на месте'), findsOneWidget);
    expect(find.textContaining('менять нечего'), findsOneWidget);
  });

  testWidgets('photos below: every part\'s poster once, in the parts\' '
      'order, the title\'s too; then the other pictures', (tester) async {
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final (t, ids) = await io(tester, () async {
      final t = await v.createNode(
        NodeType.note,
        null,
        title: 'Раб',
        template: 'title',
      );
      Future<String> pic(String name, int color) async {
        final f = await writeImage('${services.root.path}/$name.bmp', color);
        final a = await v.addFileAttachment(
          t,
          f,
          kind: AttachmentKind.image,
          name: '$name.bmp',
        );
        return a.id;
      }

      final other = await pic('кадр', 0x112233);
      final s3 = await pic('s3', 0x333333);
      final s1 = await pic('s1', 0x111111);
      final s2 = await pic('s2', 0x222222);
      t.gallery = [s1];
      t.titleParts = [
        TitlePart(kind: 'Сезон', count: 12, poster: s1),
        TitlePart(kind: 'Сезон', count: 12, poster: s2),
        TitlePart(kind: 'Сезон', soon: true, poster: s3),
      ];
      await v.save(t);
      return (t, [s1, s2, s3, other]);
    });
    await tester.pumpAndSettle();
    unawaited(
      Navigator.of(tester.element(find.byType(Scaffold).first)).push(
        MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            body: SingleChildScrollView(
              child: AttachmentsView(node: v.get(t.id)!, readOnly: true),
            ),
          ),
        ),
      ),
    );
    await pumpIo(tester);
    await tester.pumpAndSettle();
    final shown = tester
        .widgetList<EncryptedImage>(find.byType(EncryptedImage))
        .map((e) => e.attachmentId)
        .toList();
    expect(shown, ids);
  });
}
