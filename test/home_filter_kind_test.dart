import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/note_filter.dart';
import 'package:notty/ui/widgets/attachments_view.dart';

import 'fakes.dart';
import 'helpers.dart';

void main() {
  testWidgets('a kind chosen does not switch the filter off', (t) async {
    t.view
      ..physicalSize = const Size(1080, 2340)
      ..devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    await io(t, () async {
      Future<void> add(String name, String template, int rating) async {
        final n = await v.createNode(
          NodeType.note,
          null,
          title: name,
          template: template,
        );
        if (rating > 0) n.data['rating'] = rating;
        await v.save(n);
      }

      for (var i = 0; i < 5; i++) {
        await add('Отряд $i', 'group', i == 0 ? 9 : 0);
        await add('Кит $i', 'character', i < 2 ? 10 : 0);
      }
      await add('Тори', 'title', 0);
    });
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Фильтр'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('filter_score')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('score_9+')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('filterShow')));
    await t.pumpAndSettle();
    expect(find.text('ПОКАЗАТЬ 3'), findsOneWidget);
    await t.tap(find.byKey(const Key('filterDone')));
    await t.pumpAndSettle();
    final groups = find.textContaining('Организации');
    expect(t.widget<Text>(groups).data, 'Организации 1');
    final chip = find.byKey(const Key('kind_Организации'));
    await t.ensureVisible(chip);
    await t.pumpAndSettle();
    await t.tap(chip);
    await t.pumpAndSettle();
    expect(find.text('Отряд 0'), findsOneWidget);
    expect(find.text('Отряд 1'), findsNothing);
    expect(find.text('Кит 0'), findsNothing);
  });

  test('by the average of who made it', () async {
    final (_, v) = await newVault();
    Future<Node> add(String name, String by, int rating) async {
      final n = await v.createNode(
        NodeType.note,
        null,
        title: name,
        template: 'title',
      );
      n.data.addAll({'kind': 'Манга', 'author': by, 'rating': rating});
      await v.save(n);
      return n;
    }

    await add('А', 'Море', 9);
    await add('Б', 'Море', 8);
    // Not rated itself, by one who has 8,5.
    final c = await add('В', 'Море', 0);
    await add('Г', 'Тихий', 4);
    final p = FilterPool(v, v.allNotes());
    final f = NoteFilter()..setRange(Range.maker, 8, null);
    expect(p.found(f).map((n) => n.title).toSet(), {'А', 'Б', 'В'});
    expect(p.madeBy(c), 8.5);
    f.setRange(Range.maker, null, 5);
    expect(p.found(f).single.title, 'Г');
  });

  testWidgets('a photo is deleted where it is looked at', (t) async {
    final (app, services) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    late Node n;
    await io(t, () async {
      final dir = await services.tempDir();
      n = await v.createNode(NodeType.note, null, title: 'Кит');
      for (var i = 0; i < 2; i++) {
        final f = await writeImage('${dir.path}/a$i.png', 0x203040 * (i + 1));
        await v.addFileAttachment(n, f, kind: AttachmentKind.image);
      }
    });
    final ids = [for (final a in n.attachments) a.id];
    unawaited(
      Navigator.push(
        t.element(find.byType(Scaffold).first),
        MaterialPageRoute<void>(
          builder: (_) =>
              ImageViewer(node: n, images: [...n.attachments], initial: 0),
        ),
      ),
    );
    await pumpIo(t);
    await t.pumpAndSettle();
    Future<void> delete() async {
      await t.tap(find.byKey(const Key('viewerMore')));
      await t.pumpAndSettle();
      await t.ensureVisible(find.byKey(const Key('viewerDelete')));
      await t.tap(find.byKey(const Key('viewerDelete')));
      await pumpIo(t);
      await t.pumpAndSettle();
    }

    expect(find.text('1 / 2'), findsOneWidget);
    await delete();
    expect(find.text('1 / 1'), findsOneWidget);
    expect([for (final a in n.attachments) a.id], [ids[1]]);
    await delete();
    expect(find.byType(ImageViewer), findsNothing);
    expect(v.media.trash, hasLength(2));
    await t.pump(const Duration(seconds: 12));
  });
}
