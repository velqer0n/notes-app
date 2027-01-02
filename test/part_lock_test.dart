import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/services/extra_part.dart';
import 'package:notty/services/voice_store.dart';
import 'package:notty/ui/media_add.dart';
import 'package:notty/ui/part_lock.dart';
import 'package:notty/ui/story/voices_screen.dart';
import 'package:notty/ui/widgets/item_tile.dart';

import 'fakes.dart';

void main() {
  final text = ExtraPart.text.files;
  testWidgets('an action without its part is grey with a lock; then open', (
    t,
  ) async {
    t.view
      ..physicalSize = const Size(1080, 2340)
      ..devicePixelRatio = 2.625;
    addTearDown(t.view.reset);
    final (app, s) = await startApp(t);
    // As it is on a phone: nothing got yet.
    final part = ExtraPart.text..files = text;
    addTearDown(() => part.files = const []);
    await setupVault(t);
    final n = await io(
      t,
      () => app.vault.createNode(NodeType.note, null, title: 'Кит'),
    );
    BuildContext c() => t.element(find.byType(Scaffold).first);
    unawaited(showAddSheet(c(), n));
    await pumpIo(t);
    final row = find.byKey(const Key('addOcr'));
    await t.ensureVisible(row);
    await pumpIo(t);
    Finder lock(IconData i) =>
        find.descendant(of: row, matching: find.byIcon(i));
    double dim() => t
        .widget<Opacity>(
          find.descendant(of: row, matching: find.byType(Opacity)).first,
        )
        .opacity;
    expect(lock(Icons.lock_outline), findsOneWidget);
    expect(dim(), lessThan(1));

    // It is asked about at once, with its size; «Нет» leaves all as it was.
    await t.tap(row);
    await pumpIo(t);
    expect(find.textContaining('Скачать «'), findsOneWidget);
    expect(find.textContaining('МБ'), findsOneWidget);
    await t.tap(find.text('НЕТ'));
    await pumpIo(t);
    expect(find.byKey(const Key('ocrCamera')), findsNothing);

    // Once it is here, the lock is open and the name is as usual.
    part.files = const [];
    await io(t, () => part.look(s));
    unawaited(showAddSheet(c(), n));
    await pumpIo(t);
    await t.ensureVisible(row);
    await pumpIo(t);
    expect(lock(Icons.lock_open), findsOneWidget);
    expect(dim(), 1);
  });

  testWidgets('a voice is asked about before its screen opens', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    VoiceStore.instance.have = {};
    final c = t.element(find.byType(Scaffold).first);
    unawaited(voiceReady(c));
    await pumpIo(t);
    expect(find.text('Скачать голос?'), findsOneWidget);
    expect(find.byType(VoicesScreen), findsNothing);
    await t.tap(find.text('ВЫБРАТЬ ГОЛОС'));
    await pumpIo(t);
    expect(find.byType(VoicesScreen), findsOneWidget);
    expect(app.vault.isDisposed, isFalse);
  });

  testWidgets('two fingers change how many stand in a row of a folder', (
    t,
  ) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    for (var i = 0; i < 9; i++) {
      await io(
        t,
        () => app.vault.createNode(NodeType.folder, null, title: '$i'),
      );
    }
    await pumpIo(t);
    double wide() => t.getSize(find.byType(ItemTile).first).width;
    final was = wide();
    Future<void> pinch(double by) async {
      final mid = t.getCenter(find.byType(CustomScrollView).first);
      final half = by > 0 ? 50.0 : 50.0 - by;
      final a = await t.startGesture(mid - Offset(half, 0));
      final b = await t.startGesture(mid + Offset(half, 0));
      await a.moveBy(Offset(-by, 0));
      await b.moveBy(Offset(by, 0));
      await t.pump();
      await a.up();
      await b.up();
      await pumpIo(t);
    }

    await pinch(25);
    expect(app.vault.settings.gridColumns, 3);
    expect(wide(), greaterThan(was));
    await pinch(300);
    expect(app.vault.settings.gridColumns, 3);
    await pinch(-60);
    expect(app.vault.settings.gridColumns, 5);
    expect(wide(), lessThan(was));
  });
}
