import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/templates.dart';

import 'fakes.dart';

void main() {
  testWidgets('a swipe on «Продолжить смотреть» scrolls it, not the menu', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    await io(tester, () async {
      for (var i = 0; i < 8; i++) {
        final t = await v.createNode(
          NodeType.note,
          null,
          title: 'Тайтл $i',
          template: 'title',
        );
        t.data.addAll({'kind': 'Аниме', 'status': 'В процессе'});
        setProgressTotal(t, 12);
        await v.save(t);
      }
    });
    await tester.pumpAndSettle();
    final strip = find.byKey(const Key('continueStrip'));
    expect(strip, findsOneWidget);
    final list = find.descendant(of: strip, matching: find.byType(Scrollable));
    double pixels() =>
        tester.state<ScrollableState>(list.first).position.pixels;
    bool drawerOpen() =>
        tester.state<ScaffoldState>(find.byType(Scaffold).first).isDrawerOpen;

    // Left part of the strip, swipe left: the strip moves.
    final at = tester.getTopLeft(strip) + const Offset(60, 70);
    await tester.dragFrom(at, const Offset(-250, 0));
    await tester.pumpAndSettle();
    expect(pixels(), greaterThan(100));
    expect(drawerOpen(), isFalse);

    // Back to the start: the strip moves, the menu stays shut.
    await tester.dragFrom(at, const Offset(400, 0));
    await tester.pumpAndSettle();
    expect(pixels(), 0);
    expect(drawerOpen(), isFalse);

    // At its start, further right: now the menu opens.
    await tester.dragFrom(at, const Offset(150, 0));
    await tester.pumpAndSettle();
    expect(drawerOpen(), isTrue);
  });
}
