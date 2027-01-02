import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/day_log.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/settings.dart';
import 'package:notty/ui/home_blocks.dart';
import 'package:notty/ui/menus.dart';
import 'package:notty/ui/navigation.dart';

import 'fakes.dart';

Future<void> _settle(WidgetTester t) async {
  await pumpIo(t);
  await t.pumpAndSettle();
}

BuildContext _top(WidgetTester t) => t.element(find.byType(Scaffold).last);

void main() {
  test('a menu keeps the order; a line new to it stands by its neighbour', () {
    final s = const AppSettings().copyWith(
      views: {
        'menuNote': ['delete', '-tags', 'pdf', 'gone'],
      },
    );
    final (now, more) = splitMenu(OwnMenu.note, s, {
      'tags',
      'pdf',
      'delete',
      'info',
    });
    expect(now, ['delete', 'pdf']);
    expect(more, unorderedEquals(['tags', 'info']));
    // Nothing is ever lost.
    for (final m in OwnMenu.values) {
      expect(
        {for (final (l, _) in arrangeMenu(m, s)) l.id},
        {for (final l in m.lines) l.id},
      );
    }
  });

  test('home blocks: the old switches still count', () {
    bool on(AppSettings s, HomeBlock b) =>
        homeBlocks(s).firstWhere((e) => e.$1 == b).$2;
    const s = AppSettings();
    expect(on(s, HomeBlock.next), isTrue);
    expect(on(s, HomeBlock.recent), isFalse);
    final off = s.copyWith(
      releaseBanner: false,
      views: {
        'homeNext': false,
        homeKey: ['folders', 'next', 'recent'],
      },
    );
    expect(on(off, HomeBlock.next), isFalse);
    expect(on(off, HomeBlock.releases), isFalse);
    expect(on(off, HomeBlock.recent), isTrue);
    expect(homeBlocks(off).length, HomeBlock.values.length);
    expect(on(off, HomeBlock.folders), isTrue);
  });

  testWidgets('a line goes from «Ещё» to the menu of a note', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final n = await io(
      t,
      () => app.vault.createNode(NodeType.note, null, title: 'Кит'),
    );
    unawaited(openNode(_top(t), n));
    await _settle(t);
    await t.tap(find.byKey(const Key('editorMenu')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('menu_info')), findsNothing);
    await t.tap(find.byKey(const Key('menuMore')));
    await _settle(t);
    expect(find.byKey(const Key('menu_info')), findsOneWidget);
    await t.ensureVisible(find.byKey(const Key('menuOrder')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('menuOrder')));
    await _settle(t);
    await t.scrollUntilVisible(
      find.byKey(const Key('menuNoteOn_info')),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await t.ensureVisible(find.byKey(const Key('menuNoteOn_info')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('menuNoteOn_info')));
    await _settle(t);
    await t.tap(find.byType(BackButton).last);
    await _settle(t);
    await t.tap(find.byKey(const Key('editorMenu')));
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const Key('menu_info')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('menu_info')));
    // The sizes of its files are counted aside.
    await pumpUntil(t, find.textContaining('Создан'));
    await _settle(t);
    expect(find.textContaining('Создан'), findsWidgets);
  });

  testWidgets('own buttons stand over a note, only where they fit', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final n = await io(
      t,
      () => app.vault.createNode(NodeType.note, null, title: 'Кит'),
    );
    unawaited(openNode(_top(t), n));
    await _settle(t);
    expect(find.byKey(const Key('noteQuick')), findsNothing);
    await t.tap(find.byKey(const Key('editorMenu')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('menuMore')));
    await _settle(t);
    await t.ensureVisible(find.byKey(const Key('menuQuick')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('menuQuick')));
    await _settle(t);
    for (final id in ['pin', 'tags', 'info']) {
      await t.scrollUntilVisible(
        find.byKey(Key('quickOn_$id')),
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await t.ensureVisible(find.byKey(Key('quickOn_$id')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(Key('quickOn_$id')));
      await _settle(t);
    }
    expect(
      quickLines(app.settings).map((l) => l.id),
      unorderedEquals(['pin', 'tags', 'info']),
    );
    await io(
      t,
      () async => app.keepView('noteQuick', ['tags', 'compare', 'pin', 'info']),
    );
    await t.tap(find.byType(BackButton).last);
    await _settle(t);
    // Nothing to compare a plain note with.
    expect(find.byKey(const Key('quick_compare')), findsNothing);
    expect(
      t.getCenter(find.byKey(const Key('quick_tags'))).dx,
      lessThan(t.getCenter(find.byKey(const Key('quick_pin'))).dx),
    );
    await t.tap(find.byKey(const Key('quick_pin')));
    await _settle(t);
    expect(app.vault.get(n.id)!.pinned, true);
  });

  testWidgets('home: reminders and recent, before and after the folders', (
    t,
  ) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    await io(t, () async {
      final f = await v.createFolder(null, 'Аниме');
      final n = await v.createNode(NodeType.note, f.id, title: 'Кит');
      n.reminder = Reminder(at: v.clock().add(const Duration(hours: 1)));
      await v.save(n);
      addRecent(v, n);
    });
    await _settle(t);
    expect(find.byKey(const Key('homeReminders')), findsOneWidget);
    expect(find.byKey(const Key('homeRecent')), findsNothing);
    unawaited(
      Navigator.push(
        _top(t),
        MaterialPageRoute<void>(builder: (_) => const HomeBlocksScreen()),
      ),
    );
    await _settle(t);
    await t.tap(find.byKey(const Key('homeOn_recent')));
    await _settle(t);
    await t.tap(find.byKey(const Key('homeOn_reminders')));
    await _settle(t);
    await t.tap(find.byType(BackButton).last);
    await _settle(t);
    expect(find.byKey(const Key('homeReminders')), findsNothing);
    expect(
      t.getTopLeft(find.byKey(const Key('homeRecent'))).dy,
      lessThan(t.getTopLeft(find.text('Аниме')).dy),
    );
    await io(
      t,
      () => app.updateSettings(
        v.settings.copyWith(
          views: {
            ...v.settings.views,
            homeKey: ['folders', 'recent'],
          },
        ),
      ),
    );
    await _settle(t);
    expect(
      t.getTopLeft(find.byKey(const Key('homeRecent'))).dy,
      greaterThan(t.getTopLeft(find.text('Аниме')).dy),
    );
    await t.tap(find.byKey(const Key('homeRecent_0')));
    await _settle(t);
    expect(find.byKey(const Key('editorMenu')), findsOneWidget);
  });
}
