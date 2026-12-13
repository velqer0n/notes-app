import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/ui/navigation.dart';

import 'fakes.dart';

Finder _vertical() => find
    .byWidgetPredicate(
      (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
    )
    .first;

Future<void> _show(WidgetTester tester, Finder f) async {
  await tester.scrollUntilVisible(f, 200, scrollable: _vertical());
  await tester.pumpAndSettle();
  unawaited(Scrollable.ensureVisible(tester.element(f), alignment: 0.4));
  await tester.pumpAndSettle();
}

void main() {
  group('section blocks', () {
    test('old sections read as blocks; blocks keep text and images', () {
      final s = Section(title: 'История', text: 'Начало', images: ['a', 'b']);
      expect(s.hasBlocks, isFalse);
      final bl = s.blocks;
      expect(bl.map((b) => b.kind), [
        BlockKind.text,
        BlockKind.image,
        BlockKind.image,
      ]);
      expect(bl.first.id, s.id);
      s.blocks = [
        Block(kind: BlockKind.image, ref: 'b', width: 1),
        Block(text: 'Первый абзац'),
        Block(kind: BlockKind.toggle, ref: 'Спойлер', text: 'он выживет'),
      ];
      expect(s.images, ['b']);
      expect(s.text, contains('Первый абзац'));
      expect(s.text, contains('он выживет'));
      final back = Section.fromJson(s.toJson());
      expect(back.blocks.map((b) => b.kind), [
        BlockKind.image,
        BlockKind.text,
        BlockKind.toggle,
      ]);
      expect(back.blocks.first.width, 1);
      // A photo removed elsewhere disappears; a new one goes to the end.
      back.images = ['c'];
      expect(
        back.blocks.where((b) => b.kind == BlockKind.image).map((b) => b.ref),
        ['c'],
      );
      back.remapImage('c', 'd');
      expect(back.images, ['d']);
      expect(back.blocks.last.ref, 'd');
    });
  });

  testWidgets('blocks: photo size, hidden part, view mode', (tester) async {
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    services.images.add(
      (await tester.runAsync(
        () => writeImage('${services.root.path}/p.bmp', 0x336699),
      ))!,
    );
    final n = (await tester.runAsync(
      () => v.createNode(
        NodeType.note,
        null,
        title: 'Герой',
        template: 'character',
      ),
    ))!;
    n.sections = [Section(title: 'История', text: 'Детство')];
    await tester.runAsync(() => v.save(n));
    await tester.pumpAndSettle();
    unawaited(openNode(tester.element(find.byType(Scaffold).first), n));
    await pumpIo(tester);
    await tester.pumpAndSettle();

    // A photo into the section.
    await _show(tester, find.byKey(const Key('blockAdd_photo')));
    await tester.tap(find.byKey(const Key('blockAdd_photo')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Из галереи (можно несколько)'));
    // Photos are compressed first: slow machines need longer.
    for (
      var i = 0;
      i < 100 && v.get(n.id)!.sections.single.images.isEmpty;
      i++
    ) {
      await pumpIo(tester, rounds: 10);
      await tester.pump(const Duration(milliseconds: 50));
    }
    await pumpIo(tester);
    await tester.pumpAndSettle();
    final sec = v.get(n.id)!.sections.single;
    final img = sec.images.single;
    expect(sec.blocks.last.width, 0.5);

    // Full width from the photo's menu.
    final menu = find.descendant(
      of: find.byKey(Key('blocks_${sec.id}')),
      matching: find.byIcon(Icons.more_horiz),
    );
    await _show(tester, menu.last);
    await tester.tap(menu.last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('blockW_1.0')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(
      v.get(n.id)!.sections.single.blocks.firstWhere((b) => b.ref == img).width,
      1.0,
    );

    // A hidden part with a title and text.
    await _show(tester, find.byKey(const Key('blockAdd_toggle')));
    await tester.tap(find.byKey(const Key('blockAdd_toggle')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    final toggle = v
        .get(n.id)!
        .sections
        .single
        .blocks
        .firstWhere((b) => b.kind == BlockKind.toggle);
    await _show(tester, find.byKey(Key('toggleText_${toggle.id}')));
    await tester.enterText(find.byKey(Key('toggleText_${toggle.id}')), 'Тайна');
    await tester.enterText(
      find.byKey(Key('toggleTitle_${toggle.id}')),
      'Спойлер',
    );
    await pumpIo(tester);
    await tester.pumpAndSettle();
    final saved = v.get(n.id)!.sections.single;
    expect(saved.text, contains('Тайна'));
    final tb = saved.blocks.firstWhere((b) => b.kind == BlockKind.toggle);
    expect((tb.ref, tb.text), ('Спойлер', 'Тайна'));
  });
}
